#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "${SCRIPT_DIR}/scripts/lib/common.sh"
source "${SCRIPT_DIR}/scripts/services/opensearch.sh"
ensure_opensearch_vega_index_template() { :; }

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

log_info() { :; }
log_warn() { :; }
log_error() { :; }

reset_env() {
    OPENSEARCH_IMAGE=""
    OPENSEARCH_IMAGE_REGISTRY=""
    OPENSEARCH_IMAGE_REPOSITORY="opensearch"
    OPENSEARCH_IMAGE_TAG="3.10.1-20261208151029.sha4f6be45"
    OPENSEARCH_INIT_IMAGE=""
    OPENSEARCH_INIT_IMAGE_REPOSITORY="busybox"
    OPENSEARCH_INIT_IMAGE_TAG="1.36.1"
    OPENSEARCH_RELEASE_NAME="opensearch"
    OPENSEARCH_NAMESPACE="resource"
    OPENSEARCH_CLUSTER_NAME="opensearch-cluster"
    OPENSEARCH_NODE_GROUP="master"
    OPENSEARCH_CHART_TGZ="${SCRIPT_DIR}/charts/opensearch-2.36.0.tgz"
    OPENSEARCH_CHART_VERSION="2.36.0"
    OPENSEARCH_HELM_ATOMIC="false"
    CORE_IMAGE_REGISTRY=""
    CONFIG_YAML_PATH="/dev/null"
    OFFLINE_MODE="false"
    OFFLINE_REGISTRY="registry.openbkn.ai:5000"
    HELM_REPO_OPENSEARCH="https://opensearch-project.github.io/helm-charts/"
    KUBECTL_SET_IMAGE_CALL=""
    HELM_CALL=""
    ROLLOUT_CALL=""
}

kubectl() {
    if [[ "$1" == "get" && "$2" == "statefulset" ]]; then
        printf '%s' "${CURRENT_IMAGE}"
    elif [[ "$1" == "set" && "$2" == "image" && "$3" == "statefulset" ]]; then
        KUBECTL_SET_IMAGE_CALL="$*"
    elif [[ "$1" == "rollout" && "$2" == "status" ]]; then
        ROLLOUT_CALL="$*"
    fi
}

helm() {
    HELM_CALL="$*"
}

reset_env
CURRENT_IMAGE="swr.cn-east-3.myhuaweicloud.com/openbkn-ai/opensearchproject/opensearch:2.19.4"
_opensearch_upgrade_legacy_image
[[ "${HELM_CALL}" == *"upgrade opensearch ${OPENSEARCH_CHART_TGZ}"* ]] || fail "legacy image must run helm upgrade"
[[ "${HELM_CALL}" == *"--reuse-values"* ]] || fail "upgrade must preserve existing values"
[[ "${HELM_CALL}" == *"--set image.repository=swr.cn-east-3.myhuaweicloud.com/openbkn-ai/opensearch"* ]] || fail "upgrade must set platform repository"
[[ "${HELM_CALL}" == *"--set image.tag=3.10.1-20261208151029.sha4f6be45"* ]] || fail "upgrade must set platform tag"
[[ "${HELM_CALL}" == *"--wait --timeout=900s"* ]] || fail "upgrade must wait for helm readiness"
[[ "${ROLLOUT_CALL}" == *"rollout status statefulset opensearch-cluster-master"* ]] || fail "upgrade must verify StatefulSet rollout"

reset_env
CURRENT_IMAGE="swr.cn-east-3.myhuaweicloud.com/openbkn-ai/opensearch:2.19.4-main.20260818163046.shaaeb5d56"
OPENSEARCH_HELM_ATOMIC=true
_opensearch_upgrade_legacy_image
[[ "${HELM_CALL}" == *"--set image.tag=3.10.1-20261208151029.sha4f6be45"* ]] || fail "platform image must be upgraded"
[[ "${HELM_CALL}" != *"--atomic"* ]] || fail "cross-version upgrade must not use automatic rollback"

reset_env
OFFLINE_MODE=true
CURRENT_IMAGE="${OFFLINE_REGISTRY}/openbkn-ai/opensearch:2.19.4-main.20260818163046.shaaeb5d56"
_opensearch_upgrade_legacy_image
[[ "${HELM_CALL}" == *"upgrade opensearch ${OPENSEARCH_CHART_TGZ}"* ]] || fail "offline upgrade must use the local chart"
[[ "${HELM_CALL}" == *"--set image.repository=${OFFLINE_REGISTRY}/openbkn-ai/opensearch"* ]] || fail "offline upgrade must use the offline repository"
[[ "${HELM_CALL}" == *"--set image.tag=${OPENSEARCH_IMAGE_TAG}"* ]] || fail "offline upgrade must use the synced tag"

reset_env
CURRENT_IMAGE="swr.cn-east-3.myhuaweicloud.com/openbkn-ai/opensearch:3.10.1-20261208151029.sha4f6be45"
_opensearch_upgrade_legacy_image
[[ -z "${HELM_CALL}" ]] || fail "target image must not be upgraded again"
[[ -n "${ROLLOUT_CALL}" ]] || fail "target image must still wait for readiness"

reset_env
CURRENT_IMAGE="ghcr.io/acme/opensearch:2.19.4"
OPENSEARCH_IMAGE="ghcr.io/acme/opensearch:2.19.4"
_opensearch_upgrade_legacy_image
[[ -z "${HELM_CALL}" ]] || fail "explicit image must not be overwritten"

reset_env
CURRENT_IMAGE="ghcr.io/other/opensearch:2.19.4-main.custom"
_opensearch_upgrade_legacy_image
[[ -z "${HELM_CALL}" ]] || fail "unmanaged image must not be overwritten"

reset_env
CURRENT_IMAGE="swr.cn-east-3.myhuaweicloud.com/openbkn-ai/opensearch:2.19.4-main.20260818163046.shaaeb5d56"
helm() { HELM_CALL="$*"; return 1; }
if _opensearch_upgrade_legacy_image; then fail "failed Helm upgrade must propagate"; fi

reset_env
CURRENT_IMAGE="swr.cn-east-3.myhuaweicloud.com/openbkn-ai/opensearch:2.19.4-main.20260818163046.shaaeb5d56"
helm() { HELM_CALL="$*"; }
is_helm_installed() { return 0; }
bkn_helm_release_has_resource_limits() { return 1; }
OPENSEARCH_SNAPSHOT_ENABLED=false
install_opensearch
[[ "${HELM_CALL}" == *"--set image.tag=3.10.1-20261208151029.sha4f6be45"* ]] || fail "install must upgrade existing platform image"

reset_env
CURRENT_IMAGE=""
if install_opensearch; then fail "install must fail when the StatefulSet returns no image"; fi
[[ -z "${HELM_CALL}" ]] || fail "install must not change the Helm release when the image is unknown"

reset_env
CURRENT_IMAGE="swr.cn-east-3.myhuaweicloud.com/openbkn-ai/opensearch:2.19.4-main.20260818163046.shaaeb5d56"
helm() { return 1; }
if install_opensearch; then fail "install must propagate image upgrade failure"; fi

reset_env
CURRENT_IMAGE="swr.cn-east-3.myhuaweicloud.com/openbkn-ai/opensearch:3.10.1-20261208151029.sha4f6be45"
kubectl() {
    if [[ "$1" == get ]]; then
        printf '%s' "${CURRENT_IMAGE}"
    else
        return 1
    fi
}
if _opensearch_upgrade_legacy_image; then fail "target image readiness failure must propagate"; fi

reset_env
kubectl() { return 1; }
if install_opensearch; then fail "install must propagate a failed StatefulSet image lookup"; fi

reset_env
is_helm_installed() { return 1; }
kubectl() { printf '%s\n' 'statefulset.apps/opensearch-cluster-master'; }
if install_opensearch; then fail "existing StatefulSet with failed Helm release must not be reinstalled"; fi

reset_env
kubectl() {
    [[ "$*" == *'--ignore-not-found -o name'* ]] || fail "unexpected Kubernetes call: $*"
    return 1
}
config_yaml_dep_field() { fail "failed StatefulSet lookup must stop before fresh-install setup"; }
bkn_helm_uninstall_if_not_deployed() { fail "failed StatefulSet lookup must not uninstall the release"; }
if install_opensearch; then fail "failed StatefulSet existence check must stop installation"; fi

echo "PASS: OpenSearch image upgrade"
