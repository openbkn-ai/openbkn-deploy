#!/usr/bin/env bash
# Copyright openbkn.ai
# Licensed under the OpenBKN License. See LICENSE-OPENBKN.txt in the project root.
# Cluster-free regressions for the in-app notification wiring: where bkn-notify
# sits in the product composition, which releases get BKN_NOTIFY_URL, the
# community default that turns Context Loader's permission-request links off,
# and same-version reconciliation of both.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "${root}/scripts/lib/common.sh"
source "${root}/scripts/services/openbkn.sh"
case_dir="$(mktemp -d)"
trap 'rm -rf "${case_dir}"' EXIT
config_yaml_dep_field() { :; }
_bkn_safe_instance_id() { printf 001234; }
log_info() { :; }
log_warn() { :; }
fail() { echo "FAIL: $*" >&2; exit 1; }

CONFIG_YAML_PATH="${case_dir}/config.yaml"
printf 'bknSafe:\n  initialPassword: initial-test-only\n' >"${CONFIG_YAML_PATH}"
CORE_SET_VALUES=()
HELM_CHART_VERSION=""
template="${root}/scripts/bkn-foundry.template.yaml"
release_030="${root}/release-manifests/0.3.0/openbkn.yaml"
release_022="${root}/release-manifests/0.2.2/openbkn.yaml"
url_set='bknNotify.url=http://bkn-notify:8080'
disabled_set='permissionRequest.disabled=true'

# Extra values for one release, one per line, as "--set …" / "--set-string …".
extra_sets() {
    _openbkn_release_extra_sets "$1" openbkn
    local item
    for item in "${CORE_RELEASE_EXTRA_SETS[@]-}"; do [[ -z "${item}" ]] || printf -- '--set %s\n' "${item}"; done
    for item in "${CORE_RELEASE_EXTRA_SET_STRINGS[@]-}"; do [[ -z "${item}" ]] || printf -- '--set-string %s\n' "${item}"; done
}
has() { grep -qxF -- "$2" <<<"$1"; }

# 1. Composition: in the template and in the 0.3.0 release, bkn-notify follows
#    the migrator that creates its tables and precedes every release that
#    publishes to it.
position() { grep -nxF -- "$1" <<<"${names}" | cut -d: -f1; }
for manifest in "${template}" "${release_030}"; do
    CORE_VERSION_MANIFEST_FILE="${manifest}"
    names="$(_openbkn_release_names)"
    [[ -n "$(position bkn-notify)" ]] || fail "${manifest} does not install bkn-notify"
    [[ "$(position core-data-migrator)" -lt "$(position bkn-notify)" ]] || fail "bkn-notify installs before core-data-migrator in ${manifest}"
    for publisher in "${_OPENBKN_NOTIFY_PUBLISHERS[@]}"; do
        [[ -n "$(position "${publisher}")" ]] || fail "${manifest} lacks publisher ${publisher}"
        [[ "$(position bkn-notify)" -lt "$(position "${publisher}")" ]] || fail "${publisher} installs before bkn-notify in ${manifest}"
    done
    [[ "$(get_release_manifest_release_stage "${manifest}" bkn-foundry "" bkn-notify)" == main ]] || fail "bkn-notify is not a main-stage release in ${manifest}"
done
CORE_VERSION_MANIFEST_FILE="${template}"

# 2. With bkn-notify in the manifest, exactly the publishers get its address,
#    and only agent-retrieval gets the community permission-request default.
for release in bkn-safe vega-backend agent-retrieval; do
    sets="$(extra_sets "${release}")"
    has "${sets}" "--set-string ${url_set}" || fail "${release} lacks ${url_set}"
done
for release in core-data-migrator bkn-notify bkn-backend bkn-agent bkn-studio bkn-sample-studio; do
    sets="$(extra_sets "${release}")"
    if grep -q 'bknNotify' <<<"${sets}"; then fail "${release} is not a publisher but got bknNotify"; fi
done
for release in bkn-safe vega-backend bkn-backend bkn-agent; do
    sets="$(extra_sets "${release}")"
    if grep -q 'permissionRequest' <<<"${sets}"; then fail "${release} got permissionRequest"; fi
done
has "$(extra_sets agent-retrieval)" "--set ${disabled_set}" || fail 'agent-retrieval lacks the community default'

# 3. A manifest without bkn-notify (0.2.2) gives no address: nothing would
#    answer it. The permission-request default does not depend on bkn-notify.
CORE_VERSION_MANIFEST_FILE="${release_022}"
_openbkn_release_names | grep -qxF bkn-notify && fail '0.2.2 manifest unexpectedly installs bkn-notify'
for release in bkn-safe vega-backend agent-retrieval; do
    sets="$(extra_sets "${release}")"
    if grep -q 'bknNotify' <<<"${sets}"; then fail "${release} got bknNotify without bkn-notify installed"; fi
done
has "$(extra_sets agent-retrieval)" "--set ${disabled_set}" || fail 'agent-retrieval lacks the default under 0.2.2'
CORE_VERSION_MANIFEST_FILE="${template}"

# 4. A custom address keeps its punctuation through Helm strvals.
OPENBKN_NOTIFY_URL='http://notify.example:8080/a,b'
has "$(extra_sets vega-backend)" '--set-string bknNotify.url=http://notify.example:8080/a\,b' || fail 'custom address not escaped'
OPENBKN_NOTIFY_URL='http://bkn-notify:8080'

# 5. config.yaml and provider runtime values choose for themselves.
printf 'permissionRequest:\n  disabled: false\n' >>"${CONFIG_YAML_PATH}"
if grep -q permissionRequest <<<"$(extra_sets agent-retrieval)"; then fail 'overrode config.yaml permissionRequest.disabled'; fi
printf 'bknSafe:\n  initialPassword: initial-test-only\n' >"${CONFIG_YAML_PATH}"
_OPENBKN_RUNTIME_DIR="${case_dir}/runtime"
mkdir -p "${_OPENBKN_RUNTIME_DIR}"
printf '{"licenseHub":{"url":"http://hub"}}' >"${_OPENBKN_RUNTIME_DIR}/agent-retrieval.values.json"
has "$(extra_sets agent-retrieval)" "--set ${disabled_set}" || fail 'runtime values without the key suppressed the default'
printf '{"permissionRequest":{"disabled":false}}' >"${_OPENBKN_RUNTIME_DIR}/agent-retrieval.values.json"
if grep -q permissionRequest <<<"$(extra_sets agent-retrieval)"; then fail 'overrode the runtime profile permissionRequest.disabled'; fi
rm -rf "${_OPENBKN_RUNTIME_DIR}"
_OPENBKN_RUNTIME_DIR=""

# 6. Same Chart version: reconcile when the installed values differ, skip when
#    they match (operator --set included), keep skipping when values cannot be read.
should_skip_upgrade_same_chart_version() { return 0; }
HELM_EXIT=0
INSTALLED='{}'
helm() {
    [[ "$1 $2" == 'get values' ]] || fail "unexpected helm call: $*"
    [[ "${HELM_EXIT}" == 0 ]] || return "${HELM_EXIT}"
    printf '%s' "${INSTALLED}"
}
skips() { _openbkn_should_skip_upgrade "$1" openbkn "$1" 0.3.1; }
INSTALLED='{"bknNotify":{"url":""}}'
if skips vega-backend; then fail 'vega-backend without an address was skipped'; fi
INSTALLED='{"bknNotify":{"url":"http://bkn-notify:8080"}}'
skips vega-backend || fail 'wired vega-backend was upgraded again'
INSTALLED='{"bknNotify":{"url":"http://bkn-notify:8080"},"permissionRequest":{"disabled":false}}'
_openbkn_notify_profile_matches agent-retrieval openbkn && fail 'agent-retrieval with request links on was not reconciled'
INSTALLED='{"bknNotify":{"url":"http://bkn-notify:8080"},"permissionRequest":{"disabled":true}}'
_openbkn_notify_profile_matches agent-retrieval openbkn || fail 'wired agent-retrieval was not recognised'
CORE_SET_VALUES=('permissionRequest.disabled=false' 'bknNotify.url=http://custom:9000')
INSTALLED='{"bknNotify":{"url":"http://custom:9000"},"permissionRequest":{"disabled":false}}'
_openbkn_notify_profile_matches agent-retrieval openbkn || fail 'explicit operator overrides caused a rollout'
CORE_SET_VALUES=()
for HELM_EXIT in 1 0; do
    INSTALLED='{not-json'
    skips vega-backend || fail "unreadable values (helm exit ${HELM_EXIT}) changed the skip decision"
done
CORE_VERSION_MANIFEST_FILE="${release_022}"
INSTALLED='{}'
skips vega-backend || fail 'vega-backend was reconciled under a manifest without bkn-notify'

echo 'openbkn_notify_test: PASS (composition order, publisher addresses, community default, explicit choices, same-version reconciliation)'
