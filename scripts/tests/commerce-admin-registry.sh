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
helm_status=1
if _openbkn_install_commerce demo 0.3.1 >/dev/null; then exit 1; fi
echo "Optional commerce release tests passed"
