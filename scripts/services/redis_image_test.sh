#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/redis.sh"
REDIS_IMAGE_TAG=1.11.2-20261016132300.sha81d5752
REDIS_AUTO_PATCH_ACL=false
log_info() { :; }
log_error() { :; }
calls=0
kubectl() { printf '%s' "$current_image"; }
helm() {
    calls=$((calls + 1))
    [[ "$*" == "upgrade redis chart.tgz -n resource --reuse-values --set-string image.redis.tag=$REDIS_IMAGE_TAG --atomic --wait --timeout=600s" ]]
}
current_image=swr.cn-east-3.myhuaweicloud.com/openbkn-ai/redis:old
_redis_upgrade_image_if_needed resource chart.tgz
[[ $calls == 1 ]]
current_image="swr.cn-east-3.myhuaweicloud.com/openbkn-ai/redis:$REDIS_IMAGE_TAG"
_redis_upgrade_image_if_needed resource chart.tgz
[[ $calls == 1 ]]
current_image=
if _redis_upgrade_image_if_needed resource chart.tgz; then
    echo 'FAIL: missing live image accepted' >&2; exit 1
fi
[[ $calls == 1 ]]

source "$(dirname "${BASH_SOURCE[0]}")/../lib/infra_offline_images.sh"
OFFLINE_REGISTRY=registry.openbkn.ai:5000
for source_registry in swr.cn-east-3.myhuaweicloud.com registry.openbkn.ai:5000; do
    image="$(_infra_offline_image "$source_registry/openbkn-ai/redis:old")"
    [[ "$(_redis_target_image "$image")" == "$OFFLINE_REGISTRY/openbkn-ai/redis:$REDIS_IMAGE_TAG" ]]
done
[[ "$(_redis_target_image "$OFFLINE_REGISTRY/openbkn-ai/redis@sha256:abcd")" == "$OFFLINE_REGISTRY/openbkn-ai/redis:$REDIS_IMAGE_TAG" ]]
exporter="$OFFLINE_REGISTRY/openbkn-ai/public/oliver006/redis_exporter:v1.77.0"
[[ "$(_infra_offline_image "$exporter")" == "$exporter" ]]
echo 'Redis image upgrade tests passed.'
