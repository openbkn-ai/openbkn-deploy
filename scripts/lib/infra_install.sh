# Copyright openbkn.ai
# Licensed under the OpenBKN License. See LICENSE-OPENBKN.txt in the project root.

# Reconcile existing infrastructure only when offline mode is requested.
reconcile_offline_infra_images() {
    [[ "${OFFLINE_MODE}" == true ]] || return 0
    local charts
    charts="$(python3 -c 'import json,sys; print(json.dumps(dict(zip(("mariadb","redis","kafka","opensearch"),sys.argv[1:]))))' "${MARIADB_CHART_TGZ}" "${REDIS_CHART_TGZ}" "${KAFKA_CHART_TGZ}" "${OPENSEARCH_CHART_TGZ}")" || return 1
    OFFLINE_INFRA_CHARTS="${charts}" OFFLINE_REGISTRY="${OFFLINE_REGISTRY}" RESOURCE_NAMESPACE="${RESOURCE_NAMESPACE}" CORE_NAMESPACE="${CORE_NAMESPACE:-openbkn}" MINIO_NAMESPACE="${MINIO_NAMESPACE:-}" \
        python3 "${SCRIPT_DIR}/scripts/lib/offline_infra_images.py"
}

# Only local validation and variable binding; no host or cluster writes.
prepare_infra_install() {
    local charts_dir="" arg component prefix archive metadata failed=false bin
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --charts_dir=*)
                charts_dir="${1#*=}"
                [[ -n "${charts_dir}" ]] || { log_error '--charts_dir requires a directory'; return 1; }
                shift ;;
            --charts_dir)
                [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || { log_error '--charts_dir requires a directory'; return 1; }
                charts_dir="$2"; shift 2 ;;
            *) log_error "Unknown infra install option: $1"; return 1 ;;
        esac
    done
    if [[ "${OFFLINE_MODE}" == true && -z "${charts_dir}" ]]; then
        charts_dir="${SCRIPT_DIR}/charts"
    fi
    if [[ -n "${charts_dir}" && ! -d "${charts_dir}" ]]; then
        log_error "Chart directory does not exist: ${charts_dir}"; return 1
    fi
    if [[ "${OFFLINE_MODE}" == true ]]; then
        [[ "${OFFLINE_REGISTRY}" =~ ^[a-zA-Z0-9][a-zA-Z0-9.:-]*$ ]] || {
            log_error 'Offline registry must be host[:port], without a scheme or namespace.'; return 1;
        }
        for bin in kubeadm kubelet kubectl containerd runc helm crictl iptables conntrack python3 openssl; do
            if ! command -v "${bin}" >/dev/null 2>&1; then
                log_error "Offline prerequisite missing: ${bin}"; failed=true
            fi
        done
        if ! command -v socat >/dev/null 2>&1; then
            log_warn 'Optional host tool socat is missing; port forwarding may depend on it with some container runtimes.'
        fi
        if ! _k8s_bootstrap_version >/dev/null; then
            log_error 'Offline prerequisite: kubeadm must report an exact vX.Y.Z version.'; failed=true
        fi
        if ! k8s_dependency_validate; then
            log_error 'Offline prerequisite: usable kubeadm, kubelet and kubectl versions are required.'; failed=true
        fi
        if ! _k8s_ensure_cni_bin_plugins; then failed=true; fi
        if ! bkn_require_supported_helm; then failed=true; fi
        if ! python3 -c 'import yaml' >/dev/null 2>&1; then
            log_error 'Offline prerequisite missing: Python 3 PyYAML'; failed=true
        fi
        if [[ ! -s "${FLANNEL_MANIFEST_PATH}" ]]; then
            log_error "Missing local Flannel manifest: ${FLANNEL_MANIFEST_PATH}"; failed=true
        fi
        if [[ "${AUTO_INSTALL_LOCALPV}" == true && ! -s "${LOCALPV_MANIFEST_PATH}" ]]; then
            log_error "Missing local storage manifest: ${LOCALPV_MANIFEST_PATH}"; failed=true
        fi
    fi
    if [[ -n "${charts_dir}" ]]; then
        for component in mariadb redis kafka opensearch ingress-nginx; do
            [[ "${component}" != ingress-nginx || "${AUTO_INSTALL_INGRESS_NGINX}" == true ]] || continue
            case "${component}" in
                mariadb) prefix=MARIADB ;;
                redis) prefix=REDIS ;;
                kafka) prefix=KAFKA ;;
                opensearch) prefix=OPENSEARCH ;;
                ingress-nginx) prefix=INGRESS_NGINX ;;
            esac
            arg="${prefix}_CHART_VERSION"
            archive="${charts_dir}/${component}-${!arg}.tgz"
            if [[ ! -s "${archive}" ]]; then
                log_error "Missing local Chart: ${archive}"; failed=true; continue
            fi
            # Inspect only this local archive. Never resolve a remote Chart.
            if ! metadata="$(helm show chart "${archive}" 2>/dev/null)" ||
                ! printf '%s' "${metadata}" | python3 -c '
import sys,yaml
v=yaml.safe_load(sys.stdin)
sys.exit(0 if isinstance(v,dict) and v.get("name")==sys.argv[1] and str(v.get("version"))==sys.argv[2] else 1)
' "${component}" "${!arg}" >/dev/null 2>&1; then
                log_error "Invalid Chart or mismatched name/version: ${archive}"; failed=true; continue
            fi
            printf -v "${prefix}_CHART_TGZ" '%s' "${archive}"
        done
    fi
    [[ "${failed}" != true ]] || {
        log_error 'Infra preflight failed. Prepare all local prerequisites; no infrastructure installation was started.'
        return 1
    }
    if [[ "${OFFLINE_MODE}" == true ]]; then
        log_info "Offline infra: local Charts from ${charts_dir}; image registry ${OFFLINE_REGISTRY}"
        log_info 'Images must already be mirrored; host tools must already be installed. No public download fallback.'
    fi
}
