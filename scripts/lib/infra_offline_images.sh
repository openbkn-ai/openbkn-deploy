# Copyright openbkn.ai
# Licensed under the OpenBKN License. See LICENSE-OPENBKN.txt in the project root.

# Keep the image version and repository path used by the running service.
_infra_offline_image() {
    local image="$1"
    case "$image" in
        "${OFFLINE_REGISTRY}/"*) printf '%s\n' "$image" ;;
        swr.cn-east-3.myhuaweicloud.com/openbkn-ai/*|ghcr.io/openbkn-ai/*|registry.openbkn.ai:5000/openbkn-ai/*|\
        swr.cn-east-3.myhuaweicloud.com/openbkn-ai-ee/minio:*|registry.openbkn.ai:5000/openbkn-ai-ee/minio:*)
            printf '%s/%s\n' "$OFFLINE_REGISTRY" "${image#*/}" ;;
        *) return 1 ;;
    esac
}

# One row per container. kubectl decodes the multi-document Helm manifest.
_infra_image_rows() {
    local template='{{if or (eq .kind "StatefulSet") (eq .kind "Deployment") (eq .kind "DaemonSet") (eq .kind "Job")}}{{ $obj := . }}{{range .spec.template.spec.initContainers}}{{printf "%s %s init %s %s\n" $obj.kind $obj.metadata.name .name .image}}{{end}}{{range .spec.template.spec.containers}}{{printf "%s %s app %s %s\n" $obj.kind $obj.metadata.name .name .image}}{{end}}{{end}}'
    if [[ $# == 0 ]]; then
        kubectl create --dry-run=client --validate=false -f - -o "go-template=${template}"
    else
        kubectl get "$@" -o "go-template=${template}"
    fi
}

# Render only the OpenSearch override. Passing a sparse array via --set would
# drop the other fields in the init containers, including names and mounts.
_infra_opensearch_init_values() {
    local ns="$1" release="$2" dir="$3"
    mkdir -p "$dir/chart/templates" || return 1
    printf 'apiVersion: v2\nname: infra-image-values\nversion: 0.1.0\n' >"$dir/chart/Chart.yaml"
    helm get values "$release" -n "$ns" --all -o yaml >"$dir/values.yaml" || return 1
    cat >"$dir/chart/templates/init.yaml" <<'TPL'
{{- $containers := .Values.extraInitContainers -}}
{{- if not (kindIs "slice" $containers) -}}
  {{- fail "extraInitContainers must be a list to migrate its images" -}}
{{- end -}}
{{- range $containers -}}
  {{- if hasKey $.Values.offlineInitImages .name -}}
    {{- $_ := set . "image" (index $.Values.offlineInitImages .name) -}}
  {{- end -}}
{{- end -}}
kind: ConfigMap
apiVersion: v1
metadata:
  name: infra-image-values
extraInitContainers:
{{ toYaml $containers | indent 2 }}
TPL
    (set -o pipefail
        helm template "$dir/chart" -f "$dir/values.yaml" -f "$dir/init-images.yaml" |
            sed -n '/^extraInitContainers:/,$p'
    ) >"$dir/init-values.yaml"
}

_infra_upgrade_offline_release() {
    local release="$1" ns="$2"
    shift 2
    if [[ "$release" == mariadb ]]; then
        local MARIADB_ROOT_PASSWORD MARIADB_PASSWORD
        _mariadb_load_verified_passwords || return 1
        _mariadb_helm_with_passwords mariadb.auth helm "$@"
    else
        helm "$@"
    fi
}

# Arrays are local to reconcile_offline_data_images and shared by its helpers.
_infra_plan_offline_release() {
    local release="$1" ns="$2" chart_name="$3" version="$4" chart="$5"
    local installed status actual_chart metadata path kind name category container old new repo suffix key
    local live kind_name row helm_help changed=false needs_upgrade=false extra_init=false acl_target= acl_workload=
    local -a image_args=() dry_run_args=(--dry-run)
    local -A expected=() checked_workloads=() fields=()
    installed="$(helm list -n "$ns" --all --filter "^$release\$" --no-headers)" || return 1
    if [[ -z "$installed" ]]; then
        [[ "$chart_name" != sandbox ]] && return 0
        log_error "Cannot find the Sandbox Helm release that owns $ns/minio."
        return 1
    fi
    read -r status actual_chart < <(awk -F '\t' 'NR==1 {print $5, $6}' <<<"$installed")
    if [[ "$status" != deployed || "$actual_chart" != "$chart_name-"* ]]; then
        log_error "$ns/$release must have a deployed $chart_name release before offline image migration."
        return 1
    fi
    if [[ "$chart_name" == sandbox ]]; then
        version="${actual_chart#sandbox-}"
        chart="${BKN_INFRA_CHARTS_DIR}/${actual_chart}.tgz"
        if [[ ! -f "$chart" ]]; then
            chart="${SCRIPT_DIR}/../service-package/charts/${actual_chart}.tgz"
        fi
    else
        existing_services["$chart_name"]=1
    fi
    if [[ "$actual_chart" != "$chart_name-$version" && "$release" == mariadb ]]; then
        if [[ "$actual_chart" != mariadb-1.0.0 || "$version" != 1.0.1 ]]; then
            log_error "Unsupported MariaDB Chart transition: $actual_chart to mariadb-$version."
            return 1
        fi
        needs_upgrade=true
    fi
    path="$plan_dir/$chart_name"
    mkdir -p "$path" || return 1
    if ! (set -o pipefail; helm get manifest "$release" -n "$ns" | _infra_image_rows >"$path/current"); then
        log_error "Cannot inspect the Helm manifest for $ns/$release."
        return 1
    fi
    while read -r kind name category container old; do
        [[ -n "$old" ]] || continue
        key="$kind $name $category $container"
        expected["$key"]="$old"
    done <"$path/current"
    if [[ ${#expected[@]} == 0 ]]; then
        log_error "No workloads found in the Helm manifest for $ns/$release."
        return 1
    fi

    # Read live templates as well, including Redis's separately managed ACL init container.
    for row in "${!expected[@]}"; do
        read -r kind name category container <<<"$row"
        if [[ "$release" == sandbox && "$kind/$name" != Deployment/minio ]]; then continue; fi
        kind_name="$kind/$name"
        [[ ! ${checked_workloads["$kind_name"]+set} ]] || continue
        checked_workloads["$kind_name"]=1
        live="$(_infra_image_rows "$kind_name" -n "$ns")" || return 1
        while read -r kind name category container old; do
            [[ -n "$old" ]] || continue
            key="$kind $name $category $container"
            if [[ "$release" == redis && "$category/$container" == init/wipe-stale-acl && ! ${expected["$key"]+set} ]]; then
                new="$(_infra_offline_image "$old")" || { log_error "Cannot map $ns/$name image $old."; return 1; }
                new="$(_redis_target_image "$new")" || return 1
                if [[ "$new" != "$old" ]]; then
                    required_images["$new"]=1
                    acl_workload="$kind_name"
                    acl_target="$new"
                fi
            elif [[ ${expected["$key"]+set} ]]; then
                if [[ "${expected[$key]}" != "$old" ]]; then
                    changed=true
                fi
                expected["$key"]="$old"
            else
                new="$(_infra_offline_image "$old")" || new=
                if [[ "$new" != "$old" ]]; then
                    log_error "$ns/$name has an unmanaged container $container with image $old."
                    return 1
                fi
            fi
        done <<<"$live"
    done
    if [[ "$release" == sandbox && ! ${checked_workloads[Deployment/minio]+set} ]]; then
        log_error "$ns/sandbox does not render the existing MinIO Deployment."
        return 1
    fi

    printf 'offlineInitImages:\n' >"$path/init-images.yaml"
    for row in "${!expected[@]}"; do
        read -r kind name category container <<<"$row"
        [[ "$release" != sandbox || "$kind/$name/$container" == Deployment/minio/minio ]] || continue
        old="${expected[$row]}"
        if [[ ! "$old" =~ ^[a-zA-Z0-9][a-zA-Z0-9_./:@-]*$ ]] ||
            ! new="$(_infra_offline_image "$old")"; then
            log_error "Cannot map $ns/$name container $container image $old to $OFFLINE_REGISTRY."
            return 1
        fi
        if [[ "$chart_name" == redis ]]; then
            case "$container" in
                redis|sentinel|config-init) new="$(_redis_target_image "$new")" || return 1 ;;
            esac
        fi
        if [[ "$new" != "$old" ]]; then changed=true; fi
        expected["$row"]="$new"
        if [[ "$new" != *@* && "${new##*/}" != *:* ]]; then
            log_error "Expected a tag or digest for $ns/$name image $new."
            return 1
        fi
        case "$chart_name:$container" in
            mariadb:mariadb) key=image ;;
            redis:redis|redis:sentinel|redis:config-init) key=image.redis ;;
            redis:exporter) key=image.exporter ;;
            kafka:kafka|kafka:prepare-config) key=image ;;
            kafka:volume-permissions) key=defaultInitContainers.volumePermissions.image ;;
            kafka:auto-discovery) key=defaultInitContainers.autoDiscovery.image ;;
            kafka:jmx-exporter) key=metrics.jmx.image ;;
            opensearch:opensearch|opensearch:configfile|opensearch:keystore|opensearch:opensearch-master-graceful-termination-handler) key=image ;;
            opensearch:fsgroup-volume) key=persistence ;;
            opensearch:sysctl) key=sysctlInit ;;
            sandbox:minio) key=image.minio ;;
            *)
                if [[ "$chart_name/$category" == opensearch/init ]]; then
                    printf '  "%s": "%s"\n' "$container" "$new" >>"$path/init-images.yaml"
                    extra_init=true
                fi
                continue ;;
        esac
        if [[ ${fields[$key]+set} && "${fields[$key]}" != "$new" ]]; then
            log_error "$ns/$release uses different images for the shared Helm field $key."
            return 1
        fi
        fields["$key"]="$new"
    done

    if [[ -n "$acl_target" ]]; then
        redis_acl_workload="$acl_workload"
        redis_acl_image="$acl_target"
    fi
    [[ "$changed" == true || "$needs_upgrade" == true ]] || return 0
    for row in "${!expected[@]}"; do
        [[ "$chart_name" != sandbox || "$row" == 'Deployment minio app minio' ]] || continue
        required_images["${expected[$row]}"]=1
    done

    if [[ "$actual_chart" != "$chart_name-$version" && "$needs_upgrade" != true ]]; then
        # Use the exact installed archive when supplied with a delivery for an older release.
        chart="${BKN_INFRA_CHARTS_DIR}/${actual_chart}.tgz"
        version="${actual_chart#"$chart_name-"}"
    fi
    if [[ ! -s "$chart" ]] || ! metadata="$(helm show chart "$chart")" ||
        ! awk -v name="$chart_name" -v version="$version" '
            $1=="name:" {gsub(/["\047]/,"",$2); n=$2}
            $1=="version:" {gsub(/["\047]/,"",$2); v=$2}
            END {exit !(n==name && v==version)}
        ' <<<"$metadata"; then
        log_error "$ns/$release requires the local Chart $chart_name-$version.tgz in --charts_dir."
        return 1
    fi

    for key in "${!fields[@]}"; do
        new="${fields[$key]}"
        if [[ "$new" == *@* ]]; then
            repo="${new%@*}"
            suffix="${new##*@}"
            if [[ "$chart_name" != kafka ]]; then
                log_error "$ns/$release Chart cannot preserve digest image $new."
                return 1
            fi
        else
            repo="${new%:*}"
            suffix="${new##*:}"
        fi
        case "$chart_name:$key" in
            redis:*) image_args+=(--set-string "$key.repository=${repo#"$OFFLINE_REGISTRY/"}" --set-string "$key.tag=$suffix") ;;
            kafka:*)
                image_args+=(--set-string "$key.repository=${repo#"$OFFLINE_REGISTRY/"}")
                if [[ "$new" == *@* ]]; then
                    image_args+=(--set-string "$key.digest=$suffix")
                else
                    image_args+=(--set-string "$key.tag=$suffix" --set-string "$key.digest=")
                fi ;;
            sandbox:*) image_args+=(--set-string "$key.registry=$OFFLINE_REGISTRY" --set-string "$key.repository=${repo#"$OFFLINE_REGISTRY/"}" --set-string "$key.tag=$suffix") ;;
            opensearch:persistence|opensearch:sysctlInit) image_args+=(--set-string "$key.image=$repo" --set-string "$key.imageTag=$suffix") ;;
            *) image_args+=(--set-string "$key.repository=$repo" --set-string "$key.tag=$suffix") ;;
        esac
    done
    case "$chart_name" in
        redis) image_args+=(--set-string "image.registry=$OFFLINE_REGISTRY") ;;
        kafka) image_args+=(--set-string "global.imageRegistry=$OFFLINE_REGISTRY") ;;
        opensearch)
            image_args+=(--set-string 'global.dockerRegistry=')
            if [[ "$extra_init" == true ]]; then
                _infra_opensearch_init_values "$ns" "$release" "$path" || return 1
                image_args+=(-f "$path/init-values.yaml")
            fi ;;
        mariadb)
            if [[ "$needs_upgrade" == true ]]; then
                image_args+=(--set-string "mariadb.config.maxAllowedPacket=$MARIADB_MAX_ALLOWED_PACKET")
            fi ;;
    esac

    helm_help="$(helm upgrade --help)" || return 1
    if [[ "$helm_help" == *'--dry-run string'* ]]; then dry_run_args=(--dry-run=server); fi
    if [[ "$helm_help" == *'--hide-secret'* ]]; then dry_run_args+=(--hide-secret); fi
    if ! _infra_upgrade_offline_release "$release" "$ns" upgrade "$release" "$chart" -n "$ns" \
        --reuse-values "${image_args[@]}" --no-hooks "${dry_run_args[@]}" >"$path/dry-run"; then
        log_error "Cannot render offline upgrade for $ns/$release."
        return 1
    fi
    if ! (set -o pipefail
        awk '/^NOTES:/{exit} manifest{print} /^MANIFEST:/{manifest=1}' "$path/dry-run" | _infra_image_rows >"$path/rendered"
    ); then return 1; fi
    for row in "${!expected[@]}"; do printf '%s %s\n' "$row" "${expected[$row]}"; done | LC_ALL=C sort >"$path/expected"
    if ! diff -u "$path/expected" <(LC_ALL=C sort "$path/rendered") >&2; then
        log_error "$ns/$release Chart does not render the expected container images."
        return 1
    fi
    printf '%s\n' "$release" "$ns" "$chart" "${image_args[@]}" >"$path/upgrade"
    upgrade_plans+=("$path/upgrade")
}

reconcile_offline_data_images() (
    umask 077
    local plan_dir
    plan_dir="$(mktemp -d)" || return 1
    trap 'rm -rf -- "$plan_dir"' EXIT
    local -A existing_services=() required_images=()
    local -a upgrade_plans=()
    local redis_acl_workload= redis_acl_image=
    local minio_ns="${MINIO_NAMESPACE:-${CORE_NAMESPACE:-${NAMESPACE:-openbkn}}}"
    local minio_service minio_deploy minio_owner minio_manager minio_image minio_target= image plan
    local missing=false
    local -a args=()

    _infra_plan_offline_release mariadb "$MARIADB_NAMESPACE" mariadb "$MARIADB_CHART_VERSION" "$MARIADB_CHART_TGZ" || return 1
    _infra_plan_offline_release redis "$REDIS_NAMESPACE" redis "$REDIS_CHART_VERSION" "$REDIS_CHART_TGZ" || return 1
    _infra_plan_offline_release "$KAFKA_RELEASE_NAME" "$KAFKA_NAMESPACE" kafka "$KAFKA_CHART_VERSION" "$KAFKA_CHART_TGZ" || return 1
    _infra_plan_offline_release "$OPENSEARCH_RELEASE_NAME" "$OPENSEARCH_NAMESPACE" opensearch "$OPENSEARCH_CHART_VERSION" "$OPENSEARCH_CHART_TGZ" || return 1

    minio_service="$(kubectl get service minio -n "$minio_ns" --ignore-not-found -o name)" || return 1
    if [[ -n "$minio_service" ]]; then
        minio_deploy="$(kubectl get deployment minio -n "$minio_ns" --ignore-not-found \
            -o go-template='{{with .metadata.annotations}}{{index . "meta.helm.sh/release-name"}}{{end}}{{"\n"}}{{index .metadata.labels "app.kubernetes.io/managed-by"}}{{"\n"}}{{range .spec.template.spec.containers}}{{if eq .name "minio"}}{{.image}}{{end}}{{end}}')" || return 1
        if [[ -n "$minio_deploy" ]]; then
            { read -r minio_owner; read -r minio_manager; read -r minio_image; } <<<"$minio_deploy"
            case "$minio_owner/$minio_manager" in
                sandbox/Helm)
                    _infra_plan_offline_release sandbox "$minio_ns" sandbox '' '' || return 1 ;;
                /openbkn-deploy|'<no value>/openbkn-deploy')
                    minio_target="$(_infra_offline_image "$minio_image")" || {
                        log_error "Cannot map $minio_ns/minio image $minio_image."; return 1;
                    }
                    if [[ "$minio_target" == "$minio_image" ]]; then minio_target=; fi
                    if [[ -n "$minio_target" ]]; then required_images["$minio_target"]=1; fi ;;
                *) log_info "Reusing $minio_ns/minio managed outside openbkn-deploy and Sandbox." ;;
            esac
        fi
    fi

    for image in "${!required_images[@]}"; do
        log_info "Checking offline data image: $image"
        if ! crictl pull "$image" >/dev/null; then
            log_error "Offline registry cannot serve $image. Mirror this exact image before retrying."
            missing=true
        fi
    done
    if [[ "$missing" == true ]]; then
        log_error 'Offline data image preflight failed; no data service was updated.'
        return 1
    fi
    if [[ ${#upgrade_plans[@]} == 0 && -z "$redis_acl_image" && -z "$minio_target" &&
        ${#existing_services[@]} != 0 ]]; then
        log_info "Existing data service images already use $OFFLINE_REGISTRY."
    fi

    for plan in "${upgrade_plans[@]}"; do
        mapfile -t args <"$plan"
        log_info "Switching ${args[1]}/${args[0]} to offline data images."
        _infra_upgrade_offline_release "${args[0]}" "${args[1]}" upgrade "${args[0]}" "${args[2]}" -n "${args[1]}" \
            --reuse-values "${args[@]:3}" --no-hooks --atomic --wait --timeout=600s >/dev/null || return 1
    done
    if [[ -n "$redis_acl_image" ]]; then
        kubectl set image "$redis_acl_workload" -n "$REDIS_NAMESPACE" "wipe-stale-acl=$redis_acl_image" || return 1
        kubectl rollout status "$redis_acl_workload" -n "$REDIS_NAMESPACE" --timeout=600s || return 1
    fi
    if [[ -n "$minio_target" ]]; then
        kubectl set image deployment/minio -n "$minio_ns" "minio=$minio_target" || return 1
        kubectl rollout status deployment/minio -n "$minio_ns" --timeout=600s || return 1
    fi

    # Existing releases were handled above; the usual installers bootstrap only missing services.
    [[ ${existing_services[mariadb]+set} ]] || install_mariadb || return 1
    [[ ${existing_services[redis]+set} ]] || install_redis || return 1
    [[ ${existing_services[kafka]+set} ]] || install_kafka || return 1
    [[ ${existing_services[opensearch]+set} ]] || install_opensearch || return 1
)
