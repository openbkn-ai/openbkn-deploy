#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
source "$root/scripts/lib/common.sh"
source "$root/scripts/services/openbkn.sh"
CORE_VERSION_MANIFEST_FILE="$root/scripts/bkn-foundry.template.yaml"
MANIFEST_SOURCE_TYPE=oci
MANIFEST_SOURCE_REGISTRY=oci://ghcr.io/openbkn-ai/charts
pin=$(manifest_commerce_admin_digest "$CORE_VERSION_MANIFEST_FILE")
[[ -n "$pin" ]]
unset OPENBKN_COMMERCE_ADMIN_DIGEST OPENBKN_COMMERCE_ADMIN_ENABLED
helm() {
    if [[ "$1" == get ]]; then
        echo '{"commerceAdmin":{"enabled":true},"sampleDatabase":{"existingSecret":"shared"},"image":{"registry":"test/ai"},"password":"private"}'
        return
    fi
    echo "$*"
    cat
    return "${helm_status:-0}"
}
out=$(_openbkn_install_commerce demo 0.3.1)
[[ "$out" == *"upgrade --install bkn-commerce-admin $MANIFEST_SOURCE_REGISTRY/bkn-commerce-admin -n demo --version 0.3.1"* ]]
[[ "$out" == *"image.digest=$pin"* && "$out" == *shared* && "$out" != *private* ]]
[[ -z "$(OFFLINE_MODE=true _openbkn_install_commerce demo 0.3.1)" ]]
[[ -z "$(OPENBKN_COMMERCE_ADMIN_ENABLED=false _openbkn_install_commerce demo 0.3.1)" ]]
[[ -z "$(CORE_VERSION_MANIFEST_FILE='' _openbkn_install_commerce demo 0.3.1)" ]]
archive="/local charts/bkn-commerce-admin-0.3.1.tgz"
MARIADB_IMAGE=test/ai/mariadb:11
_openbkn_sample_gateway_base_url() { echo "http://gateway"; }
for offline in true false; do
    OFFLINE_MODE=$offline
    _openbkn_release_extra_sets bkn-sample-studio demo "$archive"
    [[ " ${CORE_RELEASE_EXTRA_SETS[*]} " == *" commerceAdmin.enabled=true "* ]]
    out=$(_openbkn_install_commerce demo "" "$archive")
    [[ "$out" == *"upgrade --install bkn-commerce-admin $archive -n demo"* ]]
    [[ "$out" == *"image.digest=$pin"* && "$out" == *"test/ai"* && "$out" != *"--version"* && "$out" != *oci://* ]]
    _openbkn_release_extra_sets bkn-sample-studio demo ""
    [[ " ${CORE_RELEASE_EXTRA_SETS[*]} " != *" commerceAdmin.enabled=true "* ]]
done
OFFLINE_MODE=false
out=$(CORE_VERSION_MANIFEST_FILE='' _openbkn_install_commerce demo "" "$archive")
[[ "$out" == *"$archive"* && "$out" != *"image.digest="* ]]
[[ -z "$(OPENBKN_COMMERCE_ADMIN_ENABLED=false _openbkn_install_commerce demo "" "$archive")" ]]
helm_status=1
if _openbkn_install_commerce demo 0.3.1 >/dev/null; then exit 1; fi
echo "Optional commerce release tests passed"
