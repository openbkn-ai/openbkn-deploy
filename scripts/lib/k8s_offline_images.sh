# Switch the kubeadm components installed by OpenBKN on an existing single-node
# cluster. Use images already prepared in the local CRI image store.
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/containerd_registry.sh"

_k8s_offline_image() {
    local image="$1" leaf="${1##*/}" path
    if [[ ! "$image" =~ ^[a-zA-Z0-9][a-zA-Z0-9._:/@-]*$ ]]; then
        log_error "Unsupported Kubernetes image reference: $image" >&2
        return 1
    fi
    if [[ "$image" == "${OFFLINE_REGISTRY}/"* ]]; then
        printf '%s\n' "$image"
        return
    fi
    case "${leaf%%[:@]*}" in
        kube-apiserver|kube-controller-manager|kube-scheduler|etcd|kube-proxy|coredns|pause)
            path="google_containers/$leaf" ;;
        flannel|flannel-cni-plugin) path="openbkn-ai/flannel/$leaf" ;;
        local-path-provisioner) path="openbkn-ai/rancher/$leaf" ;;
        busybox) path="openbkn-ai/$leaf" ;;
        controller)
            if [[ "$image" != */ingress-nginx/* ]]; then
                log_error "Unsupported Kubernetes image: $image" >&2
                return 1
            fi
            path="openbkn-ai/ingress-nginx/$leaf" ;;
        *) log_error "Unsupported Kubernetes image: $image" >&2; return 1 ;;
    esac
    printf '%s/%s\n' "$OFFLINE_REGISTRY" "$path"
}

_k8s_offline_require_image() {
    if ! crictl inspecti "$1" >/dev/null 2>&1; then
        log_error "Offline image is missing from the local CRI store: $1"
        return 1
    fi
}

_k8s_offline_backup_dir() {
    mktemp -d /var/tmp/openbkn-k8s-images.XXXXXX
}

# Match the replacement container as well as readiness. The old mirror Pod
# can remain Ready briefly after the static manifest has been replaced.
_k8s_wait_static_image() {
    local pod="$1" image="$2" attempt state
    for ((attempt=0; attempt<90; attempt++)); do
        state="$(kubectl --request-timeout=3s -n kube-system get pod "$pod" \
            -o jsonpath='{.status.containerStatuses[0].image}{" "}{.status.containerStatuses[0].ready}' 2>/dev/null)" || state=
        if [[ "$state" == "$image true" ]] &&
            kubectl --request-timeout=3s get --raw /readyz >/dev/null 2>&1; then
            return 0
        fi
        sleep 2
    done
    return 1
}

# Stage beside the manifest directory, so kubelet never sees a temporary
# manifest and rename is atomic on the same filesystem.
_k8s_replace_static_manifest() {
    local source="$1" target="$2" staged
    staged="$(mktemp "${target%/*}/../.openbkn-manifest.XXXXXX")" || return 1
    if cp -p "$source" "$staged" && mv -f "$staged" "$target"; then
        return 0
    fi
    rm -f "$staged"
    return 1
}

switch_existing_k8s_offline_images() (
    local node node_list path component image target ns workload rows container
    local config=/etc/containerd/config.toml pause_image= pause_target= backup=
    local -a static_paths=() static_targets=() workload_refs=() workload_namespaces=()
    local i helper helper_image helper_target
    local image_rows='{{range .spec.template.spec.initContainers}}{{.name}}{{"\t"}}{{.image}}{{"\n"}}{{end}}{{range .spec.template.spec.containers}}{{.name}}{{"\t"}}{{.image}}{{"\n"}}{{end}}'
    [[ "$OFFLINE_REGISTRY" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*(:[0-9]+)?$ ]] || {
        log_error 'The offline registry must be a hostname with an optional port.'
        return 1
    }
    node_list="$(kubectl --request-timeout=10s get nodes -o name)" || return 1
    if [[ "$node_list" != node/* || "$node_list" == *$'\n'* ]]; then
        log_error 'Automatic offline image switching requires a single-node kubeadm cluster.'
        return 1
    fi
    node="${node_list#node/}"
    kubectl --request-timeout=10s get --raw /readyz >/dev/null || return 1
    crictl info >/dev/null || return 1

    umask 077

    for component in kube-apiserver kube-controller-manager kube-scheduler etcd; do
        path="/etc/kubernetes/manifests/$component.yaml"
        # kubeadm writes a single image in each component's static Pod.
        if [[ "$component" == etcd && ! -f "$path" ]]; then
            continue  # External etcd.
        fi
        image="$(awk '$1 == "image:" {gsub(/^[\047\042]|[\047\042]$/, "", $2); print $2}' "$path")" || return 1
        [[ -n "$image" && "$image" != *$'\n'* ]] || {
            log_error "Expected a single image in $path"; return 1;
        }
        target="$(_k8s_offline_image "$image")" || return 1
        if [[ "$image" == "$target" ]]; then
            if ! _k8s_wait_static_image "$component-$node" "$target"; then
                log_error "Static Pod kube-system/$component-$node did not become ready with $target."
                return 1
            fi
            continue
        fi
        _k8s_offline_require_image "$target" || return 1
        [[ -n "$backup" ]] || backup="$(_k8s_offline_backup_dir)" || return 1
        static_paths+=("$path")
        static_targets+=("$target")
        cp -p "$path" "$backup/$component.yaml" || return 1
        cp -p "$path" "$backup/$component.next" || return 1
        awk -v image="$target" '$1 == "image:" {sub(/image:.*/, "image: " image)} {print}' \
            "$backup/$component.yaml" > "$backup/$component.next" || return 1
    done

    local -a workloads
    for ns in kube-system kube-flannel ingress-nginx; do
        case "$ns" in
            kube-system) workloads=(daemonset/kube-flannel-ds deployment/coredns daemonset/kube-proxy deployment/local-path-provisioner) ;;
            kube-flannel) workloads=(daemonset/kube-flannel-ds) ;;
            ingress-nginx) workloads=(deployment/ingress-nginx-controller daemonset/ingress-nginx-controller) ;;
        esac
        for workload in "${workloads[@]}"; do
            rows="$(kubectl --request-timeout=10s -n "$ns" get "$workload" --ignore-not-found -o "go-template=$image_rows")" || return 1
            [[ -n "$rows" ]] || continue
            local -a images=() old_images=()
            while IFS=$'\t' read -r container image; do
                target="$(_k8s_offline_image "$image")" || return 1
                [[ "$image" != "$target" ]] || continue
                _k8s_offline_require_image "$target" || return 1
                images+=("$container=$target")
                old_images+=("$container=$image")
            done <<< "$rows"
            if (( ${#images[@]} )); then
                [[ -n "$backup" ]] || backup="$(_k8s_offline_backup_dir)" || return 1
                i="${#workload_refs[@]}"
                workload_refs+=("$workload")
                workload_namespaces+=("$ns")
                printf '%s\n' "${images[@]}" > "$backup/$i.images"
                printf '%s\n' "${old_images[@]}" > "$backup/$i.previous"
            fi
        done
    done

    helper="$(kubectl --request-timeout=10s -n kube-system get configmap local-path-config \
        --ignore-not-found -o 'go-template={{index .data "helperPod.yaml"}}')" || return 1
    if [[ -n "$helper" && "$helper" != '<no value>' ]]; then
        helper_image="$(awk '$1 == "image:" {gsub(/^[\047\042]|[\047\042]$/, "", $2); print $2}' <<< "$helper")"
        helper_target="$(_k8s_offline_image "$helper_image")" || return 1
        if [[ "$helper_image" != "$helper_target" ]]; then
            _k8s_offline_require_image "$helper_target" || return 1
            [[ -n "$backup" ]] || backup="$(_k8s_offline_backup_dir)" || return 1
            {
                printf 'data:\n  helperPod.yaml: |-\n'
                awk -v image="$helper_target" '$1 == "image:" {sub(/image:.*/, "image: " image)} {print "    " $0}' <<< "$helper"
            } > "$backup/local-path-helper.patch" || return 1
        fi
    fi

    # CRI v2 uses sandbox_image. CRI v3 defines pinned_images.sandbox.
    # Require an explicit config value so a paste-in default cannot alter
    # the running container runtime on an unfamiliar installation.
    pause_image="$(awk '
        /^[[:space:]]*\[/ {
            section = $0
            sub(/\].*$/, "]", section)
            gsub(/[[:space:]\047\042]/, "", section)
            pinned = (section == "[plugins.io.containerd.cri.v1.images.pinned_images]")
        }
        /^[[:space:]]*sandbox_image[[:space:]]*=/ || (pinned && /^[[:space:]]*sandbox[[:space:]]*=/) {
            split($0, value, /["\047]/); print value[2]
        }
    ' "$config")" || return 1
    [[ -n "$pause_image" && "$pause_image" != *$'\n'* ]] || {
        log_error "Cannot identify the configured pause image in $config"; return 1;
    }
    pause_target="$(_k8s_offline_image "$pause_image")" || return 1
    if [[ "$pause_image" != "$pause_target" ]]; then
        _k8s_offline_require_image "$pause_target" || return 1
        [[ -n "$backup" ]] || backup="$(_k8s_offline_backup_dir)" || return 1
        cp -p "$config" "$backup/containerd.toml" || return 1
        awk -v old="$pause_image" -v new="$pause_target" '
            /^[[:space:]]*(sandbox_image|sandbox)[[:space:]]*=/ {
                i = index($0, old); if (i) $0 = substr($0, 1, i-1) new substr($0, i+length(old))
            }
            {print}
        ' "$config" > "$backup/containerd.next" || return 1
    fi

    if [[ -z "$backup" ]]; then
        log_info "Kubernetes component images already use $OFFLINE_REGISTRY, skipping."
        return 0
    fi
    log_info "Offline Kubernetes image plan and backups: $backup"

    if [[ -f "$backup/containerd.next" ]]; then
        cmp -s "$config" "$backup/containerd.toml" || {
            log_error "$config changed during preflight"; return 1;
        }
        log_info "Switching containerd pause image to $pause_target"
        if ! { cat "$backup/containerd.next" > "$config" &&
            systemctl restart containerd && wait_for_containerd_cri; }; then
            cat "$backup/containerd.toml" > "$config" && systemctl restart containerd && wait_for_containerd_cri ||
                log_error "Restore containerd from $backup/containerd.toml"
            log_error 'Could not switch containerd pause image.'
            return 1
        fi
    fi

    for i in "${!static_paths[@]}"; do
        path="${static_paths[i]}"
        component="${path##*/}"
        component="${component%.yaml}"
        log_info "Switching $component to ${static_targets[i]}"
        cmp -s "$path" "$backup/$component.yaml" || {
            log_error "$path changed during preflight"; return 1;
        }
        _k8s_replace_static_manifest "$backup/$component.next" "$path" || return 1
        if ! _k8s_wait_static_image "$component-$node" "${static_targets[i]}"; then
            _k8s_replace_static_manifest "$backup/$component.yaml" "$path" ||
                log_error "Restore $path from $backup/$component.yaml"
            log_error "$component did not become ready. Check kubelet and containerd before retrying."
            return 1
        fi
    done

    if [[ -f "$backup/local-path-helper.patch" ]]; then
        kubectl -n kube-system patch configmap local-path-config --type merge \
            --patch-file "$backup/local-path-helper.patch" || return 1
    fi
    for i in "${!workload_refs[@]}"; do
        ns="${workload_namespaces[i]}"
        workload="${workload_refs[i]}"
        local -a images=() old_images=()
        while IFS= read -r image; do images+=("$image"); done < "$backup/$i.images"
        log_info "Switching $ns/$workload to offline images"
        kubectl -n "$ns" set image "$workload" "${images[@]}" || return 1
        if ! kubectl -n "$ns" rollout status "$workload" --timeout=300s; then
            while IFS= read -r image; do old_images+=("$image"); done < "$backup/$i.previous"
            kubectl -n "$ns" set image "$workload" "${old_images[@]}" ||
                log_error "Restore $ns/$workload using $backup/$i.previous"
            return 1
        fi
    done
    log_info 'Kubernetes offline image switch completed.'
)

check_offline_k8s_workloads_ready() {
    local ns workload found
    local -a workloads
    for ns in kube-system kube-flannel ingress-nginx; do
        case "$ns" in
            kube-system) workloads=(daemonset/kube-flannel-ds deployment/coredns daemonset/kube-proxy deployment/local-path-provisioner) ;;
            kube-flannel) workloads=(daemonset/kube-flannel-ds) ;;
            ingress-nginx) workloads=(deployment/ingress-nginx-controller daemonset/ingress-nginx-controller) ;;
        esac
        for workload in "${workloads[@]}"; do
            found="$(kubectl --request-timeout=10s -n "$ns" get "$workload" --ignore-not-found -o name)" || return 1
            [[ -n "$found" ]] || continue
            if ! kubectl -n "$ns" rollout status "$workload" --timeout=300s; then
                log_error "$ns/$workload did not become ready."
                return 1
            fi
        done
    done
}
