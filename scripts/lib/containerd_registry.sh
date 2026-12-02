#!/usr/bin/env bash
# Copyright openbkn.ai
# Licensed under the OpenBKN License. See LICENSE-OPENBKN.txt in the project root.

# Set an empty CRI registry config_path, preserving an existing custom path.
configure_containerd_registry_path() {
    local config="$1" plugin tmp directory
    if grep -q 'io\.containerd\.cri\.v1\.images' "$config"; then
        plugin='io.containerd.cri.v1.images'
    else
        plugin='io.containerd.grpc.v1.cri'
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
