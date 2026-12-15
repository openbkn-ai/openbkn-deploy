#!/usr/bin/env bash
# Copyright openbkn.ai
# Licensed under the OpenBKN License. See LICENSE-OPENBKN.txt in the project root.

# The service can be active before the CRI plugin finishes initialization.
wait_for_containerd_cri() {
    local attempt
    for ((attempt=0; attempt<15; attempt++)); do
        if crictl --timeout=2s info >/dev/null 2>&1; then
            return 0
        fi
        if (( attempt < 14 )); then sleep 2; fi
    done
    log_error 'Containerd CRI did not become ready after 15 attempts.'
    return 1
}

# Set an empty CRI registry config_path, preserving an existing custom path.
configure_containerd_registry_path() {
    local config="$1" plugin tmp directory
    if grep -q 'io\.containerd\.cri\.v1\.images' "$config"; then
        plugin='io.containerd.cri.v1.images'
    else
        plugin='io.containerd.grpc.v1.cri'
    fi
    if [[ "$(_containerd_registry_style "$config" "$plugin")" != hosts ]]; then
        log_error "Cannot enable config_path in ${config} with legacy registry mirror or TLS settings. Use the existing registry configuration or migrate it to hosts.toml."
        return 1
    fi
    tmp="$(mktemp "${config}.XXXXXX")" || return 1
    if ! awk -v plugin="$plugin" '
        BEGIN { section = 0; found = 0; field = 0; path = "/etc/containerd/certs.d" }
        /^[[:space:]]*\[/ {
            if (section && !field) print "  config_path = \"" path "\""
            section = 0
            line = $0
            gsub(/[\047\042]/, "", line)
            gsub(/[[:space:]]/, "", line)
            if (line == "[plugins." plugin ".registry]") { section = 1; found = 1 }
        }
        section && /^[[:space:]]*config_path[[:space:]]*=/ {
            field = 1
            value = $0
            sub(/^[^=]*=[[:space:]]*/, "", value)
            sub(/[[:space:]]*#.*/, "", value)
            gsub(/^[\047\042]|[\047\042][[:space:]]*$/, "", value)
            if (value == "") { print "  config_path = \"" path "\""; next }
            path = value
        }
        { print }
        END {
            if (section && !field) print "  config_path = \"" path "\""
            if (!found) { print ""; print "[plugins.\"" plugin "\".registry]"; print "  config_path = \"" path "\"" }
            print path > (outfile)
        }
    ' outfile="${tmp}.path" "$config" > "$tmp"; then
        rm -f "$tmp" "${tmp}.path"; return 1
    fi
    directory="$(cat "${tmp}.path")" || { rm -f "$tmp" "${tmp}.path"; return 1; }
    if ! cmp -s "$tmp" "$config"; then
        cat "$tmp" > "$config" || { rm -f "$tmp" "${tmp}.path"; return 1; }
    fi
    rm -f "$tmp" "${tmp}.path"
    printf '%s\n' "$directory"
}

_containerd_registry_style() {
    local reject_tls=0
    if [[ "$2" == io.containerd.grpc.v1.cri ]]; then
        reject_tls=1
    fi
    awk -v registry="[plugins.$2.registry" -v reject_tls="$reject_tls" '
        /^[[:space:]]*\[/ {
            section=$0; sub(/#.*/, "", section); gsub(/[[:space:]]/, "", section)
            # Keep a quoted registry hostname separate from its TLS or auth subtable.
            sub(/\.registry\.configs\."[^"]+"/, ".registry.configs.HOST", section)
            sub(/\.registry\.configs\.\047[^\047]+\047/, ".registry.configs.HOST", section)
            gsub(/[\047\042]/, "", section)
            if (index(section, registry ".mirrors.") == 1) mirrors=1
            if (index(section, registry ".configs.") == 1 && section ~ /\.tls\]$/) tls=1
        }
        section == registry "]" && /^[[:space:]]*config_path[[:space:]]*=/ {
            value=$0; sub(/^[^=]*=/, "", value); sub(/#.*/, "", value)
            gsub(/[\047\042[:space:]]/, "", value); if (value != "") path=1
        }
        section == registry "]" && /^[[:space:]]*mirrors[[:space:]]*=[[:space:]]*\{/ {
            value=$0; sub(/^[^=]*=/, "", value); sub(/#.*/, "", value)
            gsub(/[{}[:space:]]/, "", value); if (value != "") mirrors=1
        }
        section == registry ".mirrors]" && /^[[:space:]]*[^#[:space:]].*=/ { mirrors=1 }
        ((section == registry "]" && /^[[:space:]]*configs[[:space:]]*=/) ||
         section == registry ".configs]" ||
         index(section, registry ".configs.") == 1) && /(^|[,{])[[:space:]]*["\047]?tls["\047]?[[:space:]]*=/ {
            tls=1
        }
        END {
            if (mirrors || tls) {
                if (!path) { print "legacy"; exit }
                if (mirrors || reject_tls) { print "mixed"; exit }
            }
            print "hosts"
        }
    ' "$1"
}

# Configure only the requested offline registry. Existing mirror and hosts
# settings are retained. Containerd rejects mirrors combined with config_path.
configure_offline_containerd_registry() (
    local config="$1" registry="$2" scheme="${3:-http}" plugin path legacy staged backup hosts_dir hosts_file created_hosts=false
    [[ "$registry" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*(:[0-9]+)?$ ]] || { log_error 'Invalid offline registry'; return 1; }
    [[ "$scheme" == http || "$scheme" == https ]] || { log_error 'Invalid offline registry scheme'; return 1; }
    [[ -s "$config" ]] || { log_error "Missing containerd config: $config"; return 1; }
    if grep -q 'io\.containerd\.cri\.v1\.images' "$config"; then
        plugin='io.containerd.cri.v1.images'
    else
        plugin='io.containerd.grpc.v1.cri'
    fi
    legacy=$(_containerd_registry_style "$config" "$plugin") || return 1
    if [[ "$legacy" == mixed ]]; then
        log_error "Containerd registry in ${config} mixes config_path with incompatible mirror or TLS settings; migrate those settings before retrying."
        return 1
    fi
    if [[ "$legacy" == legacy ]]; then
        if grep -Fq "[plugins.\"${plugin}\".registry.mirrors.\"${registry}\"]" "$config"; then
            log_info "Existing containerd mirror for $registry retained."
            return 0
        fi
        staged=$(mktemp) || return 1
        cp -p "$config" "$staged" || return 1
        printf '\n[plugins."%s".registry.mirrors."%s"]\n  endpoint = ["%s://%s"]\n' "$plugin" "$registry" "$scheme" "$registry" >> "$staged" || return 1
    else
        staged=$(mktemp) || return 1
        cp -p "$config" "$staged" || return 1
        path=$(configure_containerd_registry_path "$staged") || return 1
        hosts_dir="${path%%:*}/$registry"
        hosts_file="$hosts_dir/hosts.toml"
        mkdir -p "$hosts_dir" || return 1
        if [[ ! -f "$hosts_file" ]]; then
            if ( set -o noclobber; printf 'server = "%s://%s"\n[host."%s://%s"]\n  capabilities = ["pull", "resolve"]\n' "$scheme" "$registry" "$scheme" "$registry" > "$hosts_file" ); then
                created_hosts=true
            else
                log_error "Cannot create $hosts_file"; return 1
            fi
        fi
    fi
    if cmp -s "$config" "$staged"; then
        rm -f "$staged"
        return 0
    fi
    backup=$(mktemp) || return 1
    cp -p "$config" "$backup" || return 1
    if ! { cat "$staged" > "$config" && systemctl restart containerd && wait_for_containerd_cri; }; then
        log_error 'Containerd registry configuration failed; restoring previous configuration.'
        cat "$backup" > "$config" && systemctl restart containerd && wait_for_containerd_cri || log_error "Restore containerd configuration from $backup"
        if [[ "$created_hosts" == true ]]; then rm -f "$hosts_file"; fi
        rm -f "$staged"
        return 1
    fi
    rm -f "$staged" "$backup"
    log_info "Containerd registry configured for $registry."
)
