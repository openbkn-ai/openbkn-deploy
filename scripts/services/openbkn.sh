
# Default OpenBKN namespace
CORE_NAMESPACE="${CORE_NAMESPACE:-openbkn}"

# Set to true in parse_openbkn_args when user passes --namespace/--namespace=… (overrides namespace: in YAML).
CORE_NAMESPACE_FROM_CLI="${CORE_NAMESPACE_FROM_CLI:-false}"

# Default local charts directory
CORE_LOCAL_CHARTS_DIR="${CORE_LOCAL_CHARTS_DIR:-}"
CORE_VERSION_MANIFEST_FILE="${CORE_VERSION_MANIFEST_FILE:-}"
CORE_RUNTIME_PROFILE="${CORE_RUNTIME_PROFILE:-}"
CORE_COMMERCIAL_MANIFEST="${CORE_COMMERCIAL_MANIFEST:-}"
CORE_COMMERCIAL_VALUES="${CORE_COMMERCIAL_VALUES:-}"
CORE_IMAGE_TAG="${CORE_IMAGE_TAG:-}"
CORE_LATEST_SELECTED_BRANCH=""

# --registry=<swr|ghcr|FULL>: alias for image.registry. Empty means "not set on
# CLI"; the swr default is applied in _openbkn_apply_default_set_values only when the
# user did not pass --registry nor an explicit --set image.registry=...
CORE_IMAGE_REGISTRY="${CORE_IMAGE_REGISTRY:-}"

# --dockerhub-mirror=<auto|host|off>: containerd registry mirror for docker.io
# (otel/hydra/postgres/minio) on CN/restricted nets. "off"/empty disables.
# Default "auto" probes a candidate list and picks the first mirror that serves
# this stack's docker.io images over the registry-mirror (?ns=docker.io) protocol
# (sentinel: oryd/hydra; docker.m.daocloud.io 403s namespaced repos there, so a
# fixed default isn't safe). Pass a host to pin one; "off" to disable.
CORE_DOCKERHUB_MIRROR="${CORE_DOCKERHUB_MIRROR:-auto}"

# --latest: when set and no --version_file is given, generate a manifest for
# the checked-out main or release/X.Y.Z branch and use it as the version_file.
CORE_USE_LATEST_MANIFEST="${CORE_USE_LATEST_MANIFEST:-false}"

# Global --set values array
declare -a CORE_SET_VALUES=()

# Core SQL module directories to initialize before installing Core releases.
declare -a CORE_SQL_MODULES=(
    "studio"
    "bkn"
    "vega"
    "agentoperator"
    "sandbox"
)

# Parse bkn-foundry command arguments
parse_openbkn_args() {
    local action="${1:-}"
    shift

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --version=*)
                HELM_CHART_VERSION="${1#*=}"
                shift
                ;;
            --version)
                HELM_CHART_VERSION="$2"
                shift 2
                ;;
            --helm_repo=*)
                HELM_CHART_REPO_URL="${1#*=}"
                shift
                ;;
            --helm_repo)
                HELM_CHART_REPO_URL="$2"
                shift 2
                ;;
            --helm_repo_name=*)
                HELM_CHART_REPO_NAME="${1#*=}"
                shift
                ;;
            --helm_repo_name)
                HELM_CHART_REPO_NAME="$2"
                shift 2
                ;;
            --charts_dir=*)
                CORE_LOCAL_CHARTS_DIR="${1#*=}"
                shift
                ;;
            --charts_dir)
                CORE_LOCAL_CHARTS_DIR="$2"
                shift 2
                ;;
            --version_file=*)
                CORE_VERSION_MANIFEST_FILE="${1#*=}"
                shift
                ;;
            --version_file)
                CORE_VERSION_MANIFEST_FILE="$2"
                shift 2
                ;;
            --commercial-values=*)
                CORE_COMMERCIAL_VALUES="${1#*=}"
                shift
                ;;
            --commercial-values)
                [[ $# -ge 2 && -n "$2" ]] || return 1
                CORE_COMMERCIAL_VALUES="$2"
                shift 2
                ;;
            --commercial-manifest=*)
                CORE_COMMERCIAL_MANIFEST="${1#*=}"
                [[ -n "$CORE_COMMERCIAL_MANIFEST" ]] || return 1
                shift
                ;;
            --commercial-manifest)
                [[ $# -ge 2 && -n "$2" ]] || return 1
                CORE_COMMERCIAL_MANIFEST="$2"
                shift 2
                ;;
            --runtime-profile=*)
                CORE_RUNTIME_PROFILE="${1#*=}"
                shift
                ;;
            --runtime-profile)
                [[ $# -ge 2 && -n "$2" ]] || { log_error '--runtime-profile requires a JSON file'; return 1; }
                CORE_RUNTIME_PROFILE="$2"
                shift 2
                ;;
            --image-tag=*)
                CORE_IMAGE_TAG="${1#*=}"
                [[ -n "${CORE_IMAGE_TAG}" ]] || { log_error '--image-tag requires a tag'; return 1; }
                shift
                ;;
            --image-tag)
                [[ $# -ge 2 && -n "$2" ]] || { log_error '--image-tag requires a tag'; return 1; }
                CORE_IMAGE_TAG="$2"
                shift 2
                ;;
            --registry=*)
                CORE_IMAGE_REGISTRY="${1#*=}"
                [[ -n "${CORE_IMAGE_REGISTRY}" ]] || { log_error '--registry requires a registry'; return 1; }
                shift
                ;;
            --registry)
                [[ $# -ge 2 && -n "$2" ]] || { log_error '--registry requires a registry'; return 1; }
                CORE_IMAGE_REGISTRY="$2"
                shift 2
                ;;
            --dockerhub-mirror=*)
                CORE_DOCKERHUB_MIRROR="${1#*=}"
                shift
                ;;
            --dockerhub-mirror)
                CORE_DOCKERHUB_MIRROR="$2"
                shift 2
                ;;
            --latest)
                CORE_USE_LATEST_MANIFEST="true"
                shift
                ;;
            --force-refresh)
                FORCE_REFRESH_CHARTS="true"
                shift
                ;;
            --namespace=*)
                CORE_NAMESPACE="${1#*=}"
                CORE_NAMESPACE_FROM_CLI="true"
                shift
                ;;
            --namespace)
                CORE_NAMESPACE="$2"
                CORE_NAMESPACE_FROM_CLI="true"
                shift 2
                ;;
            --config=*)
                CONFIG_YAML_PATH="${1#*=}"
                shift
                ;;
            --config)
                CONFIG_YAML_PATH="$2"
                shift 2
                ;;
            --set=*)
                CORE_SET_VALUES+=("${1#*=}")
                shift
                ;;
            --set)
                CORE_SET_VALUES+=("$2")
                shift 2
                ;;
            --api_server_address=*)
                API_SERVER_ADVERTISE_ADDRESS="${1#*=}"
                shift
                ;;
            --api_server_address)
                API_SERVER_ADVERTISE_ADDRESS="$2"
                shift 2
                ;;
            --access_address=*)
                OPENBKN_ACCESS_ADDRESS="${1#*=}"
                shift
                ;;
            --access_address)
                OPENBKN_ACCESS_ADDRESS="$2"
                shift 2
                ;;
            -y|--yes)
                ASSUME_YES="true"
                shift
                ;;
            --force-upgrade)
                FORCE_UPGRADE="true"
                shift
                ;;
            *)
                log_error "Unknown argument: $1"
                return 1
                ;;
        esac
    done
    if [[ -n "${CORE_COMMERCIAL_MANIFEST:-}${CORE_COMMERCIAL_VALUES:-}" && "${action}" != install ]]; then
        log_error '--commercial-manifest and --commercial-values are supported by openbkn install only.'
        return 1
    fi
    if [[ -n "${CORE_IMAGE_TAG}" ]]; then
        [[ "${CORE_IMAGE_TAG}" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$ ]] || { log_error 'Invalid --image-tag'; return 1; }
    fi
}

# Select delivery defaults and reject invalid offline inputs before prompting or
# changing accessAddress. Community aliases keep their existing argument flow.
_openbkn_prepare_edition() {
    local module="$1" version registry="${CORE_IMAGE_REGISTRY:-}"
    [[ "${module}" == openbkn-ee || -n "${CORE_COMMERCIAL_MANIFEST:-}" ]] || return 0
    if [[ -n "${CORE_RUNTIME_PROFILE:-}${CORE_IMAGE_TAG:-}" ]]; then
        log_error 'Commercial installation cannot combine --runtime-profile or --image-tag; use the commercial manifest.'
        return 1
    fi
    local latest=false
    [[ "${CORE_USE_LATEST_MANIFEST:-false}" != true && "${HELM_CHART_VERSION:-}" != dev ]] || latest=true
    # --registry is a registry host for commercial deliveries: namespaces come
    # from the manifests. --offline=<host> remains a compatibility spelling.
    case "${registry}" in
        swr) registry=swr.cn-east-3.myhuaweicloud.com ;;
        ghcr) registry=ghcr.io ;;
    esac
    if [[ "${OFFLINE_REGISTRY_EXPLICIT:-false}" == true ]]; then
        if [[ -n "${registry}" && "${registry%/}" != "${OFFLINE_REGISTRY%/}" ]]; then
            log_error '--registry and --offline specify different image registries.'
            return 1
        fi
        registry="${OFFLINE_REGISTRY}"
    fi
    if [[ "${latest}" != true ]]; then
        [[ -n "${CORE_LOCAL_CHARTS_DIR:-}" && -d "${CORE_LOCAL_CHARTS_DIR}" ]] || {
            log_error 'Commercial offline installation requires --charts_dir=<existing directory>.'; return 1;
        }
    fi
    if [[ -z "${registry}" ]]; then
        if [[ "${latest}" == true && "${OFFLINE_MODE:-false}" != true ]]; then
            registry=swr.cn-east-3.myhuaweicloud.com
        else
            registry="${OFFLINE_REGISTRY}"
        fi
    fi
    [[ "${registry}" =~ ^[A-Za-z0-9][A-Za-z0-9.:-]*/?$ ]] || {
        log_error 'Commercial image registry must be a host[:port], without a scheme or namespace.'; return 1;
    }
    export OFFLINE_REGISTRY="${registry%/}" OFFLINE_MODE=true
    if [[ -z "${CORE_COMMERCIAL_MANIFEST:-}" ]]; then
        version="${HELM_CHART_VERSION:-}"
        if [[ -n "${CORE_VERSION_MANIFEST_FILE:-}" ]]; then
            version="$(_manifest_strip_quotes "$(_manifest_read_top_level_field "${CORE_VERSION_MANIFEST_FILE}" version)")"
        elif [[ -z "${version}" || "${version}" == dev ]]; then
            local platform
            platform="$(resolve_latest_embedded_release_manifest bkn-foundry)"
            version="$(_manifest_strip_quotes "$(_manifest_read_top_level_field "${platform}" version)")"
        fi
        CORE_COMMERCIAL_MANIFEST="${SCRIPT_DIR}/commercial/${version}/commercial-manifest.json"
    fi
    [[ -f "${CORE_COMMERCIAL_MANIFEST}" ]] || {
        log_error "Commercial manifest not found: ${CORE_COMMERCIAL_MANIFEST}; provide --commercial-manifest."; return 1;
    }
    if [[ "${latest}" != true && -z "${CORE_VERSION_MANIFEST_FILE:-}" ]]; then
        version="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["platformVersion"])' "${CORE_COMMERCIAL_MANIFEST}")" || return 1
        if [[ -n "${HELM_CHART_VERSION:-}" && "${HELM_CHART_VERSION}" != "${version}" ]]; then
            log_error '--version does not match the commercial manifest platformVersion.'; return 1
        fi
        CORE_VERSION_MANIFEST_FILE="$(resolve_embedded_release_manifest bkn-foundry "${version}")"
        [[ -f "${CORE_VERSION_MANIFEST_FILE}" ]] || {
            log_error "No platform manifest for ${version}; provide --version_file."; return 1;
        }
    fi
    if [[ "${latest}" != true ]]; then
        python3 "${SCRIPT_DIR}/scripts/lib/commercial_manifest.py" --check-only \
            --manifest "${CORE_COMMERCIAL_MANIFEST}" --community "${CORE_VERSION_MANIFEST_FILE}" \
            --charts "${CORE_LOCAL_CHARTS_DIR}" --registry "${OFFLINE_REGISTRY}" \
            --values "${CORE_COMMERCIAL_VALUES:-}" || return 1
    fi
}

# Target namespace: explicit --namespace overrides namespace: in config.yaml.
_openbkn_resolve_target_namespace() {
    if [[ "${CORE_NAMESPACE_FROM_CLI:-false}" == true ]]; then
        printf '%s' "${CORE_NAMESPACE}"
        return 0
    fi
    local yaml_ns
    yaml_ns="$(bkn_values_namespace_from_config)"
    if [[ -n "${yaml_ns}" ]]; then
        printf '%s' "${yaml_ns}"
    else
        printf '%s' "${CORE_NAMESPACE}"
    fi
}

# Resolve local charts directory for bkn-foundry
_openbkn_resolve_charts_dir() {
    if [[ -n "${CORE_LOCAL_CHARTS_DIR}" ]]; then
        if [[ -d "${CORE_LOCAL_CHARTS_DIR}" ]]; then
            echo "${CORE_LOCAL_CHARTS_DIR}"
        fi
    fi
}

_openbkn_download_charts_dir() {
    if [[ -n "${CORE_LOCAL_CHARTS_DIR}" ]]; then
        ensure_charts_dir "${CORE_LOCAL_CHARTS_DIR}"
        return 0
    fi

    ensure_charts_dir "$(resolve_shared_charts_dir)"
}

_openbkn_auto_resolve_version_manifest() {
    if [[ -n "${CORE_VERSION_MANIFEST_FILE:-}" ]]; then
        return 0
    fi

    local embedded_manifest
    if [[ -n "${HELM_CHART_VERSION:-}" ]]; then
        embedded_manifest="$(resolve_embedded_release_manifest "bkn-foundry" "${HELM_CHART_VERSION}")"
    else
        embedded_manifest="$(resolve_latest_embedded_release_manifest "bkn-foundry")"
    fi
    if [[ -n "${embedded_manifest}" ]]; then
        CORE_VERSION_MANIFEST_FILE="${embedded_manifest}"
    fi
}

_openbkn_require_version_manifest() {
    _openbkn_auto_resolve_version_manifest

    if [[ -z "${CORE_VERSION_MANIFEST_FILE:-}" ]]; then
        log_error "No release manifest found for bkn-foundry. Provide --version or --version_file."
        return 1
    fi
}

_openbkn_resolve_release_version() {
    local release_name="$1"
    _openbkn_require_version_manifest || return 1
    resolve_release_chart_version "${CORE_VERSION_MANIFEST_FILE:-}" "bkn-foundry" "${HELM_CHART_VERSION:-}" "${release_name}" "${HELM_CHART_VERSION:-}"
}

_openbkn_resolve_chart_name() {
    local release_name="$1"
    _openbkn_require_version_manifest || return 1
    resolve_release_chart_name "${CORE_VERSION_MANIFEST_FILE:-}" "bkn-foundry" "${HELM_CHART_VERSION:-}" "${release_name}" "${release_name}"
}

_openbkn_release_names() {
    _openbkn_require_version_manifest || return 1
    get_release_manifest_release_names "${CORE_VERSION_MANIFEST_FILE}" "bkn-foundry" "${HELM_CHART_VERSION:-}"
}

# Release names for uninstall/status: manifest when resolvable, otherwise fall
# back to what is actually installed in the namespace — keeps both actions
# working offline while the repo carries no release manifest (pre-first-release).
# log_error writes to stdout, so the probe must swallow BOTH streams or the
# error text would be captured into the release-name list.
_openbkn_release_names_or_installed() {
    local namespace="$1"
    if _openbkn_require_version_manifest >/dev/null 2>&1; then
        get_release_manifest_release_names "${CORE_VERSION_MANIFEST_FILE}" "bkn-foundry" "${HELM_CHART_VERSION:-}"
        return 0
    fi
    helm list -q -n "${namespace}" 2>/dev/null || true
}

init_openbkn_databases() {
    local sql_base_dir
    sql_base_dir="$(resolve_versioned_sql_dir "bkn-foundry" "${HELM_CHART_VERSION:-}")"

    if ! is_rds_internal; then
        warn_external_rds_sql_required "BKN Foundry" "${sql_base_dir}"
        log_warn "Skipping automatic BKN Foundry database initialization (external RDS)"
        return 0
    fi

    # If the manifest declares a stage:pre data-migrator release, the chart
    # hook owns DB init; the script must not also run the SQL files.
    _openbkn_require_version_manifest || return 1
    if should_skip_db_init_for_manifest "${CORE_VERSION_MANIFEST_FILE}"; then
        log_info "bkn-foundry manifest ${CORE_VERSION_MANIFEST_FILE} has pre-stage data-migrator, skipping SQL initialization"
        return 0
    fi

    local -a sql_modules=()
    bkn_mapfile_compat sql_modules list_versioned_sql_modules "bkn-foundry" "${HELM_CHART_VERSION:-}"
    if [[ ${#sql_modules[@]} -eq 0 ]]; then
        log_info "Skipping BKN Foundry database initialization: no SQL module directories found in ${sql_base_dir}"
        return 0
    fi

    local module_name
    local sql_dir
    for module_name in "${sql_modules[@]}"; do
        sql_dir="${sql_base_dir}/${module_name}"

        if ! init_module_database_if_present "${module_name}" "${sql_dir}" "${module_name}"; then
            log_error "Failed to initialize database for module: ${module_name}"
            return 1
        fi
    done
}

download_openbkn() {
    log_info "Downloading BKN Foundry charts..."
    ensure_helm_available
    _openbkn_resolve_latest_manifest || return 1
    _openbkn_require_version_manifest || return 1

    HELM_CHART_REPO_NAME="${HELM_CHART_REPO_NAME:-openbkn}"
    HELM_CHART_REPO_URL="${HELM_CHART_REPO_URL:-https://openbkn-ai.github.io/helm-repo/}"

    local charts_dir
    charts_dir="$(_openbkn_download_charts_dir)"

    parse_manifest_source "${CORE_VERSION_MANIFEST_FILE:-}"
    ensure_chart_source "${HELM_CHART_REPO_NAME}" "${HELM_CHART_REPO_URL}"

    local -a release_names=()
    bkn_mapfile_compat release_names _openbkn_release_names
    local release_name
    local release_version
    local chart_name
    for release_name in "${release_names[@]}"; do
        release_version="$(_openbkn_resolve_release_version "${release_name}")"
        chart_name="$(_openbkn_resolve_chart_name "${release_name}")"
        download_chart_to_cache "${charts_dir}" "${HELM_CHART_REPO_NAME}" "${chart_name}" "${release_version}" "${FORCE_REFRESH_CHARTS:-false}"
    done
}

# Find local chart tgz for a given release name
_openbkn_find_local_chart() {
    local charts_dir="$1"
    local chart_name="$2"
    find_cached_chart_tgz "${charts_dir}" "${chart_name}"
}

# Resolve OPENBKN_INSTANCE_ID for bkn-safe: the instance identity a license
# activation binds to. It must stay identical across Pod rebuilds and upgrades —
# a changed identity changes the fingerprint and invalidates an activated
# license (openbkn-ai/bkn-foundry#508).
#
# An identity already recorded in the cluster always wins, so re-running the
# installer can never move it. Otherwise it is DERIVED from the node the license
# is meant to be bound to:
#
#   status.nodeInfo.systemUUID — the host's DMI product_uuid as reported by
#     kubelet. Lives in firmware, so it survives an OS reinstall and changes
#     only when the machine does: exactly the licensing boundary.
#   status.nodeInfo.machineID — the host's /etc/machine-id, for hosts whose DMI
#     kubelet cannot read (restricted or containerised kubelets). Weaker (a host
#     OS reinstall regenerates it) but still host-scoped and durable.
#
# Reading them through the API server means no hostPath mount, no root in the
# container, and it works from wherever the installer runs.
#
# Never generate a value here: a random UUID would be stable in this cluster but
# meaningless as a machine identity and would travel with any copy of config.yaml.
# When nothing can be derived, emit nothing and warn — bkn-safe then reports an
# unlicensed instance instead of activating against an identity that will drift.
_bkn_safe_instance_id() {
    local namespace="$1"
    local existing derived

    existing="$(kubectl get configmap bkn-safe-instance-id -n "${namespace}" \
        -o jsonpath='{.data.OPENBKN_INSTANCE_ID}' 2>/dev/null || true)"
    derived="$(_bkn_safe_derive_instance_id)"

    if [[ -n "${existing}" ]]; then
        # Sticky by design, but say so when the host stopped matching: someone
        # replaced the node, and the license is still bound to the old one.
        # The warning goes to stderr — this function's stdout IS the identity.
        if [[ -n "${derived}" && "${derived}" != "${existing}" ]]; then
            log_warn "bkn-safe instance identity ${existing} is kept, but this cluster now derives ${derived} — the node it was bound to was replaced. The activated license stays on the old identity; unbind and reactivate to move it." >&2
        fi
        printf '%s' "${existing}"
        return 0
    fi

    printf '%s' "${derived}"
}

# Derive a host-scoped instance identity from the cluster's nodes. Deterministic
# node choice (lowest name among control-plane nodes, else any node): a
# multi-node cluster must resolve the same identity on every run. Prints nothing
# when no node reports a usable value.
_bkn_safe_derive_instance_id() {
    local selector field candidate
    for field in systemUUID machineID; do
        for selector in "-l node-role.kubernetes.io/control-plane" ""; do
            # Sorted here rather than with `kubectl --sort-by`: there sorting is
            # a printer concern, and the identity of a whole install should not
            # rest on how it composes with -o jsonpath across kubectl versions.
            # One "<node-name> <value>" line per node; nodes that report nothing
            # yield a name-only line and are skipped.
            while read -r _ candidate; do
                if _bkn_safe_usable_instance_id "${candidate}"; then
                    printf '%s' "${candidate}"
                    return 0
                fi
            done <<EOF
$(_bkn_safe_node_field "${selector}" "${field}" | sort)
EOF
        done
    done
    return 0
}

# One "<node-name> <field-value>" line per node, unsorted.
_bkn_safe_node_field() {
    local selector="$1" field="$2"
    # shellcheck disable=SC2086
    kubectl get nodes ${selector} -o \
        jsonpath="{range .items[*]}{.metadata.name}{' '}{.status.nodeInfo.${field}}{'\n'}{end}" \
        2>/dev/null || true
}

# Reject firmware placeholders that several vendors ship identically on every
# unit — using one would hand unrelated hosts a single identity.
_bkn_safe_usable_instance_id() {
    local lowered
    # tr, not ${1,,}: deploy.sh also runs on macOS, whose /bin/bash is 3.2 and
    # has no case-conversion expansion.
    lowered="$(printf '%s' "${1:-}" | tr 'A-Z' 'a-z')"
    case "${lowered}" in
        ""|none|"not specified"|"default string"|\
        00000000-0000-0000-0000-000000000000|\
        ffffffff-ffff-ffff-ffff-ffffffffffff|\
        03000200-0400-0500-0006-000700080009)
            return 1
            ;;
    esac
    return 0
}

# Complete operator input before resolving remote versions or bootstrapping infra.
_openbkn_configure_initial_password_before_install() {
    local namespace installed=false manifest releases name
    namespace="$(_openbkn_resolve_target_namespace)"
    if _openbkn_release_exists bkn-safe "${namespace}"; then
        installed=true
    fi
    manifest="${CORE_VERSION_MANIFEST_FILE:-}"
    if [[ -z "${manifest}" ]]; then
        if [[ "${CORE_USE_LATEST_MANIFEST:-false}" == true ]]; then
            manifest="${SCRIPT_DIR}/scripts/bkn-foundry.template.yaml"
        else
            manifest="$(resolve_embedded_release_manifest bkn-foundry "${HELM_CHART_VERSION:-}")"
            [[ -n "${manifest}" ]] || manifest="$(resolve_latest_embedded_release_manifest bkn-foundry)"
            [[ -n "${manifest}" ]] || manifest="${SCRIPT_DIR}/scripts/bkn-foundry.template.yaml"
        fi
    fi
    releases="$(get_release_manifest_release_names "${manifest}" bkn-foundry)" || return 1
    local -a names=()
    while IFS= read -r name; do names+=("${name}"); done <<< "${releases}"
    _openbkn_prepare_initial_password "${installed}" "${names[@]}"
}

# Called only for a new bkn-safe application release, never by infra/config.
_openbkn_prepare_initial_password() {
    local installed="$1"
    shift
    if [[ "${installed}" == "true" ]]; then
        log_info "Existing bkn-safe: retaining administrator account settings; no password initialization prompt."
        return 0
    fi
    local release selected=false
    for release in "$@"; do
        [[ "${release}" != "bkn-safe" ]] || selected=true
    done
    [[ "${selected}" == "true" ]] || return 0
    _openbkn_write_initial_password
}

# Read the single-quoted scalar emitted by yaml_quote without splitting spaces.
_openbkn_read_initial_password() {
    [[ -f "${CONFIG_YAML_PATH}" ]] || return 0
    awk '
        /^bknSafe:[[:space:]]*(#.*)?$/ { inside=1; next }
        inside && /^[^[:space:]#]/ { exit }
        inside && /^  initialPassword:/ {
            sub(/^  initialPassword:[[:space:]]*/, "")
            q=sprintf("%c", 39)
            if (substr($0,1,1)==q) {
                value=""
                for (i=2;i<=length($0);i++) {
                    c=substr($0,i,1)
                    if (c==q) {
                        if (substr($0,i+1,1)==q) { value=value q; i++ }
                        else break
                    } else value=value c
                }
                print value
            } else {
                sub(/[[:space:]]+#.*$/, ""); sub(/[[:space:]]+$/, "")
                if ($0 != "null" && $0 != "~") print
            }
            exit
        }
    ' "${CONFIG_YAML_PATH}"
}

_openbkn_write_initial_password() {
    local config="${CONFIG_YAML_PATH}" state password confirm tmp quoted
    [[ -f "${config}" ]] || { log_error "Configuration file not found: ${config}"; return 1; }
    # Only edit the block-style bknSafe section generated by config generate.
    # Refuse other forms rather than risk overwriting an existing credential.
    state="$(awk '
        /^bknSafe:[[:space:]]*(#.*)?$/ { if (found++) { print "unsupported"; exit }; inside=1; next }
        /^bknSafe:/ { print "unsupported"; exit }
        inside && /^[^[:space:]#]/ { inside=0 }
        inside && /^  initialPassword:[[:space:]]*[^[:space:]#]/ { print "present"; exit }
    ' "${config}")" || return 1
    case "${state}" in
        present) log_info 'Administrator initial password already configured; retaining it without prompting.'; return 0 ;;
        unsupported) log_error 'Unsupported bknSafe configuration format; use a block-style section.'; return 1 ;;
    esac
    password="${BKN_SAFE_INITIAL_PASSWORD:-}"
    if [[ -z "${password}" && -t 0 && "${ASSUME_YES:-false}" != true ]]; then
        IFS= read -r -s -p 'Console admin initial password [Enter = random 8 chars]: ' password || return 1
        printf '\n' >&2
        if [[ -n "${password}" ]]; then
            IFS= read -r -s -p 'Confirm password: ' confirm || return 1
            printf '\n' >&2
            if [[ "${password}" != "${confirm}" ]]; then
                log_warn 'Passwords do not match — generating a random one instead.'
                password=""
            fi
        fi
    fi
    [[ -n "${password}" ]] || password="$(generate_random_password 8)" || return 1
    case "${password}" in
        *$'\n'*|*$'\r'*) log_error 'Password must not contain line breaks.'; return 1 ;;
    esac
    quoted="$(yaml_quote "${password}")" || return 1
    tmp="$(mktemp "${config}.tmp.XXXXXX")" || return 1
    chmod 600 "${tmp}" || { rm -f "${tmp}"; return 1; }
    if [[ "$(id -u)" == 0 ]]; then
        chown --reference="${config}" "${tmp}" || { rm -f "${tmp}"; return 1; }
    fi
    if ! BKN_INITIAL_PASSWORD_VALUE="${quoted}" awk '
        /^bknSafe:[[:space:]]*(#.*)?$/ { print; inside=1; found=1; next }
        inside && /^[^[:space:]#]/ { if (!written) { print "  initialPassword: " ENVIRON["BKN_INITIAL_PASSWORD_VALUE"]; written=1 }; inside=0 }
        inside && /^  initialPassword:/ { print "  initialPassword: " ENVIRON["BKN_INITIAL_PASSWORD_VALUE"]; written=1; next }
        { print }
        END { if (!found) print "bknSafe:"; if (!written) print "  initialPassword: " ENVIRON["BKN_INITIAL_PASSWORD_VALUE"] }
    ' "${config}" >"${tmp}" || ! mv -f "${tmp}" "${config}"; then
        rm -f "${tmp}"; log_error 'Cannot save administrator initial password.'; return 1
    fi
    log_info 'Administrator initial password saved in bknSafe.initialPassword (mode 0600); value is not displayed.'
}

# Per-release extra values, filled into CORE_RELEASE_EXTRA_SETS (--set) and
# CORE_RELEASE_EXTRA_SET_STRINGS (--set-string).
# bkn-safe: pass the per-install platform initial password recorded in
# config.yaml during application installation (seeded admin + users created without an
# explicit password — no baked-in default), plus the license instance identity.
# Applied BEFORE CORE_SET_VALUES so an explicit --set config.initialPassword=...
# still wins.
CORE_RELEASE_EXTRA_SETS=()
CORE_RELEASE_EXTRA_SET_STRINGS=()

OPENBKN_TRACE_CORE_SECRET="${OPENBKN_TRACE_CORE_SECRET:-bkn-trace-core-mariadb}"
OPENBKN_TRACE_DATABASE="bkn_trace"
OPENBKN_TRACE_INGEST_SECRET="${OPENBKN_TRACE_INGEST_SECRET:-bkn-trace-evidence-ingest}"
# One definition of where Evidence goes. Producers use different value keys, so
# repeating the literal per release is how they drift apart — and a producer
# posting to the wrong path fails the same silent way an unwired one does.
OPENBKN_TRACE_EVIDENCE_INGEST_URL="${OPENBKN_TRACE_EVIDENCE_INGEST_URL:-http://agent-observability:8080/api/agent-observability/v1/evidence/events}"
OPENBKN_TRACE_ARTIFACT_INGEST_URL="${OPENBKN_TRACE_ARTIFACT_INGEST_URL:-http://agent-observability:8080/api/agent-observability/v1/evidence/artifacts}"
OPENBKN_TRACE_OPENSEARCH_SECRET="${OPENBKN_TRACE_OPENSEARCH_SECRET:-bkn-trace-opensearch}"
OPENBKN_TRACE_KAFKA_SECRET="${OPENBKN_TRACE_KAFKA_SECRET:-bkn-trace-evidence-kafka}"
OPENBKN_TRACE_KAFKA_SOURCE_SECRET="${OPENBKN_TRACE_KAFKA_SOURCE_SECRET:-${KAFKA_SASL_SECRET_NAME:-kafka-sasl}}"
OPENBKN_TRACE_ADMISSION_POLICY_URL="${OPENBKN_TRACE_ADMISSION_POLICY_URL:-http://agent-observability-internal:8081/api/agent-observability/v1/internal/trace-evidence/policy}"
OPENBKN_TRACE_ADMISSION_CONFIGURATION_URL="${OPENBKN_TRACE_ADMISSION_CONFIGURATION_URL:-http://agent-observability-internal:8081/api/agent-observability/v1/internal/trace-evidence/configuration}"
OPENBKN_TRACE_ADMISSION_HEARTBEAT_URL="${OPENBKN_TRACE_ADMISSION_HEARTBEAT_URL:-http://agent-observability-internal:8081/api/agent-observability/v1/internal/trace-evidence/endpoints:heartbeat}"
OPENBKN_TRACE_ADMISSION_ACK_URL_BASE="${OPENBKN_TRACE_ADMISSION_ACK_URL_BASE:-http://agent-observability-internal:8081/api/agent-observability/v1/internal/trace-evidence/operations}"
_openbkn_trace_kafka_brokers() {
    local host port
    host="$(config_yaml_dep_field mq mqHost)"
    port="$(config_yaml_dep_field mq mqPort)"
    host="${host:-${KAFKA_RELEASE_NAME:-kafka}.${KAFKA_NAMESPACE:-resource}.svc.cluster.local}"
    port="${port:-9092}"
    printf '%s:%s' "${host}" "${port}"
}

_openbkn_trace_opensearch_protocol() {
    local protocol="${1:-}"
    protocol="${protocol:-$(config_yaml_dep_field opensearch protocol)}"
    printf '%s' "${protocol:-http}"
}

_openbkn_trace_opensearch_endpoint() {
    local protocol host port
    protocol="$(_openbkn_trace_opensearch_protocol)"
    host="$(config_yaml_dep_field opensearch host)"
    port="$(config_yaml_dep_field opensearch port)"
    port="${port:-9200}"
    printf '%s://%s:%s' "${protocol}" "${host}" "${port}"
}

# Fixed internal control endpoints need no OAuth or signing material.
_openbkn_trace_admission_values() {
    local prefix="$1"
    CORE_RELEASE_EXTRA_SET_STRINGS+=(
        "${prefix}.traceAdmission.policyURL=${OPENBKN_TRACE_ADMISSION_POLICY_URL}"
        "${prefix}.traceAdmission.configurationURL=${OPENBKN_TRACE_ADMISSION_CONFIGURATION_URL}"
        "${prefix}.traceAdmission.heartbeatURL=${OPENBKN_TRACE_ADMISSION_HEARTBEAT_URL}"
        "${prefix}.traceAdmission.ackURLBase=${OPENBKN_TRACE_ADMISSION_ACK_URL_BASE}"
    )
}

_openbkn_trace_admission_values_operator() {
    local prefix="$1"
    CORE_RELEASE_EXTRA_SET_STRINGS+=(
        "${prefix}.trace_admission.policy_url=${OPENBKN_TRACE_ADMISSION_POLICY_URL}"
        "${prefix}.trace_admission.configuration_url=${OPENBKN_TRACE_ADMISSION_CONFIGURATION_URL}"
        "${prefix}.trace_admission.heartbeat_url=${OPENBKN_TRACE_ADMISSION_HEARTBEAT_URL}"
        "${prefix}.trace_admission.ack_url_base=${OPENBKN_TRACE_ADMISSION_ACK_URL_BASE}"
    )
}

# The chart defaults keep standalone development lightweight. A complete
# OpenBKN installation, however, must make managed Agent conversations durable
# and queryable after agent-observability restarts. The trace/log indexes below
# must track the bundled Collector's ss4o dataset=default and namespace=namespace.
_openbkn_trace_profile_sets() {
    local release_name="$1"
    case "${release_name}" in
        agent-observability)
            CORE_RELEASE_EXTRA_SETS+=(
                "core.store=mariadb"
                "core.mariadb.existingSecret=${OPENBKN_TRACE_CORE_SECRET}"
                "core.projection.enabled=true"
                "evidence.store=opensearch"
                "evidence.ingestAuth.existingSecret=${OPENBKN_TRACE_INGEST_SECRET}"
                "evidence.ingestAuth.secretKey=token"
                "kafkaConsumers.evidence.enabled=true"
                "kafkaConsumers.evidence.brokers[0]=$(_openbkn_trace_kafka_brokers)"
                "kafkaConsumers.evidence.topic=openbkn.evidence.v1"
                "kafkaConsumers.evidence.consumerGroup=bkn-trace-evidence-ledger-v1"
                "kafkaConsumers.evidence.saslMechanism=${OPENBKN_TRACE_KAFKA_SASL_MECHANISM:-PLAIN}"
                "kafkaConsumers.evidence.existingSecret.name=${OPENBKN_TRACE_KAFKA_SECRET}"
                "kafkaConsumers.evidence.existingSecret.usernameKey=username"
                "kafkaConsumers.evidence.existingSecret.passwordKey=password"
                "opensearch.traceIndex=ss4o_traces-default-namespace"
                "opensearch.logIndex=ss4o_logs-default-namespace"
                "opensearch.traceTimestampPipeline=bkn-trace-span-timestamp-v1"
                "opensearch.traceTimestampPipelineRevision=index-default-pipeline-v1"
            )
            if [[ "$(_openbkn_trace_opensearch_protocol)" == "https" ]]; then
                CORE_RELEASE_EXTRA_SETS+=(
                    "opensearch.endpoint=$(_openbkn_trace_opensearch_endpoint)"
                    "opensearch.auth.enabled=true"
                    "opensearch.auth.existingSecret=${OPENBKN_TRACE_OPENSEARCH_SECRET}"
                )
            fi
            ;;
        otelcol-contrib)
            CORE_RELEASE_EXTRA_SET_STRINGS+=(
                "traceAdmission.policyURL=${OPENBKN_TRACE_ADMISSION_POLICY_URL}"
                "traceAdmission.configurationURL=${OPENBKN_TRACE_ADMISSION_CONFIGURATION_URL}"
                "traceAdmission.heartbeatURL=${OPENBKN_TRACE_ADMISSION_HEARTBEAT_URL}"
                "traceAdmission.ackURLBase=${OPENBKN_TRACE_ADMISSION_ACK_URL_BASE}"
            )
            if [[ "$(_openbkn_trace_opensearch_protocol)" == "https" ]]; then
                CORE_RELEASE_EXTRA_SETS+=(
                    "opensearchExporter.http.endpoint=$(_openbkn_trace_opensearch_endpoint)"
                    "opensearchExporter.http.tls.insecure=false"
                    "opensearchExporter.auth.enabled=true"
                    "opensearchExporter.auth.existingSecret=${OPENBKN_TRACE_OPENSEARCH_SECRET}"
                )
            fi
            ;;
        agent-retrieval)
            CORE_RELEASE_EXTRA_SETS+=(
                "observability.trace.enabled=true"
                "observability.log.enabled=true"
                "observability.lifecycle.core_url=http://agent-observability-internal:8081"
                "observability.evidence.artifact_endpoint=${OPENBKN_TRACE_ARTIFACT_INGEST_URL}"
                "observability.evidence.artifact_secret_name=${OPENBKN_TRACE_INGEST_SECRET}"
                "observability.evidence.artifact_secret_key=token"
            )
            _openbkn_trace_admission_values "observability.evidencePublisher" agent-retrieval
            CORE_RELEASE_EXTRA_SETS+=(
                "observability.evidencePublisher.enabled=true"
                "observability.evidencePublisher.brokers=$(_openbkn_trace_kafka_brokers)"
                "observability.evidencePublisher.usernameSecretName=${OPENBKN_TRACE_KAFKA_SECRET}"
                "observability.evidencePublisher.passwordSecretName=${OPENBKN_TRACE_KAFKA_SECRET}"
            )
            ;;
        vega-backend)
            # A different chart generation, so the same three facts live under
            # different keys. Both the URL and the Secret name must be set: each
            # gates its own env block in the template, and the token alone —
            # without an ingest URL — writes nowhere.
            CORE_RELEASE_EXTRA_SETS+=(
                "bknTrace.evidence.ingestUrl=${OPENBKN_TRACE_EVIDENCE_INGEST_URL}"
                "bknTrace.evidence.artifactIngestUrl=${OPENBKN_TRACE_ARTIFACT_INGEST_URL}"
                "bknTrace.evidence.ingestTokenSecretName=${OPENBKN_TRACE_INGEST_SECRET}"
                "bknTrace.evidence.ingestTokenSecretKey=token"
            )
            ;;
        bkn-backend)
            _openbkn_trace_admission_values "bknTrace.evidencePublisher"
            CORE_RELEASE_EXTRA_SETS+=(
                "bknTrace.evidencePublisher.enabled=true"
                "bknTrace.evidencePublisher.brokers=$(_openbkn_trace_kafka_brokers)"
                "bknTrace.evidencePublisher.usernameSecretName=${OPENBKN_TRACE_KAFKA_SECRET}"
                "bknTrace.evidencePublisher.usernameSecretKey=username"
                "bknTrace.evidencePublisher.passwordSecretName=${OPENBKN_TRACE_KAFKA_SECRET}"
                "bknTrace.evidencePublisher.passwordSecretKey=password"
                "bknTrace.evidencePublisher.producerId=bkn-backend"
                "bknTrace.evidencePublisher.workloadIdentity=bkn-backend"
                "bknTrace.evidencePublisher.producerStreamId=bkn-backend"
                "bknTrace.evidencePublisher.queueMaxRecords=4096"
                "bknTrace.evidencePublisher.queueMaxBytes=67108864"
                "bknTrace.evidencePublisher.maxRecordBytes=1048576"
                "bknTrace.evidencePublisher.maxAttempts=3"
                "bknTrace.evidencePublisher.retryBackoffMs=100"
            )
            ;;
        ontology-query)
            _openbkn_trace_admission_values "bknTrace.evidencePublisher"
            CORE_RELEASE_EXTRA_SETS+=(
                "bknTrace.evidencePublisher.enabled=true"
                "bknTrace.evidencePublisher.brokers=$(_openbkn_trace_kafka_brokers)"
                "bknTrace.evidencePublisher.usernameSecretName=${OPENBKN_TRACE_KAFKA_SECRET}"
                "bknTrace.evidencePublisher.usernameSecretKey=username"
                "bknTrace.evidencePublisher.passwordSecretName=${OPENBKN_TRACE_KAFKA_SECRET}"
                "bknTrace.evidencePublisher.passwordSecretKey=password"
                "bknTrace.evidencePublisher.producerId=ontology-query"
                "bknTrace.evidencePublisher.workloadIdentity=ontology-query"
                "bknTrace.evidencePublisher.producerStreamId=ontology-query"
                "bknTrace.evidencePublisher.queueMaxRecords=4096"
                "bknTrace.evidencePublisher.queueMaxBytes=67108864"
                "bknTrace.evidencePublisher.maxRecordBytes=1048576"
                "bknTrace.evidencePublisher.maxAttempts=3"
                "bknTrace.evidencePublisher.retryBackoffMs=100"
            )
            ;;
        agent-operator-integration)
            _openbkn_trace_admission_values_operator "observability.evidence.publisher"
            CORE_RELEASE_EXTRA_SETS+=(
                "observability.evidence.publisher.brokers=$(_openbkn_trace_kafka_brokers)"
                "observability.evidence.publisher.credentials_secret_name=${OPENBKN_TRACE_KAFKA_SECRET}"
                "observability.evidence.publisher.username_secret_key=username"
                "observability.evidence.publisher.password_secret_key=password"
                "observability.evidence.publisher.producer_id=agent-operator-integration"
                "observability.evidence.publisher.producer_stream_id=agent-operator-integration"
                "observability.evidence.publisher.workload_identity=agent-operator-integration"
                "observability.evidence.publisher.queue_max_records=4096"
                "observability.evidence.publisher.queue_max_bytes=67108864"
                "observability.evidence.publisher.max_record_bytes=1048576"
                "observability.evidence.publisher.max_attempts=3"
                "observability.evidence.publisher.retry_backoff_ms=100"
            )
            CORE_RELEASE_EXTRA_SETS+=(
                "observability.audit.publisher.brokers=$(_openbkn_trace_kafka_brokers)"
                "observability.audit.publisher.credentials_secret_name=${OPENBKN_TRACE_KAFKA_SECRET}"
                "observability.audit.publisher.username_secret_key=username"
                "observability.audit.publisher.password_secret_key=password"
            )
            ;;
        bkn-agent)
            CORE_RELEASE_EXTRA_SETS+=(
                "observability.bknTraceArtifactIngestUrl=${OPENBKN_TRACE_ARTIFACT_INGEST_URL}"
                "observability.bknTraceArtifactIngestTokenSecretName=${OPENBKN_TRACE_INGEST_SECRET}"
                "observability.bknTraceArtifactIngestTokenSecretKey=token"
            )
            _openbkn_trace_admission_values "observability.evidencePublisher" bkn-agent
            CORE_RELEASE_EXTRA_SETS+=(
                "observability.evidencePublisher.enabled=true"
                "observability.evidencePublisher.brokers=$(_openbkn_trace_kafka_brokers)"
                "observability.evidencePublisher.credentialsSecretName=${OPENBKN_TRACE_KAFKA_SECRET}"
                "observability.evidencePublisher.usernameSecretKey=username"
                "observability.evidencePublisher.passwordSecretKey=password"
                "observability.evidencePublisher.queueMaxRecords=4096"
                "observability.evidencePublisher.queueMaxBytes=67108864"
                "observability.evidencePublisher.maxRecordBytes=1048576"
                "observability.evidencePublisher.maxAgeS=30"
                "observability.evidencePublisher.maxAttempts=3"
                "observability.evidencePublisher.retryBackoffMs=100"
            )
            ;;
    esac
}

# Releases that write Evidence and therefore must receive the installer-managed
# ingest Secret. Chart defaults stay empty for standalone deployments; the
# complete product install is responsible for wiring every producer here.
_OPENBKN_TRACE_EVIDENCE_PRODUCERS=(
    agent-retrieval
    vega-backend
    bkn-backend
    ontology-query
    bkn-agent
    agent-operator-integration
)

# Env vars that used to be written into the Deployment as a literal value and
# are now sourced from a Secret.
_OPENBKN_ENV_MOVED_TO_SECRET=(
    BKN_TRACE_EVIDENCE_INGEST_TOKEN
)

_OPENBKN_AGENT_RETRIEVAL_LEGACY_EVIDENCE_ENVS=(
    BKN_TRACE_EVIDENCE_INGEST_URL
    BKN_TRACE_EVIDENCE_INGEST_TOKEN
    BKN_TRACE_EVIDENCE_TIMEOUT_MS
)

# Kubernetes merges a container's env list by name, so an entry that carried a
# literal `value` keeps it while the new render adds `valueFrom` — and a
# container may not have both:
#
#   env[N].valueFrom: Invalid value: "": may not be specified when `value` is not empty
#
# helm upgrade cannot resolve that on its own; the stale entry has to go first.
# Every deployment installed before the token moved into a Secret hits this, so
# without this step "upgrade the existing installation" simply fails — the same
# class of blocker as the Secret key rename, and the one an operator is least
# equipped to diagnose from the message above.
#
# Dropping the whole entry rather than just its value keeps this a single
# strategic-merge patch, and the chart re-adds it in the same upgrade.
# Deliberately quiet when there is nothing to do: fresh installs and
# already-migrated ones must not print a scary line about Secrets.
_openbkn_drop_literal_env_now_from_secret() {
    local release_name="$1"
    local namespace="$2"
    local env_name current_value container_name

    kubectl get deployment "${release_name}" -n "${namespace}" >/dev/null 2>&1 || return 0

    # The strategic patch addresses the container by name. It happens to equal
    # the release name for every release here, but reading it costs one call and
    # removes a coincidence the next chart is free to break.
    container_name="$(kubectl get deployment "${release_name}" -n "${namespace}" \
        -o jsonpath='{.spec.template.spec.containers[0].name}' 2>/dev/null)"
    [[ -n "${container_name}" ]] || return 0

    for env_name in "${_OPENBKN_ENV_MOVED_TO_SECRET[@]}"; do
        # A literal survivor has .value set. One already sourced from a Secret
        # has only .valueFrom, so this reads empty and is left alone.
        current_value="$(kubectl get deployment "${release_name}" -n "${namespace}" \
            -o "jsonpath={.spec.template.spec.containers[0].env[?(@.name=='${env_name}')].value}" 2>/dev/null)"
        [[ -n "${current_value}" ]] || continue

        if kubectl patch deployment "${release_name}" -n "${namespace}" --type=strategic \
            -p "{\"spec\":{\"template\":{\"spec\":{\"containers\":[{\"name\":\"${container_name}\",\"env\":[{\"name\":\"${env_name}\",\"\$patch\":\"delete\"}]}]}}}}" >/dev/null 2>&1; then
            log_info "${release_name}: dropped literal ${env_name} so the upgrade can source it from a Secret"
        else
            log_warn "${release_name}: could not drop literal ${env_name}; the upgrade will fail while both value and valueFrom are set"
        fi
    done

    # Helm preserves list entries omitted by the new chart because env is a
    # strategic-merge list. Remove the retired HTTP Evidence settings entirely
    # for agent-retrieval so upgrades cannot leave stale endpoint/credential
    # values in the pod template.
    if [[ "${release_name}" == "agent-retrieval" ]]; then
        for env_name in "${_OPENBKN_AGENT_RETRIEVAL_LEGACY_EVIDENCE_ENVS[@]}"; do
            current_value="$(kubectl get deployment "${release_name}" -n "${namespace}" \
                -o "jsonpath={.spec.template.spec.containers[0].env[?(@.name=='${env_name}')].name}" 2>/dev/null)"
            [[ -n "${current_value}" ]] || continue
            if kubectl patch deployment "${release_name}" -n "${namespace}" --type=strategic \
                -p "{\"spec\":{\"template\":{\"spec\":{\"containers\":[{\"name\":\"${container_name}\",\"env\":[{\"name\":\"${env_name}\",\"\$patch\":\"delete\"}]}]}}}}" >/dev/null 2>&1; then
                log_info "${release_name}: removed retired ${env_name} from the pod template"
            else
                log_warn "${release_name}: could not remove retired ${env_name} from the pod template"
            fi
        done
    fi
}

# Run one release's helm upgrade, adopting pre-Helm objects if that is what
# blocked it, then retrying once.
#
# Output keeps streaming — an install waits minutes on cold pulls and a silent
# terminal reads as a hang — so helm's own exit code comes from PIPESTATUS.
_openbkn_audit_cleanup() {
    local dir="${_OPENBKN_AUDIT_PLAN_DIR:-}"
    [[ -n "${dir}" ]] || return 0
    # Clean only the private, owner-marked plan created by this run.
    case "${dir##*/}" in openbkn-audit.*) ;; *) return 1 ;; esac
    python3 "${SCRIPT_DIR}/scripts/lib/audit_helm_render.py" cleanup "${dir}" || return 1
    _OPENBKN_AUDIT_PLAN_DIR=""
    _OPENBKN_AUDIT_READY=false
}

_openbkn_audit_release_state() (
    local namespace="$1"
    set -o pipefail
    helm list --all -n "${namespace}" --filter '^agent-observability$' -o json |
        python3 "${SCRIPT_DIR}/scripts/lib/audit_consumer.py" release-state
)

_openbkn_audit_explicit_args() {
    # Remove only the first occurrence of each generated flag; an explicit
    # operator override later in the argument list remains authoritative.
    local -a generated=("${CORE_RELEASE_EXTRA_SETS[@]-}")
    local -a generated_strings=("${CORE_RELEASE_EXTRA_SET_STRINGS[@]-}")
    local -a input=("$@")
    local i j value drop
    _OPENBKN_AUDIT_EXPLICIT_ARGS=("${input[@]:0:4}")
    for ((i=4; i<${#input[@]}; i++)); do
        if [[ "${input[i]}" == --set || "${input[i]}" == --set-string ]]; then
            value="${input[i+1]}"; drop=false
            # These two fields are prerequisites for rendering enabled Audit.
            case "${value}" in core.store=*|core.mariadb.existingSecret=*) ;;
                *)
                    if [[ "${input[i]}" == --set ]]; then
                        for ((j=0; j<${#generated[@]}; j++)); do
                            if [[ "${value}" == "${generated[j]}" ]]; then generated[j]=""; drop=true; break; fi
                        done
                    else
                        for ((j=0; j<${#generated_strings[@]}; j++)); do
                            if [[ "${value}" == "${generated_strings[j]}" ]]; then generated_strings[j]=""; drop=true; break; fi
                        done
                    fi
                    ;;
            esac
            if [[ "${drop}" != true ]]; then _OPENBKN_AUDIT_EXPLICIT_ARGS+=("${input[i]}" "${value}"); fi
            i=$((i+1))
        else
            _OPENBKN_AUDIT_EXPLICIT_ARGS+=("${input[i]}")
        fi
    done
}

_openbkn_prepare_audit_upgrade() {
    local namespace="$1" target_chart="$2"
    shift 2
    local -a input=("$@") args explicit_args
    local dir state status installed_chart rendered_chart i
    _openbkn_audit_cleanup || return 1
    dir="$(mktemp -d "${TMPDIR:-/tmp}/openbkn-audit.XXXXXX")" || return 1
    _OPENBKN_AUDIT_PLAN_DIR="${dir}"
    : >"${dir}/.audit-owner"
    for i in defaults user current preserved non-audit render explicit; do
        : >"${dir}/${i}.json"
        chmod 600 "${dir}/${i}.json" || return 1
    done
    if ! state="$(_openbkn_audit_release_state "${namespace}")"; then
        log_error 'Cannot inspect Agent Observability release; no application release was upgraded.'
        return 1
    fi
    status="$(python3 -c 'import json,sys; print(json.load(sys.stdin).get("status", ""))' <<<"${state}")"
    installed_chart="$(python3 -c 'import json,sys; print(json.load(sys.stdin).get("chart", ""))' <<<"${state}")"
    case "${status}" in ''|deployed|failed) ;;
        *) log_error 'Agent Observability is pending or in an unsupported state; resolve it without automatic uninstall.'; return 1 ;;
    esac
    if [[ -n "${status}" ]]; then
        if ! helm get values agent-observability -n "${namespace}" -o json >"${dir}/user.json" ||
           ! helm get values agent-observability -n "${namespace}" --all -o json >"${dir}/current.json"; then
            log_error 'Cannot preserve Agent Observability values; stopping before application upgrades.'
            return 1
        fi
    else
        printf '{}\n' >"${dir}/user.json"
        printf '{}\n' >"${dir}/current.json"
    fi
    if ! python3 "${SCRIPT_DIR}/scripts/lib/audit_consumer.py" defaults \
            "$(_openbkn_trace_kafka_brokers)" "$(config_yaml_dep_field mq mechanism)" \
            "${OPENBKN_TRACE_KAFKA_SECRET}" >"${dir}/defaults.json" ||
       ! python3 "${SCRIPT_DIR}/scripts/lib/audit_consumer.py" preserve-system \
            <"${dir}/user.json" >"${dir}/preserved.json"; then
        return 1
    fi
    # Freeze only AO's config input; other releases keep their original inputs.
    if [[ -f "${CONFIG_YAML_PATH:-}" ]]; then
        cp "${CONFIG_YAML_PATH}" "${dir}/current.yaml" || return 1
        chmod 600 "${dir}/current.yaml" || return 1
        for ((i=4; i<${#input[@]}-1; i++)); do
            if [[ "${input[i]}" == -f && "${input[i+1]}" == "${CONFIG_YAML_PATH}" ]]; then
                input[i+1]="${dir}/current.yaml"
            fi
        done
    fi
    local staged_chart
    staged_chart="$(python3 "${SCRIPT_DIR}/scripts/lib/audit_helm_render.py" stage "${dir}" "${input[@]}")" || return 1
    input[3]="${staged_chart}"
    _openbkn_audit_explicit_args "${input[@]}"
    explicit_args=("${_OPENBKN_AUDIT_EXPLICIT_ARGS[@]:0:4}" -f "${dir}/defaults.json" -f "${dir}/preserved.json" "${_OPENBKN_AUDIT_EXPLICIT_ARGS[@]:4}")
    args=("${input[@]:0:4}")
    if [[ "${installed_chart}" == "${target_chart}" ]]; then
        python3 "${SCRIPT_DIR}/scripts/lib/audit_consumer.py" preserve-non-audit \
            <"${dir}/user.json" >"${dir}/non-audit.json" || return 1
        args+=(-f "${dir}/non-audit.json")
    fi
    args+=(-f "${dir}/defaults.json" -f "${dir}/preserved.json" "${input[@]:4}")
    if ! python3 "${SCRIPT_DIR}/scripts/lib/audit_helm_render.py" render "${dir}" actual "${args[@]}" >"${dir}/render.json" ||
       ! python3 "${SCRIPT_DIR}/scripts/lib/audit_consumer.py" validate-system "${namespace}" <"${dir}/render.json"; then
        log_error 'System Audit preflight failed; verify environment, existing Secrets, Kafka and Core MariaDB.'
        return 1
    fi
    rendered_chart="$(python3 -c 'import json,sys; x=json.load(sys.stdin)["chart"]["metadata"]; print(x["name"]+"-"+x["version"])' <"${dir}/render.json")" || return 1
    if [[ "${rendered_chart}" != "${target_chart}" ]]; then
        log_error 'Resolved AO Chart differs from the pinned installation target; refusing to upgrade.'
        return 1
    fi
    if [[ "${installed_chart}" == "${target_chart}" ]]; then
        if ! python3 "${SCRIPT_DIR}/scripts/lib/audit_helm_render.py" render "${dir}" explicit "${explicit_args[@]}" >"${dir}/explicit.json" ||
           ! python3 "${SCRIPT_DIR}/scripts/lib/audit_consumer.py" check-non-audit \
                "${dir}/current.json" "${dir}/explicit.json" <"${dir}/render.json"; then
            log_error 'Same-version Audit repair was blocked to protect non-Audit configuration.'
            return 1
        fi
    fi
    _openbkn_prepare_audit_topic "${namespace}" "${dir}/render.json" || return 1
    _OPENBKN_AUDIT_SKIP=false
    if [[ "${status}" == deployed && "${installed_chart}" == "${target_chart}" ]] &&
       python3 "${SCRIPT_DIR}/scripts/lib/audit_consumer.py" same-system "${dir}/current.json" <"${dir}/render.json" &&
       python3 "${SCRIPT_DIR}/scripts/lib/audit_consumer.py" same-non-audit "${dir}/current.json" <"${dir}/render.json" &&
       _openbkn_should_skip_upgrade agent-observability "${namespace}" agent-observability "${target_chart#agent-observability-}"; then
        _OPENBKN_AUDIT_SKIP=true
    fi
    _OPENBKN_AUDIT_ARGS=("${args[@]}")
    _OPENBKN_AUDIT_STATE="${state}"
    _OPENBKN_AUDIT_NAMESPACE="${namespace}"
    _OPENBKN_AUDIT_READY=true
}

_openbkn_helm_upgrade_release() {
    local release_name="$1" namespace="$2"
    shift 2
    if [[ "${1:-}" == --prepare-only ]]; then
        [[ "${release_name}" == agent-observability ]] || return 1
        shift
        local target_chart="$1"
        shift
        _openbkn_prepare_audit_upgrade "${namespace}" "${target_chart}" "$@"
        return $?
    fi
    local -a helm_args=("$@")

    local gateway_dir=""
    if [[ "${release_name}" == "sandbox" ]]; then
        gateway_dir="$(mktemp -d)"
        local gateway_helper="${SCRIPT_DIR}/scripts/lib/sandbox_gateway.py" gateway_installed
        if ! gateway_installed="$(helm list --all -q -n "${namespace}" --filter '^sandbox$')"; then
            rm -rf "${gateway_dir}"
            log_error "Cannot inspect installed Sandbox gateway configuration"
            return 1
        fi
        printf '{}\n' >"${gateway_dir}/preserved.json"
        if [[ -n "${gateway_installed}" ]]; then
            if ! (set -o pipefail; helm get values sandbox -n "${namespace}" -o json |
                python3 "${gateway_helper}" preserve >"${gateway_dir}/preserved.json"); then
                rm -rf "${gateway_dir}"
                log_error "Cannot preserve explicit Sandbox gateway configuration"
                return 1
            fi
        fi
        # Preserved operator choices precede current -f/--set arguments.
        helm_args=("${helm_args[@]:0:4}" -f "${gateway_dir}/preserved.json" "${helm_args[@]:4}")
        if ! helm install "${helm_args[@]:2}" --dry-run=client --hide-secret -o json >"${gateway_dir}/render.json" ||
            ! python3 "${gateway_helper}" base-url <"${gateway_dir}/render.json" >"${gateway_dir}/base-url"; then
            rm -rf "${gateway_dir}"
            log_error "Cannot render Sandbox gateway configuration"
            return 1
        fi
        if [[ ! -s "${gateway_dir}/base-url" ]] || [[ -z "$(cat "${gateway_dir}/base-url")" ]]; then
            # Discovery runs at installation time, never inside an executor Pod.
            # Controller Pods show whether it uses hostNetwork; then the egress
            # rule needs node addresses, because Pod selectors never match it.
            # Both reads are optional: the helper reports what it could not read
            # and fails only when a hostNetwork controller needs node addresses.
            local gateway_labels=app.kubernetes.io/name=ingress-nginx,app.kubernetes.io/component=controller
            kubectl get nodes -o json >"${gateway_dir}/nodes.json" 2>/dev/null ||
                printf '{}\n' >"${gateway_dir}/nodes.json"
            kubectl get pods --all-namespaces -l "${gateway_labels}" -o json >"${gateway_dir}/pods.json" 2>/dev/null ||
                printf '{}\n' >"${gateway_dir}/pods.json"
            if ! kubectl get services --all-namespaces -l "${gateway_labels}" \
                -o json >"${gateway_dir}/services.json" ||
                ! python3 "${gateway_helper}" discover "${gateway_dir}/nodes.json" "${gateway_dir}/pods.json" \
                    <"${gateway_dir}/services.json" >"${gateway_dir}/defaults.json"; then
                rm -rf "${gateway_dir}"
                log_error "Cannot discover Sandbox REST gateway; set controlPlane.env.BKN_BASE_URL and configure networkPolicy.gateway explicitly"
                return 1
            fi
            # Discovery is only a default; both preserved and current operator values win.
            helm_args=("${helm_args[@]:0:4}" -f "${gateway_dir}/defaults.json" "${helm_args[@]:4}")
        fi
        if ! helm install "${helm_args[@]:2}" --dry-run=client --hide-secret -o json >"${gateway_dir}/render.json" ||
            ! python3 "${gateway_helper}" validate <"${gateway_dir}/render.json"; then
            rm -rf "${gateway_dir}"
            log_error "Sandbox REST gateway preflight failed"
            return 1
        fi
    fi

    # onboard.sh records the default small model in the live ConfigMap; carry it
    # into this upgrade instead of rendering the Chart default back. As the
    # first --set it beats every values file (the commercial runtime values hold
    # the previous release's value), while an operator's own --set still wins.
    if [[ "${release_name}" == bkn-backend || "${release_name}" == ontology-query ]]; then
        local small_model
        small_model="$(kubectl get configmap "${release_name}-cm" -n "${namespace}" -o json 2>/dev/null |
            python3 "${SCRIPT_DIR}/scripts/lib/model_defaults.py" --name 2>/dev/null || true)"
        if [[ -n "${small_model}" ]]; then
            log_info "Keeping the default small model chosen by onboard for ${release_name}: ${small_model}"
            small_model="${small_model//\\/\\\\}"
            small_model="${small_model//,/\\,}"
            helm_args=("${helm_args[@]:0:4}" --set-string "config.server.defaultSmallModelName=${small_model}"
                --set config.server.defaultSmallModelEnabled=true "${helm_args[@]:4}")
        fi
    fi

    if [[ "${release_name}" == agent-observability ]]; then
        local current_state
        if [[ "${_OPENBKN_AUDIT_READY:-false}" != true || "${_OPENBKN_AUDIT_NAMESPACE:-}" != "${namespace}" ]]; then
            log_error 'AO requires a successful Audit preparation before upgrade.'
            return 1
        fi
        if ! current_state="$(_openbkn_audit_release_state "${namespace}")" || [[ "${current_state}" != "${_OPENBKN_AUDIT_STATE}" ]]; then
            log_error 'AO release changed after preflight; rerun installation without overwriting concurrent changes.'
            return 1
        fi
        [[ "${_OPENBKN_AUDIT_SKIP:-false}" != true ]] || return 0
        helm_args=("${_OPENBKN_AUDIT_ARGS[@]}")
    fi

    if _openbkn_has_runtime_values "${release_name}"; then
        python3 "${SCRIPT_DIR}/scripts/lib/runtime_profile.py" patch-env --state "${_OPENBKN_RUNTIME_DIR}" --namespace "${namespace}" --release "${release_name}" || return 1
    fi

    # Here rather than at either call site: both the repository and the local
    # --charts-dir paths reach helm through this function, and a cleanup wired
    # to only one of them leaves the other stuck on exactly the error it exists
    # to remove.
    _openbkn_drop_literal_env_now_from_secret "${release_name}" "${namespace}"

    local bkn_project_accounts=false
    if [[ "${release_name}" == bkn-project ]] && _openbkn_bkn_project_accounts_managed; then
        _openbkn_prepare_bkn_project_accounts "${namespace}" || return 1
        bkn_project_accounts=true
    fi

    local helm_log
    helm_log="$(mktemp)"
    helm "${helm_args[@]}" 2>&1 | tee "${helm_log}"
    local helm_status=${PIPESTATUS[0]}

    if [[ ${helm_status} -ne 0 ]] && _openbkn_adopt_unowned_resources "${helm_log}" "${release_name}" "${namespace}"; then
        log_info "Retrying ${release_name} now that its pre-Helm objects are adopted..."
        helm "${helm_args[@]}" 2>&1 | tee "${helm_log}"
        helm_status=${PIPESTATUS[0]}
    fi
    rm -f "${helm_log}"
    [[ -z "${gateway_dir}" ]] || rm -rf "${gateway_dir}"
    if [[ "${bkn_project_accounts}" == true ]] && ! _openbkn_narrow_bkn_project_service_account; then
        helm_status=1
    fi

    if [[ ${helm_status} -eq 0 ]]; then
        log_info "✓ ${release_name} installed successfully"
        return 0
    fi
    log_error "✗ Failed to install ${release_name}"
    return 1
}

# Helm 3 refuses to take over an object it did not create:
#
#   Service "agent-observability-internal" in namespace "openbkn" exists and
#   cannot be imported into the current release: invalid ownership metadata
#
# Installations old enough to predate an object moving into a chart hit this,
# and the upgrade stops on an error that names no remedy. Stamping the three
# fields Helm looks for is the documented way to hand an existing object over.
#
# Cluster-scoped objects (ClusterRole, ClusterRoleBinding, …) appear in the same
# error with an EMPTY namespace — helm still says `in namespace ""`. They are
# adopted the same way, addressed without -n; the release-namespace annotation
# still names the release's namespace, which is what helm compares against.
# Dropping them for want of a namespace would leave the upgrade stuck on exactly
# the error this function exists to clear, and silently.
#
# Only objects that NO release claims are adopted. One already annotated for a
# different release is a real collision — two charts believing they own the same
# object — and silently reassigning it would let the rightful owner's next
# upgrade delete something this release depends on. That case is reported and
# left alone.
#
# Succeeds only when something was adopted, i.e. when a retry is worth doing.
_openbkn_adopt_unowned_resources() {
    local helm_log="$1" release_name="$2" namespace="$3"
    local adopted=1 kind name res_ns owner scope
    local -a ns_args

    while IFS=$'\t' read -r kind name res_ns; do
        [[ -n "${kind}" && -n "${name}" ]] || continue

        if [[ -n "${res_ns}" ]]; then
            ns_args=(-n "${res_ns}")
            scope="in ${res_ns}"
        else
            ns_args=()
            scope="(cluster-scoped)"
        fi

        owner="$(kubectl "${ns_args[@]}" get "${kind}" "${name}" \
            -o 'jsonpath={.metadata.annotations.meta\.helm\.sh/release-name}' 2>/dev/null)"
        if [[ -n "${owner}" ]]; then
            log_error "${kind}/${name} ${scope} is already owned by release ${owner}; not reassigning it to ${release_name}"
            continue
        fi

        if kubectl "${ns_args[@]}" label "${kind}" "${name}" \
                "app.kubernetes.io/managed-by=Helm" --overwrite >/dev/null 2>&1 &&
           kubectl "${ns_args[@]}" annotate "${kind}" "${name}" \
                "meta.helm.sh/release-name=${release_name}" \
                "meta.helm.sh/release-namespace=${namespace}" --overwrite >/dev/null 2>&1; then
            log_info "Adopted pre-Helm ${kind}/${name} ${scope} into release ${release_name}"
            adopted=0
        else
            log_warn "Could not adopt ${kind}/${name} ${scope}; ${release_name} will keep failing on ownership"
        fi
    done < <(sed -nE 's/.*[[:space:]]([A-Za-z]+) "([^"]+)" in namespace "([^"]*)" exists and cannot be imported.*/\1\t\2\t\3/p' "${helm_log}")

    return ${adopted}
}

_openbkn_warn_unwired_evidence_producers() {
    local -a unwired_evidence=() unwired_audit=()
    local release_name set_value
    local has_ingest_url has_ingest_secret has_kafka_publisher has_kafka_secret has_artifact_url has_artifact_secret
    local has_audit_kafka_publisher has_audit_kafka_secret
    for release_name in "$@"; do
        _openbkn_release_list_contains "${release_name}" "${_OPENBKN_TRACE_EVIDENCE_PRODUCERS[@]}" || continue
        _openbkn_release_extra_sets "${release_name}"
        has_ingest_url=false
        has_ingest_secret=false
        has_kafka_publisher=false
        has_kafka_secret=false
        has_artifact_url=false
        has_artifact_secret=false
        has_audit_kafka_publisher=false
        has_audit_kafka_secret=false
        for set_value in "${CORE_RELEASE_EXTRA_SETS[@]:-}"; do
            [[ "${set_value}" == *"=${OPENBKN_TRACE_EVIDENCE_INGEST_URL}" ]] && has_ingest_url=true
            case "${set_value}" in
                *"ingestTokenSecretName=${OPENBKN_TRACE_INGEST_SECRET}"|\
                *"ingest_token_secret_name=${OPENBKN_TRACE_INGEST_SECRET}"|\
                *"EvidenceIngestTokenSecretName=${OPENBKN_TRACE_INGEST_SECRET}")
                    has_ingest_secret=true
                    ;;
            esac
            [[ "${set_value}" == "bknTrace.evidencePublisher.enabled=true" || "${set_value}" == "observability.evidencePublisher.enabled=true" ]] && has_kafka_publisher=true
            [[ "${set_value}" == "bknTrace.evidencePublisher.passwordSecretName=${OPENBKN_TRACE_KAFKA_SECRET}" || "${set_value}" == "observability.evidencePublisher.passwordSecretName=${OPENBKN_TRACE_KAFKA_SECRET}" ]] && has_kafka_secret=true
            [[ "${set_value}" == "observability.evidence.artifact_endpoint=${OPENBKN_TRACE_ARTIFACT_INGEST_URL}" || "${set_value}" == "observability.bknTraceArtifactIngestUrl=${OPENBKN_TRACE_ARTIFACT_INGEST_URL}" ]] && has_artifact_url=true
            [[ "${set_value}" == "observability.evidence.artifact_secret_name=${OPENBKN_TRACE_INGEST_SECRET}" || "${set_value}" == "observability.bknTraceArtifactIngestTokenSecretName=${OPENBKN_TRACE_INGEST_SECRET}" ]] && has_artifact_secret=true
            [[ "${set_value}" == "observability.evidencePublisher.credentialsSecretName=${OPENBKN_TRACE_KAFKA_SECRET}" ]] && has_kafka_secret=true
            [[ "${set_value}" == "observability.evidencePublisher.brokers=$(_openbkn_trace_kafka_brokers)" ]] && has_kafka_publisher=true
            [[ "${set_value}" == "observability.evidence.publisher.credentials_secret_name=${OPENBKN_TRACE_KAFKA_SECRET}" ]] && has_kafka_secret=true
            [[ "${set_value}" == "observability.evidence.publisher.brokers=$(_openbkn_trace_kafka_brokers)" ]] && has_kafka_publisher=true
            [[ "${set_value}" == "observability.audit.publisher.brokers=$(_openbkn_trace_kafka_brokers)" ]] && has_audit_kafka_publisher=true
            [[ "${set_value}" == "observability.audit.publisher.credentials_secret_name=${OPENBKN_TRACE_KAFKA_SECRET}" ]] && has_audit_kafka_secret=true
        done
        if [[ "${release_name}" == "agent-retrieval" || "${release_name}" == "bkn-agent" ]]; then
            [[ "${has_kafka_publisher}" == true && "${has_kafka_secret}" == true && "${has_artifact_url}" == true && "${has_artifact_secret}" == true ]] || unwired_evidence+=("${release_name}")
        elif [[ "${release_name}" == "bkn-backend" || "${release_name}" == "ontology-query" || "${release_name}" == "agent-operator-integration" ]]; then
            [[ "${has_kafka_publisher}" == true && "${has_kafka_secret}" == true ]] || unwired_evidence+=("${release_name}")
        else
            [[ "${has_ingest_url}" == true && "${has_ingest_secret}" == true ]] || unwired_evidence+=("${release_name}")
        fi
        if [[ "${release_name}" == "agent-operator-integration" ]]; then
            [[ "${has_audit_kafka_publisher}" == true && "${has_audit_kafka_secret}" == true ]] || unwired_audit+=("${release_name}")
        fi
    done
    if [[ ${#unwired_evidence[@]} -gt 0 ]]; then
        log_warn "BKN Trace: Evidence producer configuration is not wired for ${unwired_evidence[*]}"
    fi
    if [[ ${#unwired_audit[@]} -gt 0 ]]; then
        log_warn "BKN Audit: Kafka publisher configuration is not wired for ${unwired_audit[*]}"
    fi
}

_openbkn_release_list_contains() {
    local expected="$1"
    shift
    local release_name
    for release_name in "$@"; do
        [[ "${release_name}" == "${expected}" ]] && return 0
    done
    return 1
}

# The key this Secret is read under is "token". Deployments that predate that
# name hold the same value under "ingest-token" — still the default of every
# producer chart's ingestTokenSecretKey — so an upgrade finds a Secret that
# exists but looks empty.
#
# Such an installation must upgrade, not stop: an existing community deployment
# being able to move to the enterprise images is the whole upgrade path, and it
# cannot depend on an operator knowing to rename a Secret key by hand.
#
# The legacy value is carried across rather than replaced with a fresh one.
# Producers already hold the old token; minting a new one would silently break
# every evidence write that works today — the failure would show up as missing
# evidence long after the upgrade, with nothing pointing back to it.
#
# The old key is left in place. Rolling back to the previous chart must keep
# working, and an unused key costs nothing.
_openbkn_prepare_trace_ingest_secret() {
    local namespace="$1"
    if kubectl get secret "${OPENBKN_TRACE_INGEST_SECRET}" -n "${namespace}" >/dev/null 2>&1; then
        local encoded_token
        encoded_token="$(kubectl get secret "${OPENBKN_TRACE_INGEST_SECRET}" -n "${namespace}" -o jsonpath='{.data.token}' 2>/dev/null)"
        if [[ -n "${encoded_token}" ]]; then
            return 0
        fi

        local legacy_token
        legacy_token="$(kubectl get secret "${OPENBKN_TRACE_INGEST_SECRET}" -n "${namespace}" -o jsonpath='{.data.ingest-token}' 2>/dev/null)"
        if [[ -n "${legacy_token}" ]]; then
            if ! kubectl patch secret "${OPENBKN_TRACE_INGEST_SECRET}" -n "${namespace}" --type=json \
                -p "[{\"op\":\"add\",\"path\":\"/data/token\",\"value\":\"${legacy_token}\"}]" >/dev/null; then
                log_error "BKN Trace cannot migrate Evidence ingest Secret ${OPENBKN_TRACE_INGEST_SECRET} from key ingest-token to token"
                return 1
            fi
            log_info "BKN Trace Evidence ingest Secret ${OPENBKN_TRACE_INGEST_SECRET}: copied legacy key ingest-token to token (same value; old key kept)"
            return 0
        fi

        log_error "BKN Trace Evidence ingest Secret ${OPENBKN_TRACE_INGEST_SECRET} must contain key token, and has no legacy ingest-token to migrate from"
        return 1
    fi

    if ! generate_random_password 48 | kubectl create secret generic "${OPENBKN_TRACE_INGEST_SECRET}" -n "${namespace}" \
        --from-file=token=/dev/stdin --dry-run=client -o yaml | kubectl apply -f - >/dev/null; then
        log_error "BKN Trace cannot create Evidence ingest Secret ${OPENBKN_TRACE_INGEST_SECRET}"
        return 1
    fi
}

_openbkn_prepare_trace_kafka_secret() {
    local namespace="$1"
    local username_data password_data
    if kubectl get secret "${OPENBKN_TRACE_KAFKA_SECRET}" -n "${namespace}" >/dev/null 2>&1; then
        username_data="$(kubectl get secret "${OPENBKN_TRACE_KAFKA_SECRET}" -n "${namespace}" -o jsonpath='{.data.username}' 2>/dev/null)"
        password_data="$(kubectl get secret "${OPENBKN_TRACE_KAFKA_SECRET}" -n "${namespace}" -o jsonpath='{.data.password}' 2>/dev/null)"
        if [[ -n "${username_data}" && -n "${password_data}" ]]; then
            return 0
        fi
        log_error "BKN Trace Kafka Secret ${OPENBKN_TRACE_KAFKA_SECRET} must contain username and password"
        return 1
    fi
    password_data="$(kubectl get secret "${OPENBKN_TRACE_KAFKA_SOURCE_SECRET}" -n "${KAFKA_NAMESPACE}" -o jsonpath='{.data.client-passwords}' 2>/dev/null)"
    if [[ -z "${password_data}" ]]; then
        log_error "BKN Trace requires Kafka Secret ${OPENBKN_TRACE_KAFKA_SOURCE_SECRET} in namespace ${KAFKA_NAMESPACE} with key client-passwords"
        return 1
    fi
    # Bitnami stores a base64-encoded comma-separated password list. Split
    # after decoding; commas cannot appear in the base64 text itself.
    password_data="$(printf '%s' "${password_data}" | python3 -c '
import base64, binascii, sys
try:
    password = base64.b64decode(sys.stdin.read().strip(), validate=True).split(b",", 1)[0]
    if not password:
        sys.exit(1)
    sys.stdout.write(base64.b64encode(password).decode("ascii"))
except (ValueError, binascii.Error):
    sys.exit(1)
')" || {
        log_error "BKN Trace Kafka source Secret has invalid or empty client-passwords"
        return 1
    }
    username_data="$(printf '%s' "${KAFKA_CLIENT_USER:-kafkauser}" | base64 | tr -d '\n')"
    if ! kubectl create secret generic "${OPENBKN_TRACE_KAFKA_SECRET}" -n "${namespace}" \
        --from-file=username=<(printf '%s' "${username_data}" | base64 --decode) \
        --from-file=password=<(printf '%s' "${password_data}" | base64 --decode) \
        --dry-run=client -o yaml | kubectl apply -f - >/dev/null; then
        log_error "BKN Trace cannot create Kafka client Secret ${OPENBKN_TRACE_KAFKA_SECRET}"
        return 1
    fi
}

_openbkn_prepare_trace_evidence_topic() (
    local namespace="$1" image job_name="" manifest consumer_enabled brokers secret mechanism override
    local username_key=username password_key=password
    # Explicit operator overrides remain authoritative.
    consumer_enabled="$(_openbkn_last_set_value kafkaConsumers.evidence.enabled "${CORE_SET_VALUES[@]-}")" || consumer_enabled=true
    [[ "${consumer_enabled}" == false ]] && return 0
    brokers="$(_openbkn_trace_kafka_brokers)"
    secret="${OPENBKN_TRACE_KAFKA_SECRET}"
    mechanism="${OPENBKN_TRACE_KAFKA_SASL_MECHANISM:-PLAIN}"
    if override="$(_openbkn_last_set_value 'kafkaConsumers.evidence.brokers[0]' "${CORE_SET_VALUES[@]-}")"; then brokers="${override}"; fi
    if override="$(_openbkn_last_set_value kafkaConsumers.evidence.existingSecret.name "${CORE_SET_VALUES[@]-}")"; then secret="${override}"; fi
    if override="$(_openbkn_last_set_value kafkaConsumers.evidence.saslMechanism "${CORE_SET_VALUES[@]-}")"; then mechanism="${override}"; fi
    if override="$(_openbkn_last_set_value kafkaConsumers.evidence.existingSecret.usernameKey "${CORE_SET_VALUES[@]-}")"; then username_key="${override}"; fi
    if override="$(_openbkn_last_set_value kafkaConsumers.evidence.existingSecret.passwordKey "${CORE_SET_VALUES[@]-}")"; then password_key="${override}"; fi
    image="${OPENBKN_TRACE_KAFKA_ADMIN_IMAGE:-${KAFKA_IMAGE:-}}"
    if [[ -z "${image}" ]] && declare -F _kafka_resolve_image_defaults >/dev/null; then
        _kafka_resolve_image_defaults
        image="${KAFKA_IMAGE:-}"
    fi
    if [[ -z "${image}" ]]; then
        log_error "BKN Trace requires a Kafka Admin image (OPENBKN_TRACE_KAFKA_ADMIN_IMAGE)"
        return 1
    fi
    manifest="$(mktemp)" || return 1
    trap 'rm -f "${manifest}"; if [[ -n "${job_name}" ]]; then kubectl delete job "${job_name}" -n "${namespace}" --ignore-not-found >/dev/null 2>&1 || true; fi' EXIT
    if ! python3 "${SCRIPT_DIR}/scripts/lib/trace_kafka_topic_job.py" \
        "${namespace}" "${image}" "${brokers}" \
        "${secret}" "${mechanism}" \
        "${OPENBKN_TRACE_TOPIC_PARTITIONS:-1}" "${OPENBKN_TRACE_TOPIC_REPLICATION_FACTOR:-1}" \
        "${username_key}" "${password_key}" >"${manifest}"; then
        log_error "Cannot render the BKN Trace Evidence topic prerequisite Job"
        return 1
    fi
    job_name="$(kubectl create -f "${manifest}" -o jsonpath='{.metadata.name}')" || return 1
    if [[ -z "${job_name}" ]] || ! kubectl wait -n "${namespace}" --for=condition=complete "job/${job_name}" --timeout=120s >/dev/null 2>&1; then
        log_error "BKN Trace Evidence topic prerequisite failed: verify Kafka access and message.timestamp.type=LogAppendTime. Existing CreateTime topics require an operator-reviewed migration; old records are not rewritten."
        return 1
    fi
)

# Audit is isolated from the existing Evidence helper and uses the effective
# rendered consumer configuration (including custom Secret key names).
_openbkn_prepare_audit_topic() (
    local namespace="$1" rendered="$2" image job_name="" manifest
    image="${OPENBKN_TRACE_KAFKA_ADMIN_IMAGE:-${KAFKA_IMAGE:-}}"
    if [[ -z "${image}" ]] && declare -F _kafka_resolve_image_defaults >/dev/null; then
        _kafka_resolve_image_defaults
        image="${KAFKA_IMAGE:-}"
    fi
    if [[ -z "${image}" ]]; then
        log_error 'Audit topic prerequisite requires a Kafka Admin image (OPENBKN_TRACE_KAFKA_ADMIN_IMAGE).'
        return 1
    fi
    manifest="$(mktemp)" || return 1
    trap 'rm -f "${manifest}"; if [[ -n "${job_name}" ]]; then kubectl delete job "${job_name}" -n "${namespace}" --ignore-not-found >/dev/null 2>&1 || true; fi' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    if ! python3 "${SCRIPT_DIR}/scripts/lib/audit_consumer.py" render-topic-job "${namespace}" "${image}" \
            "${OPENBKN_TRACE_TOPIC_PARTITIONS:-1}" "${OPENBKN_TRACE_TOPIC_REPLICATION_FACTOR:-1}" \
            <"${rendered}" >"${manifest}"; then
        return 1
    fi
    job_name="$(kubectl create -f "${manifest}" -o jsonpath='{.metadata.name}')" || return 1
    if [[ -z "${job_name}" ]] || ! kubectl wait -n "${namespace}" --for=condition=complete "job/${job_name}" --timeout=120s >/dev/null 2>&1; then
        log_error 'Audit topic prerequisite failed: verify authentication/topic permissions and LogAppendTime. Existing CreateTime topics and records were not modified; operator-reviewed migration is required.'
        return 1
    fi
)

_openbkn_prepare_trace_opensearch_secret() {
    local namespace="$1"
    local protocol host user password username_data password_data
    protocol="$(_openbkn_trace_opensearch_protocol)"
    if [[ "${protocol}" == "http" ]]; then
        return 0
    fi
    if [[ "${protocol}" != "https" ]]; then
        log_error "BKN Trace depServices.opensearch.protocol must be http or https; got ${protocol}"
        return 1
    fi

    host="$(config_yaml_dep_field opensearch host)"
    if [[ -z "${host}" ]]; then
        log_error "BKN Trace secure OpenSearch requires depServices.opensearch.host"
        return 1
    fi

    if kubectl get secret "${OPENBKN_TRACE_OPENSEARCH_SECRET}" -n "${namespace}" >/dev/null 2>&1; then
        username_data="$(kubectl get secret "${OPENBKN_TRACE_OPENSEARCH_SECRET}" -n "${namespace}" -o jsonpath='{.data.username}' 2>/dev/null)"
        password_data="$(kubectl get secret "${OPENBKN_TRACE_OPENSEARCH_SECRET}" -n "${namespace}" -o jsonpath='{.data.password}' 2>/dev/null)"
        if [[ -z "${username_data}" || -z "${password_data}" ]]; then
            log_error "BKN Trace OpenSearch Secret ${OPENBKN_TRACE_OPENSEARCH_SECRET} must contain username and password"
            return 1
        fi
        return 0
    fi

    user="$(config_yaml_dep_field opensearch user)"
    password="$(config_yaml_dep_field opensearch password)"
    if [[ -z "${user}" || -z "${password}" ]]; then
        log_error "BKN Trace secure OpenSearch requires depServices.opensearch user and password, or an existing Secret ${OPENBKN_TRACE_OPENSEARCH_SECRET}"
        return 1
    fi
    if ! kubectl create secret generic "${OPENBKN_TRACE_OPENSEARCH_SECRET}" -n "${namespace}" \
        --from-file=username=<(printf '%s' "${user}") \
        --from-file=password=<(printf '%s' "${password}") \
        --dry-run=client -o yaml | kubectl apply -f - >/dev/null; then
        log_error "BKN Trace cannot create OpenSearch Secret ${OPENBKN_TRACE_OPENSEARCH_SECRET}"
        return 1
    fi
}

# A standard OpenBKN install owns the Trace database but never writes its DSN
# to a values file. External MariaDB remains operator-owned and must provide
# the Secret explicitly before the release is installed.
_openbkn_prepare_trace_profile() {
    local namespace="$1"
    local source_type
    source_type="$(config_yaml_dep_field rds source_type)"
    if [[ -z "${source_type}" ]]; then
        log_error "BKN Trace requires depServices.rds.source_type in ${CONFIG_YAML_PATH}; set it to internal or external"
        return 1
    fi
    if [[ "${source_type}" == "external" ]]; then
        if ! kubectl get secret "${OPENBKN_TRACE_CORE_SECRET}" -n "${namespace}" >/dev/null 2>&1; then
            log_error "BKN Trace requires Secret ${OPENBKN_TRACE_CORE_SECRET} with key dsn when depServices.rds.source_type is external"
            return 1
        fi
        local encoded_dsn external_dsn database_segment
        encoded_dsn="$(kubectl get secret "${OPENBKN_TRACE_CORE_SECRET}" -n "${namespace}" -o jsonpath='{.data.dsn}' 2>/dev/null)"
        if [[ -z "${encoded_dsn}" ]]; then
            log_error "BKN Trace Core Secret ${OPENBKN_TRACE_CORE_SECRET} must contain key dsn"
            return 1
        fi
        external_dsn="$(printf '%s' "${encoded_dsn}" | base64 --decode 2>/dev/null)" || {
            log_error "BKN Trace Core Secret ${OPENBKN_TRACE_CORE_SECRET} contains an invalid base64 dsn"
            return 1
        }
        database_segment="${external_dsn##*/}"
        database_segment="${database_segment%%\?*}"
        if [[ "${database_segment}" != "${OPENBKN_TRACE_DATABASE}" ]]; then
            log_error "External BKN Trace DSN must target the fixed ${OPENBKN_TRACE_DATABASE} database; create that database before installation and update Secret ${OPENBKN_TRACE_CORE_SECRET}"
            return 1
        fi
    elif [[ "${source_type}" == "internal" ]]; then
        local host port user password dsn
        host="$(config_yaml_dep_field rds host)"
        port="$(config_yaml_dep_field rds port)"
        user="$(config_yaml_dep_field rds user)"
        password="$(config_yaml_dep_field rds password)"
        port="${port:-3306}"
        if [[ -z "${host}" || -z "${user}" || -z "${password}" ]]; then
            log_error "BKN Trace cannot create its Core DSN: depServices.rds host, user and password are required"
            return 1
        fi
        if [[ "${user}" == *":"* ]]; then
            log_error "BKN Trace cannot create its Core DSN: internal RDS user must not contain ':'"
            return 1
        fi
        dsn="${user}:${password}@tcp(${host}:${port})/${OPENBKN_TRACE_DATABASE}?charset=utf8mb4&parseTime=true&loc=UTC"
        if ! printf '%s' "${dsn}" | kubectl create secret generic "${OPENBKN_TRACE_CORE_SECRET}" -n "${namespace}" \
            --from-file=dsn=/dev/stdin --dry-run=client -o yaml | kubectl apply -f - >/dev/null; then
            log_error "BKN Trace cannot update Core DSN Secret ${OPENBKN_TRACE_CORE_SECRET}"
            return 1
        fi
    else
        log_error "BKN Trace depServices.rds.source_type must be internal or external; got ${source_type}"
        return 1
    fi

    if ! _openbkn_prepare_trace_ingest_secret "${namespace}"; then
        return 1
    fi
    if ! _openbkn_prepare_trace_kafka_secret "${namespace}"; then
        return 1
    fi
    if ! _openbkn_prepare_trace_evidence_topic "${namespace}"; then
        return 1
    fi
    _openbkn_prepare_trace_opensearch_secret "${namespace}"
}

# ── bkn-project database accounts ──────────────────────────────────────────
# bkn-project ships with two accounts in mind (openbkn-ee bkn-project README,
# "数据库迁移"): a migration account for its init container and a service account
# limited to SELECT/INSERT/UPDATE/DELETE on its own t_bkn_project_* tables. Every
# chart gets config.yaml's platform account, which would otherwise override the
# chart default, so on the installer's own MariaDB both accounts are created here
# and handed to the chart through Secrets the installer owns (not the chart's
# bkn-project-db, which Helm deletes once existingSecret is set).
#
# MariaDB grants per table only on existing tables, and the tables appear while
# the pod's init container migrates, right before the service starts. So the
# service account holds database-wide SELECT/INSERT/UPDATE/DELETE only while its
# release is installed; afterwards it is narrowed to the bkn-project tables.
OPENBKN_BKN_PROJECT_DB="openbkn"
OPENBKN_BKN_PROJECT_SERVICE_SECRET="bkn-project-db-service"
OPENBKN_BKN_PROJECT_SERVICE_USER="bkn_project"
OPENBKN_BKN_PROJECT_MIGRATION_SECRET="bkn-project-db-migration"
OPENBKN_BKN_PROJECT_MIGRATION_USER="bkn_project_migrate"
# Agent rows the migrations update (README: UPDATE on these four only).
OPENBKN_BKN_PROJECT_AGENT_TABLES="t_agent t_agent_prompt t_agent_prompt_version t_agent_version"

# True when the installer provisions bkn-project's accounts: its MariaDB is the
# installer's, and the operator chose neither account Secret nor a database user.
_openbkn_bkn_project_accounts_managed() {
    is_rds_internal || return 1
    local set_value
    for set_value in "${CORE_SET_VALUES[@]-}"; do
        case "${set_value}" in
            depServices.rds.existingSecret=*|migration.existingSecret=*|depServices.rds.user=*) return 1 ;;
        esac
    done
    local values="${_OPENBKN_RUNTIME_DIR:-}/bkn-project.values.json"
    [[ -f "${values}" ]] || return 0
    python3 - "${values}" "${OPENBKN_BKN_PROJECT_SERVICE_SECRET}" "${OPENBKN_BKN_PROJECT_MIGRATION_SECRET}" <<'PY'
import json, sys
values = json.load(open(sys.argv[1]))
chosen = [((values.get("depServices") or {}).get("rds") or {}).get("existingSecret"),
          (values.get("migration") or {}).get("existingSecret")]
sys.exit(1 if any(name and name not in sys.argv[2:] for name in chosen) else 0)
PY
}

# Run SQL from stdin as MariaDB root inside the MariaDB pod; the root password
# never leaves the pod. Extra args go to the mariadb client.
_openbkn_mariadb_root_sql() {
    local ns="${MARIADB_NAMESPACE:-resource}" pod
    pod="$(kubectl -n "${ns}" get pods -l app=mariadb --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)"
    [[ -n "${pod}" ]] || { log_error "MariaDB pod not found in ${ns}"; return 1; }
    kubectl -n "${ns}" exec -i "${pod}" -- sh -c 'MYSQL_PWD="${MARIADB_ROOT_PASSWORD}" exec mariadb -uroot "$@"' sh "$@"
}

# Prints the password kept in Secret <name>, creating it for <user> with a new
# random password when absent. The value travels by stdin/env only.
_openbkn_bkn_project_account_secret() {
    local ns="$1" name="$2" user="$3" encoded password
    encoded="$(kubectl get secret "${name}" -n "${ns}" -o jsonpath='{.data.password}' 2>/dev/null || true)"
    if [[ -n "${encoded}" ]]; then
        printf '%s' "${encoded}" | python3 -c 'import base64,sys; sys.stdout.write(base64.b64decode(sys.stdin.read()).decode())'
        return
    fi
    password="$(generate_random_password 24)"
    [[ -n "${password}" ]] || { log_error "Cannot generate a password for ${user}"; return 1; }
    if ! SECRET_NAME="${name}" SECRET_NS="${ns}" SECRET_USER="${user}" SECRET_PASSWORD="${password}" python3 -c '
import json, os
print(json.dumps({"apiVersion": "v1", "kind": "Secret", "type": "Opaque",
    "metadata": {"name": os.environ["SECRET_NAME"], "namespace": os.environ["SECRET_NS"],
                 "labels": {"app.kubernetes.io/managed-by": "openbkn-installer", "app.kubernetes.io/part-of": "bkn-project"}},
    "stringData": {"user": os.environ["SECRET_USER"], "password": os.environ["SECRET_PASSWORD"]}}))' |
        kubectl create -f - >/dev/null; then
        log_error "Cannot create Secret ${name} in ${ns}"
        return 1
    fi
    printf '%s' "${password}"
}

_openbkn_sql_quote() {
    local value="${1//\\/\\\\}"
    printf "'%s'" "${value//\'/\'\'}"
}

# Before the bkn-project release: both accounts, their Secrets, the migration
# grants, and the install-window grant for the service account.
_openbkn_prepare_bkn_project_accounts() {
    local ns="$1" db="${OPENBKN_BKN_PROJECT_DB}" service_pw migration_pw agent_tables table sql
    service_pw="$(_openbkn_bkn_project_account_secret "${ns}" "${OPENBKN_BKN_PROJECT_SERVICE_SECRET}" "${OPENBKN_BKN_PROJECT_SERVICE_USER}")" || return 1
    migration_pw="$(_openbkn_bkn_project_account_secret "${ns}" "${OPENBKN_BKN_PROJECT_MIGRATION_SECRET}" "${OPENBKN_BKN_PROJECT_MIGRATION_USER}")" || return 1
    agent_tables="$(printf "SELECT table_name FROM information_schema.tables WHERE table_schema = '%s' AND table_name IN ('%s');\n" \
        "${db}" "$(printf '%s' "${OPENBKN_BKN_PROJECT_AGENT_TABLES}" | sed "s/ /','/g")" |
        _openbkn_mariadb_root_sql -N -B)" || { log_error "Cannot read the Agent tables for bkn-project's migration account"; return 1; }
    local user
    sql=""
    for user in "${OPENBKN_BKN_PROJECT_MIGRATION_USER}:${migration_pw}" "${OPENBKN_BKN_PROJECT_SERVICE_USER}:${service_pw}"; do
        sql+="CREATE USER IF NOT EXISTS '${user%%:*}'@'%' IDENTIFIED BY $(_openbkn_sql_quote "${user#*:}");"$'\n'
        sql+="ALTER USER '${user%%:*}'@'%' IDENTIFIED BY $(_openbkn_sql_quote "${user#*:}");"$'\n'
    done
    # ALTER as well: migration 0035 adds columns to a table an earlier migration
    # created (checked on MariaDB 11.4 with bkn-project 0.2.2's migrate).
    sql+="GRANT CREATE, ALTER, SELECT, INSERT ON \`${db}\`.* TO '${OPENBKN_BKN_PROJECT_MIGRATION_USER}'@'%';"$'\n'
    for table in ${agent_tables}; do
        sql+="GRANT UPDATE ON \`${db}\`.\`${table}\` TO '${OPENBKN_BKN_PROJECT_MIGRATION_USER}'@'%';"$'\n'
    done
    sql+="GRANT SELECT, INSERT, UPDATE, DELETE ON \`${db}\`.* TO '${OPENBKN_BKN_PROJECT_SERVICE_USER}'@'%';"$'\n'
    if ! printf '%s' "${sql}" | _openbkn_mariadb_root_sql >/dev/null; then
        log_error "Cannot create bkn-project's database accounts"
        return 1
    fi
    log_info "bkn-project database accounts ready: ${OPENBKN_BKN_PROJECT_SERVICE_USER} (Secret ${OPENBKN_BKN_PROJECT_SERVICE_SECRET}), ${OPENBKN_BKN_PROJECT_MIGRATION_USER} (Secret ${OPENBKN_BKN_PROJECT_MIGRATION_SECRET})"
}

# After the bkn-project release (whatever its result): grant the service account
# every t_bkn_project_* table the migration created, plus SELECT on the ledger,
# then drop the install-window grant. The grants stay when this fails, so the
# service keeps working and a re-run completes the narrowing.
_openbkn_narrow_bkn_project_service_account() {
    local db="${OPENBKN_BKN_PROJECT_DB}" user="${OPENBKN_BKN_PROJECT_SERVICE_USER}" tables table sql=""
    tables="$(printf "SELECT table_name FROM information_schema.tables WHERE table_schema = '%s' AND table_name LIKE 't\\\\_bkn\\\\_project\\\\_%%';\n" "${db}" |
        _openbkn_mariadb_root_sql -N -B)" || { log_error "Cannot list bkn-project tables"; return 1; }
    for table in ${tables}; do
        sql+="GRANT SELECT, INSERT, UPDATE, DELETE ON \`${db}\`.\`${table}\` TO '${user}'@'%';"$'\n'
    done
    sql+="GRANT SELECT ON \`${db}\`.\`ee_bkn_project_schema_migration\` TO '${user}'@'%';"$'\n'
    if [[ -z "${tables}" ]] || ! printf '%s' "${sql}" | _openbkn_mariadb_root_sql >/dev/null; then
        log_error "Cannot grant ${user} its bkn-project tables; it keeps database-wide access until a re-run succeeds"
        return 1
    fi
    if ! printf "REVOKE SELECT, INSERT, UPDATE, DELETE ON \`%s\`.* FROM '%s'@'%%';\n" "${db}" "${user}" |
        _openbkn_mariadb_root_sql >/dev/null 2>&1; then
        # Error 1141: no database-wide grant left to revoke.
        printf "SHOW GRANTS FOR '%s'@'%%';\n" "${user}" | _openbkn_mariadb_root_sql -N -B 2>/dev/null |
            grep -q "ON \`${db}\`\.\* " && { log_error "Cannot narrow ${user} to its bkn-project tables"; return 1; }
    fi
    log_info "bkn-project service account ${user} limited to its $(printf '%s\n' ${tables} | wc -l | tr -d ' ') tables"
}

_secret_is_owned_by_release() {
    local secret_name="$1"
    local namespace="$2"
    local release_name="$3"
    local owner
    owner="$(kubectl get secret "${secret_name}" -n "${namespace}" \
        -o jsonpath='{.metadata.annotations.meta\.helm\.sh/release-name}{"|"}{.metadata.annotations.meta\.helm\.sh/release-namespace}{"|"}{.metadata.labels.app\.kubernetes\.io/managed-by}' \
        2>/dev/null || true)"
    [[ "${owner}" == "${release_name}|${namespace}|Helm" ]]
}

# Safe uses the same Kafka connection/Secret as the complete Audit install,
# but its Chart takes a broker string and flat Secret-reference keys.
# Preserve an environment supplied once at installation, as AO already does.
_openbkn_safe_audit_environment() {
    local namespace="$1" value release
    if value="$(_openbkn_last_set_value auditPublisher.environment "${CORE_SET_VALUES[@]-}")"; then
        printf '%s' "${value}"
        return 0
    fi
    value="$(config_yaml_top_field auditPublisher environment)"
    if [[ -n "${value}" ]]; then printf '%s' "${value}"; return 0; fi
    for release in bkn-safe agent-observability; do
        value="$(set -o pipefail; helm get values "${release}" -n "${namespace}" --all -o json 2>/dev/null |
            python3 -c 'import json,sys; print(json.load(sys.stdin).get("auditPublisher", {}).get("environment", "") or "")' 2>/dev/null)" || continue
        if [[ -n "${value}" ]]; then printf '%s' "${value}"; return 0; fi
    done
    printf development
}

_openbkn_safe_audit_profile_sets() {
    local namespace="$1" key value
    CORE_RELEASE_EXTRA_SETS+=("auditPublisher.enabled=true")
    for key in environment brokers credentialsSecretName usernameSecretKey passwordSecretKey; do
        value="$(config_yaml_top_field auditPublisher "${key}")"
        # AO uses an array at this shared key; Safe needs the MQ broker string.
        [[ "${key}" != brokers || "${value}" != \[* ]] || value=""
        if [[ -z "${value}" ]]; then
            case "${key}" in
                environment) value="$(_openbkn_safe_audit_environment "${namespace}")" ;;
                brokers) value="$(_openbkn_trace_kafka_brokers)" ;;
                credentialsSecretName) value="${OPENBKN_TRACE_KAFKA_SECRET}" ;;
                usernameSecretKey) value=username ;;
                passwordSecretKey) value=password ;;
            esac
        fi
        # Escape the broker-list separator for Helm's strvals parser.
        CORE_RELEASE_EXTRA_SETS+=("auditPublisher.${key}=${value//,/\\,}")
    done
}

_openbkn_safe_audit_profile_matches() {
    local namespace="$1" values item key override
    local -a CORE_RELEASE_EXTRA_SETS=() expected=()
    if ! values="$(helm get values bkn-safe -n "${namespace}" --all -o json 2>/dev/null)"; then
        return 2
    fi
    _openbkn_safe_audit_profile_sets "${namespace}"
    for item in "${CORE_RELEASE_EXTRA_SETS[@]}"; do
        key="${item%%=*}"
        if override="$(_openbkn_last_set_value "${key}" "${CORE_SET_VALUES[@]-}")"; then
            item="${key}=${override}"
        fi
        expected+=("${item}")
    done
    python3 -c '
import json, sys
try:
    publisher = json.load(sys.stdin).get("auditPublisher", {})
    for item in sys.argv[1:]:
        key, expected = item.split("=", 1)
        actual = publisher.get(key.split(".", 1)[1])
        actual = str(actual).lower() if isinstance(actual, bool) else str(actual)
        if actual != expected.replace("\\,", ","):
            sys.exit(1)
except (ValueError, TypeError, AttributeError):
    sys.exit(2)
' "${expected[@]}" <<<"${values}"
}

_openbkn_sample_gateway_base_url() {
    # Helm --set accepts multiple assignments, escaped commas and list values.
    # Only extract the top-level scalar gateway; leave other profiles unchanged.
    python3 - "${CORE_SET_VALUES[@]-}" <<'PY_GATEWAY'
import sys
value = "http://ingress-nginx-controller.ingress-nginx.svc.cluster.local"
for argument in sys.argv[1:]:
    fields, field, escaped, depth = [], [], False, 0
    for character in argument:
        if escaped:
            field.append(character)
            escaped = False
        elif character == "\\":
            escaped = True
        elif character == "," and depth == 0:
            fields.append("".join(field))
            field = []
        else:
            # Helm starts a list only when the value begins with an opening brace.
            if character == "{" and "=" in field and field.index("=") == len(field) - 1:
                depth = 1
            elif character == "}" and depth:
                depth = 0
            field.append(character)
    fields.append("".join(field))
    for assignment in fields:
        key, separator, candidate = assignment.partition("=")
        if separator and key == "baseURL":
            value = candidate
print(value)
PY_GATEWAY
}

_openbkn_release_extra_sets() {
    local release_name="$1"
    local namespace="${2:-${CORE_NAMESPACE}}"
    CORE_RELEASE_EXTRA_SETS=()
    CORE_RELEASE_EXTRA_SET_STRINGS=()
    if [[ "${release_name}" == "agent-observability" ]]; then
        _openbkn_trace_profile_sets "${release_name}"
        if ! kubectl get secret "${OPENBKN_TRACE_INGEST_SECRET}" -n "${namespace}" >/dev/null 2>&1; then
            CORE_RELEASE_EXTRA_SETS+=("evidence.ingestAuth.createSecret=true")
        elif _secret_is_owned_by_release "${OPENBKN_TRACE_INGEST_SECRET}" "${namespace}" "${release_name}"; then
            CORE_RELEASE_EXTRA_SETS+=("evidence.ingestAuth.createSecret=true")
        else
            CORE_RELEASE_EXTRA_SETS+=("evidence.ingestAuth.createSecret=false")
        fi
    elif [[ "${release_name}" == "agent-retrieval" || "${release_name}" == "otelcol-contrib" ||
            "${release_name}" == "vega-backend" || "${release_name}" == "bkn-backend" ||
            "${release_name}" == "ontology-query" || "${release_name}" == "agent-operator-integration" ||
            "${release_name}" == "bkn-agent" ]]; then
        # This list gates _openbkn_trace_profile_sets: a release absent here
        # never reaches the case inside it, however complete that case looks.
        # Adding a producer means adding it in both places.
        _openbkn_trace_profile_sets "${release_name}"
        if [[ "${release_name}" == "agent-retrieval" ]]; then
            # This chart renders metadata.namespace from values; keep it aligned
            # with Helm's target namespace so the private lifecycle policy matches.
            CORE_RELEASE_EXTRA_SETS+=("namespace=${namespace}")
        fi
    elif [[ "${release_name}" == "bkn-sample-studio" ]]; then
        # Use the product MariaDB distribution for the shared sample server,
        # preserving offline registry selection instead of pulling a new source.
        local sample_database_image sample_database_registry
        sample_database_image="${MARIADB_IMAGE:-}"
        if [[ -z "${sample_database_image}" ]]; then
            sample_database_registry="$(resolve_openbkn_image_registry "${MARIADB_IMAGE_REGISTRY:-}")"
            sample_database_image="$(compose_image_ref "${sample_database_registry}" "${MARIADB_IMAGE_REPOSITORY:-mariadb}" "${MARIADB_IMAGE_TAG}")"
        fi
        if [[ "${sample_database_image}" == *@sha256:* ]]; then
            CORE_RELEASE_EXTRA_SET_STRINGS+=("sampleDatabase.image.repository=${sample_database_image%@*}")
            CORE_RELEASE_EXTRA_SET_STRINGS+=("sampleDatabase.image.digest=${sample_database_image##*@}")
        else
            CORE_RELEASE_EXTRA_SET_STRINGS+=("sampleDatabase.image.repository=${sample_database_image%:*}")
            CORE_RELEASE_EXTRA_SET_STRINGS+=("sampleDatabase.image.tag=${sample_database_image##*:}")
        fi
        if [[ -n "${MARIADB_STORAGE_CLASS:-}" ]]; then
            CORE_RELEASE_EXTRA_SET_STRINGS+=("sampleDatabase.persistence.storageClass=${MARIADB_STORAGE_CLASS}")
        fi
        # Public accessAddress may use a private CA. Samples use the existing
        # internal HTTP Ingress; explicit operator --set overrides still win.
        local sample_gateway
        sample_gateway="$(_openbkn_sample_gateway_base_url)"
        # Preserve scalar URL punctuation when passing it through Helm strvals again.
        sample_gateway="${sample_gateway//\\/\\\\}"
        sample_gateway="${sample_gateway//,/\\,}"
        CORE_RELEASE_EXTRA_SET_STRINGS+=("baseURL=${sample_gateway}")
    elif [[ "${release_name}" == "bkn-project" ]]; then
        # --set: above every -f (config.yaml's platform account included), below
        # the operator's own --set values.
        if _openbkn_bkn_project_accounts_managed; then
            CORE_RELEASE_EXTRA_SET_STRINGS+=("depServices.rds.existingSecret=${OPENBKN_BKN_PROJECT_SERVICE_SECRET}")
            CORE_RELEASE_EXTRA_SET_STRINGS+=("migration.existingSecret=${OPENBKN_BKN_PROJECT_MIGRATION_SECRET}")
        fi
    elif [[ "${release_name}" == "bkn-safe" ]]; then
        _openbkn_safe_audit_profile_sets "${namespace}"
        local initial_pwd
        initial_pwd="$(_openbkn_read_initial_password)"
        if [[ -n "${initial_pwd}" ]]; then
            # Helm strvals escapes backslashes and commas even with --set-string.
            initial_pwd="${initial_pwd//\\/\\\\}"
            initial_pwd="${initial_pwd//,/\\,}"
            CORE_RELEASE_EXTRA_SET_STRINGS+=("config.initialPassword=${initial_pwd}")
        else
            log_warn "bknSafe.initialPassword not recorded in ${CONFIG_YAML_PATH} — bkn-safe will generate an admin password and log it once (re-run 'deploy.sh config generate' to record one)."
        fi

        local instance_id
        instance_id="$(_bkn_safe_instance_id "${namespace}")"
        if [[ -n "${instance_id}" ]]; then
            # --set-string: an all-digit machineID would otherwise be coerced to
            # a number and come back out reformatted, changing the fingerprint.
            CORE_RELEASE_EXTRA_SET_STRINGS+=("config.license.instanceId=${instance_id}")
        else
            log_warn "Could not derive a hardware instance identity from any node (status.nodeInfo.systemUUID / machineID) — commercial licenses cannot be activated on this cluster until config.license.instanceId is set to a host-derived, stable value."
        fi
    fi
}

# Chart version equality alone is not sufficient for agent-observability: the
# product installer supplies its durable Trace profile as Helm values, while
# the standalone chart deliberately defaults to in-memory stores. Reconcile a
# release that was installed directly (or before the profile existed) so a
# later normal install cannot leave conversations volatile after a Pod restart.
_openbkn_agent_observability_has_durable_profile() {
    local namespace="$1"
    local values
    if ! values="$(helm get values agent-observability -n "${namespace}" --all -o json 2>/dev/null)"; then
        return 2
    fi
    python3 -c '
import json, sys
try:
    values = json.load(sys.stdin)
except (json.JSONDecodeError, TypeError):
    sys.exit(2)
core = values.get("core", {})
evidence = values.get("evidence", {})
opensearch = values.get("opensearch", {})
durable = (
    core.get("store") == "mariadb"
    and core.get("projection", {}).get("enabled") is True
    and evidence.get("store") == "opensearch"
    and bool(evidence.get("ingestAuth", {}).get("existingSecret"))
    and bool(opensearch.get("traceTimestampPipeline"))
    and opensearch.get("traceTimestampPipelineRevision") == "index-default-pipeline-v1"
)
sys.exit(0 if durable else 1)
' <<<"${values}"
}

_openbkn_agent_observability_profile_is_explicitly_volatile() {
    local key value
    local -a set_values=("${CORE_SET_VALUES[@]-}")
    for key in core.store core.projection.enabled evidence.store evidence.ingestAuth.existingSecret; do
        value="$(_openbkn_last_set_value "${key}" "${set_values[@]}")" || continue
        case "${key}:${value}" in
            core.store:mariadb|core.projection.enabled:true|evidence.store:opensearch)
                ;;
            evidence.ingestAuth.existingSecret:*)
                [[ -n "${value}" ]] || return 0
                ;;
            *) return 0 ;;
        esac
    done
    return 1
}

# Collector builds prior to the index-level timestamp repair passed a pipeline
# option that the currently delivered Collector binary rejects at startup. Helm
# still considers that release deployed, so chart-version equality alone would
# leave it CrashLooping forever. Inspect the recorded values and reconcile it
# once; empty/missing is the supported current state.
_openbkn_otelcol_has_unsupported_pipeline() {
    local namespace="$1"
    local values
    if ! values="$(helm get values otelcol-contrib -n "${namespace}" --all -o json 2>/dev/null)"; then
        return 2
    fi
    python3 -c '
import json, sys
try:
    values = json.load(sys.stdin)
except (json.JSONDecodeError, TypeError):
    sys.exit(2)
pipeline = values.get("opensearchExporter", {}).get("pipeline")
sys.exit(0 if isinstance(pipeline, str) and pipeline.strip() else 1)
' <<<"${values}"
}

_openbkn_last_set_value() {
    local key="$1"
    shift
    local item value="" found=false
    for item in "$@"; do
        if [[ "${item}" == "${key}="* ]]; then
            value="${item#*=}"
            found=true
        fi
    done
    if [[ "${found}" == true ]]; then
        printf '%s\n' "${value}"
        return 0
    fi
    return 1
}

# Compare the installed values with the actual generated product profile.
# Values read failures preserve the existing skip policy; mismatches reconcile.
_openbkn_trace_control_profile_matches() {
    local release_name="$1" namespace="$2" values
    if ! values="$(helm get values "${release_name}" -n "${namespace}" --all -o json 2>/dev/null)"; then
        return 2
    fi
    _openbkn_trace_profile_sets "${release_name}"
    local item key override
    local -a expected_items=()
    for item in "${CORE_RELEASE_EXTRA_SETS[@]:-}" "${CORE_RELEASE_EXTRA_SET_STRINGS[@]:-}"; do
        [[ "${item}" == *=* ]] || continue
        key="${item%%=*}"
        if override="$(_openbkn_last_set_value "${key}" "${CORE_SET_VALUES[@]-}")"; then
            item="${key}=${override}"
        fi
        expected_items+=("${item}")
    done
    python3 -c '
import json, re, sys
try:
    installed = json.load(sys.stdin)
    if not isinstance(installed, dict):
        sys.exit(2)
except (json.JSONDecodeError, TypeError):
    sys.exit(2)
for item in sys.argv[1:]:
    if "=" not in item:
        continue
    key, expected = item.split("=", 1)
    if "evidencePublisher" not in key and ".publisher." not in key and not key.startswith(("traceAdmission.", "kafkaConsumers.evidence.")):
        continue
    current = installed
    for part in key.split("."):
        match = re.fullmatch(r"([^\[]+)\[(\d+)\]", part)
        if match:
            current = current.get(match[1]) if isinstance(current, dict) else None
            index = int(match[2])
            current = current[index] if isinstance(current, list) and index < len(current) else None
        else:
            current = current.get(part) if isinstance(current, dict) else None
    actual = str(current).lower() if isinstance(current, bool) else str(current)
    if actual != expected:
        sys.exit(1)
sys.exit(0)
' "${expected_items[@]:-}" <<<"${values}"
}

_openbkn_should_skip_upgrade() {
    local release_name="$1"
    local namespace="$2"
    local chart_name="$3"
    local target_version="$4"

    if _openbkn_has_runtime_values "${release_name}"; then
        return 1
    fi
    if ! should_skip_upgrade_same_chart_version "${release_name}" "${namespace}" "${chart_name}" "${target_version}"; then
        return 1
    fi
    if [[ "${release_name}" == "bkn-sample-studio" ]]; then
        # Registry/executor settings are delivery-critical even when the Chart
        # version is unchanged. Reapply the current explicit values and Chart
        # defaults instead of trusting a gateway-only skip comparison.
        log_info "Reconcile bkn-sample-studio image source and gateway configuration."
        return 1
    fi
    if [[ "${release_name}" == "bkn-safe" ]]; then
        _openbkn_safe_audit_profile_matches "${namespace}"
        case "$?" in
            0) ;;
            1)
                log_info "Reconcile bkn-safe: installed Audit publisher profile differs."
                return 1
                ;;
            *)
                log_warn "Cannot read bkn-safe Helm values; preserving the version-skip decision."
                return 0
                ;;
        esac
    fi
    if [[ "${release_name}" == agent-observability ]] && _openbkn_agent_observability_profile_is_explicitly_volatile; then
        return 0
    fi
    case "${release_name}" in
        agent-observability|bkn-backend|ontology-query|agent-retrieval|agent-operator-integration|bkn-agent|otelcol-contrib)
            CORE_RELEASE_EXTRA_SETS=()
            CORE_RELEASE_EXTRA_SET_STRINGS=()
            _openbkn_trace_control_profile_matches "${release_name}" "${namespace}"
            case "$?" in
                0) ;;
                1)
                    log_info "Reconcile ${release_name}: installed Trace control/publisher profile differs."
                    return 1
                    ;;
                *)
                    log_warn "Cannot read ${release_name} Helm values; preserving the version-skip decision."
                    return 0
                    ;;
            esac
            ;;
    esac
    if [[ "${release_name}" == "agent-observability" ]]; then
        _openbkn_agent_observability_has_durable_profile "${namespace}"
        case "$?" in
            0) ;;
            1)
                if _openbkn_agent_observability_profile_is_explicitly_volatile; then
                    return 0
                fi
                log_info "Reconcile agent-observability: installed runtime profile is not durable."
                return 1
                ;;
            *)
                log_warn "Cannot read agent-observability Helm values; preserving the version-skip decision to avoid an unverified rollout."
                return 0
                ;;
        esac
    fi
    if [[ "${release_name}" == "otelcol-contrib" ]]; then
        _openbkn_otelcol_has_unsupported_pipeline "${namespace}"
        case "$?" in
            0)
                log_info "Reconcile otelcol-contrib: installed values contain unsupported OpenSearch pipeline configuration."
                return 1
                ;;
            1) ;;
            *)
                log_warn "Cannot read otelcol-contrib Helm values; preserving the version-skip decision to avoid an unverified rollout."
                return 0
                ;;
        esac
    fi
    return 0
}

# Install a single bkn-foundry release from a local .tgz
_install_openbkn_release_local() {
    local release_name="$1"
    local charts_dir="$2"
    local namespace="$3"
    local mode="${4:-apply}"
    local requested_version
    local chart_name

    requested_version="$(_openbkn_resolve_release_version "${release_name}")"
    chart_name="$(_openbkn_resolve_chart_name "${release_name}")"

    local chart_tgz=""
    if [[ -n "${requested_version}" ]]; then
        chart_tgz="$(find_cached_chart_tgz_by_version "${charts_dir}" "${chart_name}" "${requested_version}" || true)"
    fi
    if [[ -z "${chart_tgz}" ]]; then
        chart_tgz="$(_openbkn_find_local_chart "${charts_dir}" "${chart_name}")"
    fi

    if [[ -z "${chart_tgz}" ]]; then
        log_error "✗ Local chart not found for ${release_name} (${chart_name}) in ${charts_dir}"
        return 1
    fi

    local target_version
    target_version="${requested_version}"
    if [[ -z "${target_version}" ]]; then
        target_version="$(get_local_chart_version "${chart_tgz}")"
    fi
    if [[ -z "${CORE_COMMERCIAL_MANIFEST:-}" && "${release_name}" != agent-observability && "${release_name}" != sandbox ]] && _openbkn_should_skip_upgrade "${release_name}" "${namespace}" "${chart_name}" "${target_version}"; then
        return 0
    fi

    log_info "Installing ${release_name} from local chart: $(basename "${chart_tgz}")..."

    local -a helm_args=(
        "upgrade" "--install" "${release_name}" "${chart_tgz}"
        "--namespace" "${namespace}"
        "-f" "${CONFIG_YAML_PATH}"
        "--wait" "--timeout=600s"
    )

    if [[ -n "${CORE_COMMERCIAL_MANIFEST:-}" && -n "${_OPENBKN_COMMERCIAL_DIR:-}" && -f "${_OPENBKN_COMMERCIAL_DIR}/registry-auth.json" ]]; then
        export OPENBKN_COMMERCIAL_IMAGE_PREFIX="${OFFLINE_REGISTRY%/}/openbkn-ai-ee/"
        export OPENBKN_COMMERCIAL_PULL_SECRET="openbkn-commercial-pull"
        helm_args+=(--post-renderer "${SCRIPT_DIR}/scripts/lib/commercial_post_render.py")
    fi
    if _openbkn_has_runtime_values "${release_name}"; then
        helm_args+=("-f" "${_OPENBKN_RUNTIME_DIR}/${release_name}.values.json")
    fi

    # Per-release values first, then all --set values (so explicit --set wins)
    local set_value
    _openbkn_release_extra_sets "${release_name}" "${namespace}"
    for set_value in "${CORE_RELEASE_EXTRA_SETS[@]}"; do
        helm_args+=("--set" "${set_value}")
    done
    for set_value in "${CORE_RELEASE_EXTRA_SET_STRINGS[@]}"; do
        helm_args+=("--set-string" "${set_value}")
    done
    for set_value in "${CORE_SET_VALUES[@]}"; do
        helm_args+=("--set" "${set_value}")
    done

    if _openbkn_has_runtime_values "${release_name}"; then
        local runtime_image_key runtime_image_value
        while IFS=$'\t' read -r runtime_image_key runtime_image_value; do
            [[ -n "${runtime_image_key}" ]] || continue
            [[ "${runtime_image_key}" != registry || "${OFFLINE_MODE:-false}" != true || -n "${CORE_COMMERCIAL_MANIFEST:-}" ]] || continue
            helm_args+=("--set-string" "image.${runtime_image_key}=${runtime_image_value}")
        done < <(python3 -c 'import json,sys; v=json.load(open(sys.argv[1])).get("image",{}); [print(k+"\t"+str(v[k])) for k in ("registry","repository","tag") if k in v]' "${_OPENBKN_RUNTIME_DIR}/${release_name}.values.json")
    fi
    if [[ "${mode}" == --runtime-prepare-only ]]; then
        python3 "${SCRIPT_DIR}/scripts/lib/runtime_profile.py" render --state "${_OPENBKN_RUNTIME_DIR}" --release "${release_name}" -- "${helm_args[@]}"
        return $?
    fi

    if [[ "${mode}" == --prepare-only ]]; then
        _openbkn_helm_upgrade_release "${release_name}" "${namespace}" --prepare-only "${chart_name}-${target_version}" "${helm_args[@]}"
    else
        _openbkn_helm_upgrade_release "${release_name}" "${namespace}" "${helm_args[@]}"
    fi
}

# Install a single bkn-foundry release from a Helm repository
_install_openbkn_release_repo() {
    local release_name="$1"
    local namespace="$2"
    local helm_repo_name="$3"
    local release_version="$4"
    local mode="${5:-apply}"
    local chart_name
    chart_name="$(_openbkn_resolve_chart_name "${release_name}")"

    local chart_ref
    chart_ref="$(build_chart_ref "${helm_repo_name}" "${chart_name}")"

    local target_version="${release_version}"
    if [[ -z "${target_version}" ]]; then
        target_version=$(get_repo_chart_latest_version "${helm_repo_name}" "${chart_name}")
    fi

    if [[ -z "${CORE_COMMERCIAL_MANIFEST:-}" && "${release_name}" != agent-observability && "${release_name}" != sandbox ]] && _openbkn_should_skip_upgrade "${release_name}" "${namespace}" "${chart_name}" "${target_version}"; then
        return 0
    fi

    # Clean up any pending state before installing
    local current_status
    current_status=$(helm status "${release_name}" -n "${namespace}" -o json 2>/dev/null | grep -o '"status":"[^"]*"' | head -1 | cut -d'"' -f4)
    if [[ "${mode}" != --runtime-prepare-only && "${release_name}" != agent-observability && -n "${current_status}" && "${current_status}" != "deployed" && "${current_status}" != "failed" ]]; then
        log_info "Cleaning up ${release_name} (status: ${current_status})..."
        helm uninstall "${release_name}" -n "${namespace}" 2>/dev/null || true
    fi

    log_info "Installing ${release_name} from ${chart_ref}..."

    local -a helm_args=(
        "upgrade" "--install" "${release_name}"
        "${chart_ref}"
        "--namespace" "${namespace}"
        "-f" "${CONFIG_YAML_PATH}"
        "--wait"
    )

    if [[ -n "${release_version}" ]]; then
        helm_args+=("--version" "${release_version}")
    elif [[ "${release_name}" == agent-observability ]]; then
        helm_args+=("--version" "${target_version}")
    fi

    # Bound readiness and post-install hook waits. Helm always waits for hooks
    # (e.g. bkn-safe's client-seed Job), and defaults to only
    # 5m — a cold first-install image pull of a hook's dependency (bkn-safe's
    # bundled postgres, ~8m on a slow CN pull from SWR) blows past that and the
    # whole release is reported failed even though it self-heals. Match the local
    # path's explicit timeout, but generous enough for cold pulls (configurable).
    helm_args+=("--timeout=${CORE_HELM_TIMEOUT:-900s}")

    helm_args+=("--devel")

    if [[ -n "${CORE_COMMERCIAL_MANIFEST:-}" && -n "${_OPENBKN_COMMERCIAL_DIR:-}" && -f "${_OPENBKN_COMMERCIAL_DIR}/registry-auth.json" ]]; then
        export OPENBKN_COMMERCIAL_IMAGE_PREFIX="${OFFLINE_REGISTRY%/}/openbkn-ai-ee/"
        export OPENBKN_COMMERCIAL_PULL_SECRET="openbkn-commercial-pull"
        helm_args+=(--post-renderer "${SCRIPT_DIR}/scripts/lib/commercial_post_render.py")
    fi
    if _openbkn_has_runtime_values "${release_name}"; then
        helm_args+=("-f" "${_OPENBKN_RUNTIME_DIR}/${release_name}.values.json")
    fi

    # Per-release values first, then all --set values (so explicit --set wins)
    local set_value
    _openbkn_release_extra_sets "${release_name}" "${namespace}"
    for set_value in "${CORE_RELEASE_EXTRA_SETS[@]}"; do
        helm_args+=("--set" "${set_value}")
    done
    for set_value in "${CORE_RELEASE_EXTRA_SET_STRINGS[@]}"; do
        helm_args+=("--set-string" "${set_value}")
    done
    for set_value in "${CORE_SET_VALUES[@]}"; do
        helm_args+=("--set" "${set_value}")
    done

    if _openbkn_has_runtime_values "${release_name}"; then
        local runtime_image_key runtime_image_value
        while IFS=$'\t' read -r runtime_image_key runtime_image_value; do
            [[ -n "${runtime_image_key}" ]] || continue
            [[ "${runtime_image_key}" != registry || "${OFFLINE_MODE:-false}" != true || -n "${CORE_COMMERCIAL_MANIFEST:-}" ]] || continue
            helm_args+=("--set-string" "image.${runtime_image_key}=${runtime_image_value}")
        done < <(python3 -c 'import json,sys; v=json.load(open(sys.argv[1])).get("image",{}); [print(k+"\t"+str(v[k])) for k in ("registry","repository","tag") if k in v]' "${_OPENBKN_RUNTIME_DIR}/${release_name}.values.json")
    fi
    if [[ "${mode}" == --runtime-prepare-only ]]; then
        python3 "${SCRIPT_DIR}/scripts/lib/runtime_profile.py" render --state "${_OPENBKN_RUNTIME_DIR}" --release "${release_name}" -- "${helm_args[@]}"
        return $?
    fi

    if [[ "${mode}" == --prepare-only ]]; then
        _openbkn_helm_upgrade_release "${release_name}" "${namespace}" --prepare-only "${chart_name}-${target_version}" "${helm_args[@]}"
    else
        _openbkn_helm_upgrade_release "${release_name}" "${namespace}" "${helm_args[@]}"
    fi
}

# Resolve a --registry shorthand to a full registry/namespace string.
#   swr  -> swr.cn-east-3.myhuaweicloud.com/openbkn-ai
#   ghcr -> ghcr.io/openbkn-ai
#   *    -> used verbatim (treated as a full registry/namespace)
# In offline mode, all registries resolve to ${OFFLINE_REGISTRY}/openbkn-ai
_openbkn_resolve_registry() {
    local raw="$1"
    # In offline mode, always use offline registry
    if [[ "${OFFLINE_MODE}" == "true" ]]; then
        echo "${OFFLINE_REGISTRY}/openbkn-ai"
        return
    fi
    case "${raw}" in
        swr)  echo "swr.cn-east-3.myhuaweicloud.com/openbkn-ai" ;;
        ghcr) echo "ghcr.io/openbkn-ai" ;;
        *)    echo "${raw}" ;;
    esac
}

# True if the active CONFIG_YAML_PATH sets image.registry (so we must not
# clobber it with the swr default — e.g. mac-config.yaml pins its own registry).
_openbkn_config_sets_image_registry() {
    [[ -n "${CONFIG_YAML_PATH:-}" && -f "${CONFIG_YAML_PATH}" ]] || return 1
    awk '
        /^image:[[:space:]]*$/ {inimg=1; next}
        /^[^[:space:]#]/        {inimg=0}
        inimg && /^[[:space:]]+registry:[[:space:]]*[^[:space:]#]/ {found=1; exit}
        END {exit found?0:1}
    ' "${CONFIG_YAML_PATH}"
}

# Inject default --set values for bkn-foundry if user did not override them.
# Keep the legacy 0.1.4 charts from enabling the retired business-system dependency
# when this script is used with a release manifest that still pins those charts.
_openbkn_apply_default_set_values() {
    # image.registry precedence in ONLINE mode: explicit --set image.registry=… wins;
    # else an explicit --registry flag is applied; else if CONFIG_YAML_PATH already sets
    # image.registry we respect it (don't clobber a config's registry, e.g. the
    # Mac dev mac-config.yaml); else default to swr.
    #
    # In OFFLINE mode (--offline flag): Always force offline registry via --set,
    # which takes precedence over config.yaml's image.registry setting.

    # Highest priority: offline mode
    if [[ "${OFFLINE_MODE}" == "true" ]]; then
        local _reg_resolved
        _reg_resolved="$(_openbkn_resolve_registry "offline")"
        CORE_SET_VALUES+=("image.registry=${_reg_resolved}")
        log_info "Offline mode: Forcing image.registry=${_reg_resolved} via --set (overrides config.yaml)"
    elif get_set_value "image.registry" "${CORE_SET_VALUES[@]-}" >/dev/null 2>&1; then
        : # user passed --set image.registry=… explicitly; do not override
    elif [[ -n "${CORE_IMAGE_REGISTRY}" ]]; then
        local _reg_resolved
        _reg_resolved="$(_openbkn_resolve_registry "${CORE_IMAGE_REGISTRY}")"
        CORE_SET_VALUES+=("image.registry=${_reg_resolved}")
        log_info "Image registry applied: --set image.registry=${_reg_resolved} (from --registry=${CORE_IMAGE_REGISTRY})"
    elif _openbkn_config_sets_image_registry; then
        log_info "Image registry: using image.registry from ${CONFIG_YAML_PATH} (pass --registry=swr|ghcr to override)."
    else
        local _reg_resolved
        _reg_resolved="$(_openbkn_resolve_registry "swr")"
        CORE_SET_VALUES+=("image.registry=${_reg_resolved}")
        log_info "Image registry default applied: --set image.registry=${_reg_resolved} (override with --registry=ghcr or --set image.registry=...)."
    fi

    if ! get_set_value "businessDomain.enabled" "${CORE_SET_VALUES[@]-}" >/dev/null 2>&1; then
        CORE_SET_VALUES+=("businessDomain.enabled=false")
        log_info "Default applied: --set businessDomain.enabled=false (override with --set businessDomain.enabled=true)"
    fi

    # Lightweight resource overrides for resource-constrained environments (mac kind / k3s).
    # All four envs are empty by default → k8s/kubeadm path stays at chart defaults
    # (most app charts ship limits=4-8Gi which is over-provisioned for dev).
    # Defaults are layered upstream:
    #   - mac dev: see deploy/dev/lib/mac_common.sh (mac_common_init)
    #   - k3s    : see bkn_apply_k3s_lightweight_defaults in common.sh
    # Apply uniformly to every Core release; per-release tuning (e.g. larger limit for
    # ontology-query) can be added later if a service consistently OOMs at install time.
    local _openbkn_resource_set
    _openbkn_resource_set=0
    if [[ -n "${OPENBKN_CORE_REQ_CPU:-}" ]]; then
        CORE_SET_VALUES+=("resources.requests.cpu=${OPENBKN_CORE_REQ_CPU}")
        _openbkn_resource_set=1
    fi
    if [[ -n "${OPENBKN_CORE_REQ_MEM:-}" ]]; then
        CORE_SET_VALUES+=("resources.requests.memory=${OPENBKN_CORE_REQ_MEM}")
        _openbkn_resource_set=1
    fi
    if [[ -n "${OPENBKN_CORE_LIM_CPU:-}" ]]; then
        CORE_SET_VALUES+=("resources.limits.cpu=${OPENBKN_CORE_LIM_CPU}")
        _openbkn_resource_set=1
    fi
    if [[ -n "${OPENBKN_CORE_LIM_MEM:-}" ]]; then
        CORE_SET_VALUES+=("resources.limits.memory=${OPENBKN_CORE_LIM_MEM}")
        _openbkn_resource_set=1
    fi
    if [[ "${_openbkn_resource_set}" == "1" ]]; then
        log_info "bkn-foundry resource overrides applied (uniform): req cpu=${OPENBKN_CORE_REQ_CPU:-<chart>} mem=${OPENBKN_CORE_REQ_MEM:-<chart>} / lim cpu=${OPENBKN_CORE_LIM_CPU:-<chart>} mem=${OPENBKN_CORE_LIM_MEM:-<chart>}"
    fi
}

# Configure a containerd registry mirror so kubelet pulls docker.io third-party
# images (otel/hydra/postgres/minio) via the given mirror host. Needed in CN/
# restricted networks where docker.io is unreachable. Best-effort: never fails the
# install — logs a warning and returns 0 when it cannot act.
#   $1 = mirror host (e.g. docker.m.daocloud.io). "off"/empty disables (caller-gated).
setup_dockerhub_mirror() {
    local mirror_host="$1"
    if [[ -z "${mirror_host}" || "${mirror_host}" == "off" ]]; then
        return 0
    fi

    # Bail out early (before any network probe) when we cannot act: not root, or
    # containerd has no certs.d config_path. Keeps Mac/kind & non-root runs fast.
    if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
        log_warn "dockerhub-mirror: not root (EUID != 0); skipping containerd mirror setup."
        return 0
    fi

    # containerd must be configured with a certs.d config_path for per-host hosts.toml
    # to take effect. If not present, skip (don't fail) and tell the user.
    local containerd_config="/etc/containerd/config.toml"
    local certs_d=""
    if [[ -f "${containerd_config}" ]]; then
        # Parse config_path value, supporting both single and double quotes.
        # Handles: config_path = '/path', config_path = "/path", config_path = '/path'
        certs_d="$(grep -E '^\s*config_path\s*=' "${containerd_config}" 2>/dev/null \
            | head -1 | sed -E "s/.*=\s*['\"]?([^'\"]*)['\"]?\s*$/\1/" | tr -d '[:space:]')"
    fi
    # Reject empty string or relative path (must be absolute for certs.d)
    if [[ -z "${certs_d}" ]] || [[ "${certs_d}" != /* ]]; then
        log_warn "dockerhub-mirror: containerd config_path (certs.d dir) not found or invalid in ${containerd_config}; a certs.d config_path is required for the mirror — skipping (set it and re-run, or pass --dockerhub-mirror=off)."
        return 0
    fi

    # --dockerhub-mirror=auto: probe candidate mirrors and pick the first that
    # serves this stack's docker.io images over the registry-mirror (?ns=docker.io)
    # protocol. Sentinel = oryd/hydra (some mirrors, e.g. docker.m.daocloud.io,
    # 403 namespaced repos over that protocol). Override the list via
    # OPENBKN_DOCKERHUB_MIRROR_CANDIDATES (space-separated).
    if [[ "${mirror_host}" == "auto" ]]; then
        local _candidates="${OPENBKN_DOCKERHUB_MIRROR_CANDIDATES:-docker.1panel.live docker.m.daocloud.io docker.1ms.run dockerproxy.net}"
        local _accept="application/vnd.docker.distribution.manifest.v2+json,application/vnd.oci.image.manifest.v1+json,application/vnd.docker.distribution.manifest.list.v2+json,application/vnd.oci.image.index.v1+json"
        local _cand _picked="" _code _curl_exit
        for _cand in ${_candidates}; do
            # Probe failures are expected on restricted networks. Handle the
            # status here so deploy.sh's set -e does not abort the installation.
            if _code="$(curl -s -m 8 -o /dev/null -w '%{http_code}' -H "Accept: ${_accept}" \
                "https://${_cand}/v2/oryd/hydra/manifests/v26.2.0?ns=docker.io" 2>/dev/null)"; then
                log_info "dockerhub-mirror=auto: probe ${_cand} -> ${_code}"
            else
                _curl_exit=$?
                log_warn "dockerhub-mirror=auto: probe ${_cand} failed (curl exit ${_curl_exit}, HTTP ${_code:-000}); trying next candidate."
                continue
            fi
            if [[ "${_code}" == "200" ]]; then _picked="${_cand}"; break; fi
        done
        if [[ -z "${_picked}" ]]; then
            log_warn "dockerhub-mirror=auto: no candidate mirror reachable for docker.io; skipping (pass --dockerhub-mirror=<host>, or =off)."
            return 0
        fi
        mirror_host="${_picked}"
        log_info "dockerhub-mirror=auto: selected ${mirror_host}"
    fi

    local hosts_dir="${certs_d}/docker.io"
    local hosts_file="${hosts_dir}/hosts.toml"
    mkdir -p "${hosts_dir}"
    cat > "${hosts_file}" <<EOF
server = "https://docker.io"

[host."https://${mirror_host}"]
  capabilities = ["pull", "resolve"]
EOF
    log_info "dockerhub-mirror: wrote ${hosts_file} (docker.io -> https://${mirror_host}); hosts.toml is read per-pull, no containerd restart needed."
}

# Resolve the working manifest for install/download. Default (no --version /
# --version_file / --latest): the newest embedded release manifest; when the
# repo carries none (pre-first-release), follow the current branch's newest
# builds per chart (same resolution as --latest).
_openbkn_resolve_latest_manifest() {
    # --version=dev: named alias for the current-branch channel (same as --latest).
    # Cleared so downstream chart-version resolution never sees "dev" as a version.
    if [[ "${HELM_CHART_VERSION:-}" == "dev" ]]; then
        HELM_CHART_VERSION=""
        CORE_USE_LATEST_MANIFEST="true"
    fi
    if [[ "${CORE_USE_LATEST_MANIFEST:-false}" != "true" ]]; then
        if [[ -n "${HELM_CHART_VERSION:-}" || -n "${CORE_VERSION_MANIFEST_FILE:-}" ]]; then
            return 0
        fi
        local newest_release
        newest_release="$(resolve_latest_embedded_release_manifest "bkn-foundry")"
        if [[ -n "${newest_release}" ]]; then
            CORE_VERSION_MANIFEST_FILE="${newest_release}"
            log_info "Defaulting to newest release manifest: ${newest_release} (pass --latest to follow the checked-out branch instead)."
            return 0
        fi
        log_info "No release manifest in this repo yet — following the checked-out branch's newest builds (pass --version_file=<manifest> for a pinned set)."
        CORE_USE_LATEST_MANIFEST="true"
    fi
    if [[ -n "${CORE_VERSION_MANIFEST_FILE:-}" ]]; then
        log_info "--latest ignored: --version_file is set (${CORE_VERSION_MANIFEST_FILE})."
        return 0
    fi

    local gen_script="${SCRIPT_DIR}/scripts/gen-dev-manifest.sh"
    local tmp_manifest
    tmp_manifest="$(mktemp -t bkn-latest-manifest.XXXXXX.yaml 2>/dev/null || mktemp)"
    log_info "--latest: generating latest manifest via ${gen_script} -> ${tmp_manifest}"
    if ! "${gen_script}" --latest --out="${tmp_manifest}"; then
        log_error "--latest: failed to generate latest manifest via ${gen_script}"
        return 1
    fi
    CORE_VERSION_MANIFEST_FILE="${tmp_manifest}"
    CORE_LATEST_SELECTED_BRANCH="$(git -C "${SCRIPT_DIR}" symbolic-ref --quiet --short HEAD)" || return 1
    log_info "--latest: using generated manifest ${CORE_VERSION_MANIFEST_FILE}"
}

# Install BKN Foundry services via Helm
install_openbkn() (
    # Confine traps and prepared AO arguments to this installation invocation.
    _OPENBKN_AUDIT_PLAN_DIR=""
    _OPENBKN_AUDIT_READY=false
    _OPENBKN_COMMERCIAL_DIR=""
    trap '_openbkn_audit_cleanup; _openbkn_runtime_cleanup' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    _install_openbkn_impl "$@"
)

_install_openbkn_impl() {
    log_info "Installing BKN Foundry services via Helm..."
    _openbkn_prepare_commercial_manifest || return 1
    _openbkn_resolve_latest_manifest || return 1
   if [[ "${OFFLINE_MODE}" != "true" ]]; then
        setup_dockerhub_mirror "${CORE_DOCKERHUB_MIRROR}"
    fi

    _openbkn_require_version_manifest || return 1
    _openbkn_apply_default_set_values

    if ! ensure_platform_prerequisites; then
        log_error "Failed to ensure platform prerequisites for BKN Foundry"
        diagnose_cluster_context
        return 1
    fi
    reconcile_openbkn_firewall all || return 1

    # macOS kind / BYOK: platform bootstrap is skipped, so ensure_data_services is not run above.
    # Install the same bundled data layer as `deploy.sh data-services install` unless opted out.
    if [[ "${OPENBKN_SKIP_PLATFORM_BOOTSTRAP:-false}" == "true" ]] && [[ "${OPENBKN_SKIP_DATA_SERVICES_BUNDLE:-false}" != "true" ]]; then
        log_info "Bring-your-own cluster: ensuring bundled data services before bkn-foundry (skip with OPENBKN_SKIP_DATA_SERVICES_BUNDLE=true)"
        if ! ensure_data_services; then
            log_error "Failed to ensure data services before BKN Foundry"
            return 1
        fi
    fi

    local namespace
    namespace="$(_openbkn_resolve_target_namespace)"

    kubectl create namespace "${namespace}" 2>/dev/null || true

    local charts_dir
    charts_dir="$(_openbkn_resolve_charts_dir)"

    local use_local=false
    if [[ -n "${charts_dir}" && -d "${charts_dir}" ]]; then
        use_local=true
        log_info "Using local bkn-foundry charts from: ${charts_dir}"
    else
        log_info "No explicit local bkn-foundry charts directory provided, using remote chart source."
        log_info "  Version:   ${HELM_CHART_VERSION}"
        if [[ -n "${CORE_VERSION_MANIFEST_FILE:-}" ]]; then
            log_info "  Version Manifest: ${CORE_VERSION_MANIFEST_FILE}"
        fi
        HELM_CHART_REPO_NAME="${HELM_CHART_REPO_NAME:-openbkn}"
        HELM_CHART_REPO_URL="${HELM_CHART_REPO_URL:-https://openbkn-ai.github.io/helm-repo/}"
        parse_manifest_source "${CORE_VERSION_MANIFEST_FILE:-}"
        log_chart_source "${HELM_CHART_REPO_NAME}" "${HELM_CHART_REPO_URL}"
        ensure_chart_source "${HELM_CHART_REPO_NAME}" "${HELM_CHART_REPO_URL}"
    fi

    log_info "Target namespace: ${namespace}"

    local bkn_safe_existed_before_install="false"
    if _openbkn_release_exists "bkn-safe" "${namespace}"; then
        bkn_safe_existed_before_install="true"
    fi

    if ! init_openbkn_databases; then
        log_error "Failed to initialize BKN Foundry databases"
        return 1
    fi

    local -a release_names=()
    bkn_mapfile_compat release_names _openbkn_release_names


    _openbkn_prepare_runtime_profile "${namespace}" "${release_names[@]}" || return 1
    if [[ -f "${_OPENBKN_RUNTIME_DIR:-}/profile.json" ]]; then
        local runtime_release runtime_version
        while IFS= read -r runtime_release; do
            [[ -n "${runtime_release}" ]] || continue
            runtime_version="$(_openbkn_resolve_release_version "${runtime_release}")"
            if [[ "${use_local}" == true ]]; then
                _install_openbkn_release_local "${runtime_release}" "${charts_dir}" "${namespace}" --runtime-prepare-only || return 1
            else
                _install_openbkn_release_repo "${runtime_release}" "${namespace}" "${HELM_CHART_REPO_NAME}" "${runtime_version}" --runtime-prepare-only || return 1
            fi
        done < <(python3 -c 'import json,sys; print("\n".join(json.load(open(sys.argv[1]))["releases"]))' "${_OPENBKN_RUNTIME_DIR}/profile.json")
        if [[ -n "${CORE_COMMERCIAL_MANIFEST:-}" && -n "${_OPENBKN_COMMERCIAL_DIR:-}" && -f "${_OPENBKN_COMMERCIAL_DIR}/registry-auth.json" ]]; then
            python3 "${SCRIPT_DIR}/scripts/lib/commercial_auth.py" --namespace "${namespace}" \
                --auth-file "${_OPENBKN_COMMERCIAL_DIR}/registry-auth.json" || return 1
        fi
        python3 "${SCRIPT_DIR}/scripts/lib/runtime_profile.py" apply --state "${_OPENBKN_RUNTIME_DIR}" --namespace "${namespace}" || return 1
    fi

    if _openbkn_release_list_contains "agent-observability" "${release_names[@]}"; then
        if ! _openbkn_prepare_trace_profile "${namespace}"; then
            log_error "BKN Trace installation profile is not ready"
            return 1
        fi
        _openbkn_warn_unwired_evidence_producers "${release_names[@]}"
        local ao_version
        ao_version="$(_openbkn_resolve_release_version agent-observability)"
        if [[ "${use_local}" == true ]]; then
            _install_openbkn_release_local agent-observability "${charts_dir}" "${namespace}" --prepare-only || return 1
        else
            _install_openbkn_release_repo agent-observability "${namespace}" "${HELM_CHART_REPO_NAME}" "${ao_version}" --prepare-only || return 1
        fi
    fi

    local release_version
    for release_name in "${release_names[@]}"; do
        release_version="$(_openbkn_resolve_release_version "${release_name}")"
        if [[ "${use_local}" == "true" ]]; then
            _install_openbkn_release_local "${release_name}" "${charts_dir}" "${namespace}" || return 1
        else
            _install_openbkn_release_repo "${release_name}" "${namespace}" "${HELM_CHART_REPO_NAME}" "${release_version}" || return 1
        fi
    done

    if [[ -f "${_OPENBKN_RUNTIME_DIR:-}/profile.json" ]]; then
        local -a runtime_addon_args=()
        if [[ "${OFFLINE_MODE:-false}" == "true" ]]; then
            runtime_addon_args+=(--offline-registry "${OFFLINE_REGISTRY}")
        fi
        python3 "${SCRIPT_DIR}/scripts/lib/runtime_profile.py" install-addons \
            --state "${_OPENBKN_RUNTIME_DIR}" --namespace "${namespace}" --config "${CONFIG_YAML_PATH}" \
            --profile "${CORE_RUNTIME_PROFILE:-}" --charts-dir "${charts_dir}" \
            --latest-branch "${CORE_LATEST_SELECTED_BRANCH}" --image-tag "${CORE_IMAGE_TAG}" \
            --timeout "${CORE_HELM_TIMEOUT:-900s}" "${runtime_addon_args[@]}" || return 1
    fi

    log_info "BKN Foundry services installation completed."

    # 退役已被别处接管/下线的历史 release（见 _OPENBKN_RETIRED_RELEASES）。
    # 放在装完全部在册 release 之后：确保承接方已就绪，退役旧 release 不留服务空窗。
    _openbkn_uninstall_retired_releases "${namespace}"

    # Publish the install-status snapshot + endpoint and wait for it to become ready.
    # The install is not complete until its operator-facing verification page works.
    if ! gen_install_status_json; then
        log_error "OpenBKN installation did not complete: install-status is unavailable."
        return 1
    fi

    # Best-effort initialization after installation: failures warn without changing
    # the platform install result. Also runs when chart upgrades were skipped.
    source "${SCRIPT_DIR}/scripts/lib/oss_storage.sh"
    oss_provision_default_storage "${namespace}"

    local _host _port _scheme
    _host="$(_read_access_address_field "host" 2>/dev/null || true)"
    _port="$(_read_access_address_field "port" 2>/dev/null || true)"
    _scheme="$(_read_access_address_field "scheme" 2>/dev/null || true)"
    _host="${_host:-localhost}"
    _port="${_port:-443}"
    _scheme="${_scheme:-https}"

    echo ""
    echo "============================================"
    echo "  Open Studio to verify your installation:"
    echo "  (sign in, then administrators can open Service Operations from the user menu)"
    echo ""
    if [[ "${_port}" == "443" || "${_port}" == "80" ]]; then
        echo "    ${_scheme}://${_host}/studio"
    else
        echo "    ${_scheme}://${_host}:${_port}/studio"
    fi
    # Platform account credentials (NOT database passwords): the console admin
    # initial password, which is also the initial password handed to users
    # created without an explicit one. Shown only on the first install, and
    # only as the place it is stored: install output ends up in shared logs.
    local _initial_pwd
    _initial_pwd="$(_openbkn_read_initial_password)"
    if _openbkn_should_show_bkn_safe_initial_password "${bkn_safe_existed_before_install}" "${_initial_pwd}"; then
        echo ""
        echo "  Console sign-in (a password change is forced on first login):"
        echo ""
        echo -e "    ${YELLOW}user:     admin${NC}"
        echo -e "    ${YELLOW}password: bknSafe.initialPassword in ${CONFIG_YAML_PATH}${NC}"
        echo ""
        echo "  New users created without an explicit password start with this same"
        echo "  initial password (also returned once in the create response)."
    fi
    echo ""
    echo "============================================"
}

# 已退役的 Helm release：合并进别的服务、或整体下线，因此不再出现在版本 manifest 里。
#
# install 循环只装 manifest 里声明的 release，不会主动清除“已不在清单、但集群里还
# 留着”的旧 release。升级现有环境时，这类旧 release 的 pod 与 Ingress 会滞留，其中
# Ingress 尤其危险：若旧 Ingress 与新承接方声明了同一条 host+path，nginx 按 Ingress
# 的 creationTimestamp“最老者胜”裁决，而 helm upgrade 只 patch 不重建、保住新承接方
# 的年龄，于是升级后侥幸落到新服务；但一旦新承接方被 helm uninstall 后重装（时间戳
# 重置），年龄反转，流量会静默回退到旧 release 的 pod。
#
# 因此升级时按本清单主动退役。每加入一项，等于声明“这个 release 已被别处接管/下线，
# 见到就清掉”。仅清点名的 release，绝不做“删掉所有不在 manifest 里的 release”式的
# 通用 prune —— 那样任何 manifest 笔误都会误删。
#
# 格式：每行一个 "<release>|<原因，含关联 issue/PR>"。
_OPENBKN_RETIRED_RELEASES=(
    "capabilities-lab|合并进 operator-integration（#324/#350）；旧 Ingress 与 agent-operator-integration 的 /api/capabilities-lab/v1 同 path"
)

# 判断某个 Helm release 是否存在（任意状态：deployed/failed/pending 皆算）。
# 与 is_helm_installed 不同——后者只认 deployed；退役需要把处于任何状态的残留都清掉。
_openbkn_release_exists() {
    local release="$1"
    local ns="$2"
    helm status "${release}" -n "${ns}" >/dev/null 2>&1
}

# Decide whether the bkn-safe initial password should be shown in the install
# summary. Only a fresh install should reveal it; upgrades/retries stay quiet
# even if config.yaml still carries bknSafe.initialPassword.
_openbkn_should_show_bkn_safe_initial_password() {
    local release_existed_before_install="$1"
    local initial_password="$2"
    [[ "${release_existed_before_install}" != "true" && -n "${initial_password}" ]]
}

# 逐条退役 _OPENBKN_RETIRED_RELEASES 中仍存在的 release。
# 幂等：不存在则跳过。失败只告警不中断——退役失败不应让整个 install/upgrade 挂掉。
# 由 install_openbkn 在装完全部在册 release 之后调用，确保承接方已就绪、无服务空窗。
_openbkn_uninstall_retired_releases() {
    local namespace="$1"
    local entry release_name reason
    for entry in "${_OPENBKN_RETIRED_RELEASES[@]}"; do
        release_name="${entry%%|*}"
        reason="${entry#*|}"
        if _openbkn_release_exists "${release_name}" "${namespace}"; then
            log_warn "Retiring release '${release_name}' (${reason})"
            local helm_err
            if helm_err=$(helm uninstall "${release_name}" -n "${namespace}" 2>&1); then
                log_info "✓ ${release_name} retired"
            else
                log_warn "⚠ ${release_name} retire failed, manual cleanup may be needed: ${helm_err}"
            fi
        fi
    done
}

# Uninstall BKN Foundry services
uninstall_openbkn() {
    log_info "Uninstalling BKN Foundry services..."

    local namespace
    namespace="$(_openbkn_resolve_target_namespace)"
    log_info "Helm target namespace: ${namespace}"

    local -a release_names=()
    bkn_mapfile_compat release_names _openbkn_release_names_or_installed "${namespace}"
    for ((i=${#release_names[@]}-1; i>=0; i--)); do
        local release_name="${release_names[$i]}"
        log_info "Uninstalling ${release_name}..."
        local helm_err
        if helm_err=$(helm uninstall "${release_name}" -n "${namespace}" 2>&1); then
            log_info "✓ ${release_name} uninstalled"
        else
            # Do not confuse "wrong namespace / no Helm metadata" with a silent no-op:
            log_warn "⚠ ${release_name} uninstall skipped: ${helm_err}"
        fi
    done

    # Clean up sandbox session pods created at runtime by sandbox-control-plane.
    # These pods are scheduled via K8s API and are not owned by any Helm release,
    # so `helm uninstall` cannot reclaim them.
    log_warn "Deleting sandbox session pods (label: sandbox-type=execution)"
    kubectl delete pod -n "${namespace}" -l sandbox-type=execution --ignore-not-found >/dev/null 2>&1 || true

    log_info "Deleting leftover bkn-foundry Jobs in ${namespace} (e.g. data-migrator / chart hooks)"
    bkn_delete_jobs_name_match_ere_in_ns "${namespace}" 'migrator|data-migrator'

    log_info "BKN Foundry services uninstallation completed."
}

# Runtime delivery data belongs to its provider. The community installer only
# knows the generic values, key-generation and rendered-configuration contract.
_openbkn_runtime_cleanup() {
    if [[ -n "${_OPENBKN_COMMERCIAL_DIR:-}" ]]; then
        rm -rf "${_OPENBKN_COMMERCIAL_DIR}"
        _OPENBKN_COMMERCIAL_DIR=""
    fi
    if [[ -n "${_OPENBKN_RUNTIME_DIR:-}" ]]; then
        rm -rf "${_OPENBKN_RUNTIME_DIR}"
        _OPENBKN_RUNTIME_DIR=""
    fi
}

_openbkn_has_runtime_values() {
    [[ -n "${_OPENBKN_RUNTIME_DIR:-}" && -f "${_OPENBKN_RUNTIME_DIR}/$1.values.json" ]]
}

_openbkn_prepare_runtime_profile() {
    local namespace="$1" version chart_version
    shift
    local release
    local -a chart_versions=()
    for release in "$@"; do
        chart_version="$(_openbkn_resolve_release_version "${release}")" || return 1
        chart_versions+=(--chart-version "${release}=${chart_version}")
    done
    _OPENBKN_RUNTIME_DIR="$(mktemp -d)" || return 1
    chmod 700 "${_OPENBKN_RUNTIME_DIR}"
    version="$(_manifest_strip_quotes "$(_manifest_read_top_level_field "${CORE_VERSION_MANIFEST_FILE}" version)")"
    local -a commercial_args=()
    [[ -z "${CORE_COMMERCIAL_MANIFEST:-}" ]] || commercial_args+=(--commercial)
    python3 "${SCRIPT_DIR}/scripts/lib/runtime_profile.py" prepare \
        --state "${_OPENBKN_RUNTIME_DIR}" --namespace "${namespace}" \
        --profile "${CORE_RUNTIME_PROFILE:-}" --version "${version}" --releases "$@" \
        "${chart_versions[@]}" "${commercial_args[@]}" --latest-branch "${CORE_LATEST_SELECTED_BRANCH}" --image-tag "${CORE_IMAGE_TAG}"
}

# Compile only explicitly requested commercial deliveries; existing entry points stay unchanged.
_openbkn_prepare_commercial_manifest() {
    if [[ -z "${CORE_COMMERCIAL_MANIFEST:-}" ]]; then
        [[ -z "${CORE_COMMERCIAL_VALUES:-}" ]] || { log_error '--commercial-values requires --commercial-manifest'; return 1; }
        return 0
    fi
    if [[ "${OFFLINE_MODE:-false}" != true || -n "${CORE_RUNTIME_PROFILE:-}" || -n "${CORE_IMAGE_TAG:-}" ]]; then
        log_error 'Commercial installation requires its selected image registry and locked manifest; do not combine --runtime-profile or --image-tag.'
        return 1
    fi
    local latest=false chart_name chart_version
    [[ "${CORE_USE_LATEST_MANIFEST:-false}" != true && "${HELM_CHART_VERSION:-}" != dev ]] || latest=true
    if [[ "${latest}" != true && ( -z "${CORE_LOCAL_CHARTS_DIR:-}" || ! -d "${CORE_LOCAL_CHARTS_DIR}" ) ]]; then
        log_error 'Commercial offline installation requires --charts_dir=<existing directory>.'
        return 1
    fi
    _OPENBKN_COMMERCIAL_DIR="$(mktemp -d)" || return 1
    if [[ "${CORE_USE_LATEST_MANIFEST:-false}" == true || "${HELM_CHART_VERSION:-}" == dev ]]; then
        local -a latest_template=()
        if [[ -n "${CORE_VERSION_MANIFEST_FILE:-}" ]]; then
            latest_template=(--community-template "${CORE_VERSION_MANIFEST_FILE}")
        fi
        log_info 'Commercial --latest: resolving Chart and image versions for the current branch.'
        python3 "${SCRIPT_DIR}/scripts/lib/commercial_latest.py" --repo "${SCRIPT_DIR}" \
            --manifest "${CORE_COMMERCIAL_MANIFEST}" --out "${_OPENBKN_COMMERCIAL_DIR}" \
            --registry "${OFFLINE_REGISTRY}" "${latest_template[@]}" || return 1
        CORE_COMMERCIAL_MANIFEST="${_OPENBKN_COMMERCIAL_DIR}/commercial/commercial-manifest.json"
        CORE_VERSION_MANIFEST_FILE="${_OPENBKN_COMMERCIAL_DIR}/community.yaml"
        CORE_USE_LATEST_MANIFEST=false
        [[ "${HELM_CHART_VERSION:-}" != dev ]] || HELM_CHART_VERSION=""
        CORE_LATEST_SELECTED_BRANCH=""
    fi
    if [[ ! -f "${CORE_VERSION_MANIFEST_FILE:-}" ]]; then
        log_error 'Commercial installation requires an existing --version_file, or --latest.'
        return 1
    fi
    CORE_LOCAL_CHARTS_DIR="$(_openbkn_download_charts_dir)" || return 1
    # Validate the delivery before downloading; only absent locked Charts may fall back.
    python3 "${SCRIPT_DIR}/scripts/lib/commercial_manifest.py" \
        --manifest "${CORE_COMMERCIAL_MANIFEST}" --community "${CORE_VERSION_MANIFEST_FILE}" \
        --charts "${CORE_LOCAL_CHARTS_DIR}" --registry "${OFFLINE_REGISTRY}" \
        --values "${CORE_COMMERCIAL_VALUES:-}" --out "${_OPENBKN_COMMERCIAL_DIR}" \
        --missing-charts "${_OPENBKN_COMMERCIAL_DIR}/missing-charts.tsv" || return 1
    if [[ -s "${_OPENBKN_COMMERCIAL_DIR}/missing-charts.tsv" ]]; then
        if [[ "${latest}" != true ]]; then
            log_error "Commercial offline installation is missing locked Charts in ${CORE_LOCAL_CHARTS_DIR}:"
            while IFS=$'\t' read -r chart_name chart_version; do
                log_error "  ${chart_name}-${chart_version}.tgz"
            done < "${_OPENBKN_COMMERCIAL_DIR}/missing-charts.tsv"
            log_error 'Prepare matching delivery manifests and Chart packages; remote downloads require --latest (testing only).'
            return 1
        fi
        log_info "Local commercial/platform Charts are missing; downloading locked versions from the official/configured Chart source."
        ensure_helm_available || return 1
        parse_manifest_source "${CORE_VERSION_MANIFEST_FILE}"
        ensure_chart_source "${HELM_CHART_REPO_NAME:-openbkn}" "${HELM_CHART_REPO_URL:-https://openbkn-ai.github.io/helm-repo/}" || return 1
        while IFS=$'\t' read -r chart_name chart_version; do
            if ! download_chart_to_cache "${CORE_LOCAL_CHARTS_DIR}" "${HELM_CHART_REPO_NAME:-openbkn}" "${chart_name}" "${chart_version}" false; then
                log_error "Cannot download ${chart_name} ${chart_version}; provide this exact Chart in --charts_dir or check Chart source access."
                return 1
            fi
        done < "${_OPENBKN_COMMERCIAL_DIR}/missing-charts.tsv"
    fi
    python3 "${SCRIPT_DIR}/scripts/lib/commercial_manifest.py" \
        --manifest "${CORE_COMMERCIAL_MANIFEST}" --community "${CORE_VERSION_MANIFEST_FILE}" \
        --charts "${CORE_LOCAL_CHARTS_DIR}" --registry "${OFFLINE_REGISTRY}" \
        --values "${CORE_COMMERCIAL_VALUES:-}" --out "${_OPENBKN_COMMERCIAL_DIR}" || return 1
    if [[ -f "${_OPENBKN_COMMERCIAL_DIR}/registry-auth.json" ]]; then
        python3 - "${_OPENBKN_COMMERCIAL_DIR}/runtime.json" <<'PYCODE'
import json, sys
path = sys.argv[1]
with open(path) as stream:
    profile = json.load(stream)
profile['commercialPullSecret'] = 'openbkn-commercial-pull'
with open(path, 'w') as stream:
    json.dump(profile, stream)
PYCODE
    fi
    CORE_VERSION_MANIFEST_FILE="${_OPENBKN_COMMERCIAL_DIR}/platform.yaml"
    CORE_RUNTIME_PROFILE="${_OPENBKN_COMMERCIAL_DIR}/runtime.json"
}
