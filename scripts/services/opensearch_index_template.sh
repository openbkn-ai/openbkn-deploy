# Deployment-owned Vega defaults. Helm parses JSON; no jq or YAML library is needed.
_opensearch_index_template_request() {
    local method="$1" path="$2"
    kubectl exec -i -n "$OPENSEARCH_NAMESPACE" \
        "statefulset/${OPENSEARCH_CLUSTER_NAME}-${OPENSEARCH_NODE_GROUP}" -c opensearch -- \
        bash -ec '
            args=(--fail --silent --show-error --connect-timeout 5 --max-time 60)
            protocol=https
            config="${OPENSEARCH_PATH_CONF:-/usr/share/opensearch/config}/opensearch.yml"
            if [[ "${DISABLE_SECURITY_PLUGIN:-false}" == true ]] ||
                grep -Eq "^[[:space:]]*plugins.security.disabled:[[:space:]]*true([[:space:]]|$)" "$config"; then
                protocol=http
            else
                args+=(--insecure --user "admin:${OPENSEARCH_INITIAL_ADMIN_PASSWORD:?Missing OpenSearch admin password}")
            fi
            case "$1" in PUT|POST) args+=(-H "Content-Type: application/json" --data-binary @-);; esac
            curl "${args[@]}" -X "$1" "$protocol://127.0.0.1:9200$2"
        ' bash "$method" "$path"
}

ensure_opensearch_vega_index_template() (
    [[ "${OPENSEARCH_VEGA_TEMPLATE_ENABLED:-true}" == true && "${OPENSEARCH_SINGLE_NODE}" == true ]] || return 0
    local image dir
    image="$(kubectl get statefulset "${OPENSEARCH_CLUSTER_NAME}-${OPENSEARCH_NODE_GROUP}" -n "$OPENSEARCH_NAMESPACE" \
        -o jsonpath='{.spec.template.spec.containers[?(@.name=="opensearch")].image}')" || return 1
    # Only the bundled image is deployment-managed. External clusters are not contacted.
    [[ "$image" == */openbkn-ai/opensearch:3.* ]] || return 0
    [[ "${OPENSEARCH_VEGA_TEMPLATE_SHARDS:-1}" =~ ^[1-9][0-9]*$ && "${OPENSEARCH_VEGA_TEMPLATE_PRIORITY:-100}" =~ ^[0-9]+$ ]] || {
        log_error 'Vega template shards must be positive and priority must be nonnegative integers.'; return 1;
    }
    kubectl rollout status statefulset "${OPENSEARCH_CLUSTER_NAME}-${OPENSEARCH_NODE_GROUP}" -n "$OPENSEARCH_NAMESPACE" --timeout=900s || return 1
    umask 077
    dir="$(mktemp -d)" || return 1
    trap 'rm -rf -- "$dir"' EXIT
    _opensearch_index_template_request GET / >"$dir/version.json" || return 1
    _opensearch_index_template_request GET /_index_template >"$dir/templates.json" || return 1
    helm template "$SCRIPT_DIR/conf/opensearch-index-template" -f "$dir/version.json" -f "$dir/templates.json" \
        --set "shards=${OPENSEARCH_VEGA_TEMPLATE_SHARDS:-1}" \
        --set "priority=${OPENSEARCH_VEGA_TEMPLATE_PRIORITY:-100}" >"$dir/plan" || return 1
    if grep -q '^# unchanged\|^# skip-version' "$dir/plan"; then
        log_info 'OpenSearch Vega template unchanged or version not eligible; skipping.'
        return 0
    fi
    sed -n '/^{/p' "$dir/plan" >"$dir/body.json"
    [[ -s "$dir/body.json" ]] || { log_error 'Empty Vega index template plan.'; return 1; }
    _opensearch_index_template_request PUT /_index_template/openbkn-vega <"$dir/body.json" >"$dir/result.json" || return 1
    log_info 'OpenSearch Vega index template configured: auto replicas 0-1; existing indexes retained.'
)
