#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$SCRIPT_DIR/scripts/services/opensearch_index_template.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
OPENSEARCH_NAMESPACE=resource
OPENSEARCH_CLUSTER_NAME=opensearch-cluster
OPENSEARCH_NODE_GROUP=master
OPENSEARCH_SINGLE_NODE=true
test_image=registry.openbkn.ai:5000/openbkn-ai/opensearch:3.10.1
log_info() { :; }
log_error() { echo "$*" >&2; }
kubectl() { [[ "$1" != get ]] || printf '%s' "$test_image"; }
_opensearch_index_template_request() {
    case "$1 $2" in
        'GET /') printf '{"version":{"number":"3.10.1"}}' ;;
        'GET /_index_template') cat "$work/templates.json" ;;
        'PUT /_index_template/openbkn-vega') cat >"$work/body.json"; printf '{"acknowledged":true}' ;;
        *) return 1 ;;
    esac
}
printf '{"index_templates":[]}' >"$work/templates.json"
ensure_opensearch_vega_index_template
[[ -s "$work/body.json" ]]
grep -q '"auto_expand_replicas":"0-1"' "$work/body.json"
grep -q '"number_of_replicas":"0"' "$work/body.json"
# OpenSearch normalizes flat request settings under settings.index.
printf '{"index_templates":[{"name":"openbkn-vega","index_template":{"index_patterns":["vega-dataset-*","vega-build-*"],"priority":100,"_meta":{"managed_by":"openbkn-deploy"},"template":{"settings":{"index":{"number_of_shards":"1","number_of_replicas":"0","auto_expand_replicas":"0-1"}}}}}]}' >"$work/templates.json"
rm "$work/body.json"
ensure_opensearch_vega_index_template
[[ ! -e "$work/body.json" ]]
# A matching operator template of equal/higher priority must stop before PUT.
printf '{"index_templates":[{"name":"operator","index_template":{"index_patterns":["vega-*"],"priority":100}}]}' >"$work/templates.json"
if ensure_opensearch_vega_index_template 2>"$work/error"; then exit 1; fi
grep -q 'operator.*overlaps Vega' "$work/error"
[[ ! -e "$work/body.json" ]]
printf '{"index_templates":[{"name":"openbkn-vega","index_template":{"index_patterns":["vega-*"],"priority":100}}]}' >"$work/templates.json"
if ensure_opensearch_vega_index_template 2>"$work/error"; then exit 1; fi
grep -q 'operator-managed' "$work/error"
# Old versions and external/custom image repositories are not modified.
test_image=registry.openbkn.ai:5000/openbkn-ai/opensearch:2.19.4
ensure_opensearch_vega_index_template
test_image=example.com/custom/opensearch:3.10.1
ensure_opensearch_vega_index_template
[[ ! -e "$work/body.json" ]]
# API failure must propagate without writing any template.
test_image=registry.openbkn.ai:5000/openbkn-ai/opensearch:3.10.1
_opensearch_index_template_request() { return 1; }
if ensure_opensearch_vega_index_template; then exit 1; fi
[[ ! -e "$work/body.json" ]]
echo 'PASS: OpenSearch Vega index template'
