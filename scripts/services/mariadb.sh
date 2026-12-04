
is_bitnami_mariadb_image() {
    local image="$1"
    [[ "${image}" == *"/bitnami/mariadb:"* || "${image}" == "bitnami/mariadb:"* ]]
}

# Update RDS type to internal in config.yaml after MariaDB installation
update_rds_type_to_internal() {
    local config_file="${CONFIG_YAML_PATH}"
    
    if [[ ! -f "${config_file}" ]]; then
        log_warn "Config file not found: ${config_file}"
        return 1
    fi
    
    log_info "Updating RDS type to 'internal' in config.yaml..."
    
    # Update rds section's source_type from external to internal
    # Use a more flexible sed pattern that doesn't require end-of-line anchor
    # -i.bak (then rm) keeps this portable: BSD sed on macOS requires a suffix arg to -i.
    sed -i.bak '/^  rds:/,/^  [a-z]/s/source_type: external/source_type: internal/' "${config_file}" && rm -f "${config_file}.bak"
    
    # Verify the change
    if grep -A 10 "^  rds:" "${config_file}" | grep -q "source_type: internal"; then
        log_info "✓ RDS type successfully updated to 'internal'"
        return 0
    else
        log_warn "⚠ Failed to update RDS type to 'internal', trying alternative method..."
        # Fallback: use a simpler global replacement
        sed -i.bak 's/source_type: external/source_type: internal/g' "${config_file}" && rm -f "${config_file}.bak"
        if grep -q "source_type: internal" "${config_file}"; then
            log_info "✓ RDS type successfully updated to 'internal' (using fallback)"
            return 0
        else
            log_error "✗ Failed to update RDS type to 'internal'"
            return 1
        fi
    fi
}

# When values file used loopback RDS hosts (e.g. mac/kind samples), point depServices.rds at
# the in-cluster MariaDB Service so Helm hooks and pods resolve MySQL correctly.
sync_config_rds_for_in_cluster_mariadb() {
    local config_file="${CONFIG_YAML_PATH:-}"
    local ns="${MARIADB_NAMESPACE:-resource}"
    local svc_host="mariadb.${ns}.svc.cluster.local"

    [[ -f "${config_file}" ]] || return 0
    if ! grep -A40 '^  rds:' "${config_file}" | grep -E '^[[:space:]]*host(Read)?:' | grep -qE "127\.0\.0\.1|'127\.0\.0\.1'|localhost|'localhost'"; then
        return 0
    fi

    log_info "Updating ${config_file}: depServices.rds -> internal + ${svc_host} (replacing loopback placeholders)"
    update_rds_type_to_internal || true

    local tmp
    tmp="$(mktemp)"
    awk -v h="${svc_host}" '
        /^  rds:/ { inr=1 }
        inr && /^  [a-z]/ && $0 !~ /^  rds:/ { inr=0 }
        inr && /^    host:/ { print "    host: '\''" h "'\''"; next }
        inr && /^    hostRead:/ { print "    hostRead: '\''" h "'\''"; next }
        { print }
    ' "${config_file}" > "${tmp}"
    mv "${tmp}" "${config_file}"
}

_mariadb_resolve_image_defaults() {
    local image_registry
    image_registry="$(resolve_openbkn_image_registry "${MARIADB_IMAGE_REGISTRY:-}")"
    MARIADB_IMAGE_REGISTRY="${image_registry}"
    if [[ -z "${MARIADB_IMAGE}" ]]; then
        MARIADB_IMAGE="$(compose_image_ref "${image_registry}" "${MARIADB_IMAGE_REPOSITORY:-mariadb}" "${MARIADB_IMAGE_TAG}")"
    fi
}

# The example configs ship `REPLACE_ME` for every secret. Treat it as unset so a
# fresh MariaDB gets generated passwords (as Redis/Kafka/OpenSearch do). When
# MariaDB data already exists the placeholder may be the live password, so it is
# kept with a warning instead of being replaced by one the database never saw.
_mariadb_data_exists() {
    local ns="${MARIADB_NAMESPACE}"
    helm status mariadb -n "${ns}" >/dev/null 2>&1 && return 0
    kubectl -n "${ns}" get statefulset mariadb >/dev/null 2>&1 && return 0
    [[ -n "$(kubectl -n "${ns}" get pvc -l app.kubernetes.io/instance=mariadb -o name 2>/dev/null)" ]] && return 0
    kubectl -n "${ns}" get pvc data-mariadb-0 >/dev/null 2>&1
}

# Args: <rds field>. Prints the configured value, or nothing when it is unset.
_mariadb_config_secret() {
    local field="$1" value
    value="$(config_yaml_dep_field rds "${field}")"
    if [[ "${value}" == REPLACE_ME ]]; then
        if _mariadb_data_exists; then
            log_warn "depServices.rds.${field} is still the example placeholder and MariaDB data already exists; keeping it. Change this password." >&2
        else
            return 0
        fi
    fi
    printf '%s' "${value}"
}

# Test the current Secret against the running database before reusing it.
# A previous Helm upgrade may have corrupted the Secret while leaving SQL accounts intact.
_mariadb_load_verified_passwords() {
    local ns="${MARIADB_NAMESPACE}" pod secret user
    secret="$(kubectl -n "${ns}" get secret -l app.kubernetes.io/instance=mariadb,app=mariadb \
        -o jsonpath='{.items[0].metadata.name}')" || return 1
    pod="$(kubectl -n "${ns}" get pods -l app.kubernetes.io/instance=mariadb,app=mariadb \
        --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}')" || return 1
    if [[ -z "${secret}" || -z "${pod}" ]]; then
        log_error "Cannot verify MariaDB credentials: its Secret or running Pod is missing."
        return 1
    fi
    user="$(get_secret_b64_key "${ns}" "${secret}" mariadb-user)"
    # The marker prevents command substitution from stripping password newlines.
    MARIADB_ROOT_PASSWORD="$(get_secret_b64_key "${ns}" "${secret}" mariadb-root-password; printf '.')"
    MARIADB_ROOT_PASSWORD="${MARIADB_ROOT_PASSWORD%.}"
    MARIADB_PASSWORD="$(get_secret_b64_key "${ns}" "${secret}" mariadb-password; printf '.')"
    MARIADB_PASSWORD="${MARIADB_PASSWORD%.}"
    if [[ -z "${user}" || -z "${MARIADB_ROOT_PASSWORD}" || -z "${MARIADB_PASSWORD}" ]]; then
        log_error "Cannot verify MariaDB credentials: its Secret is incomplete."
        return 1
    fi
    if ! (
        set -o pipefail
        printf '%s\n%s\n' \
            "$(printf '%s' "${MARIADB_ROOT_PASSWORD}" | base64 | tr -d '\n')" \
            "$(printf '%s' "${MARIADB_PASSWORD}" | base64 | tr -d '\n')" |
            kubectl -n "${ns}" exec -i "${pod}" -c mariadb -- sh -ec '
                for account in root "$1"; do
                    IFS= read -r encoded
                    password=$(printf "%s" "$encoded" | base64 -d && printf ".")
                    MYSQL_PWD="${password%.}" mariadb --protocol=TCP -h 127.0.0.1 \
                        --user="$account" --connect-timeout=5 --execute="SELECT 1"
                done
            ' sh "${user}" >/dev/null 2>&1
    ); then
        log_error "MariaDB rejected a password in its Secret or is unreachable. Restore and verify the live credentials before running infra install."
        return 1
    fi
}

# --set-file preserves the password bytes as strings and passes only file paths to Helm.
_mariadb_helm_with_passwords() (
    local key="$1" password_dir
    shift
    umask 077
    password_dir="$(mktemp -d)" || return 1
    trap 'rm -f -- "${password_dir}/root" "${password_dir}/user"; rmdir -- "${password_dir}"' EXIT
    printf '%s' "${MARIADB_ROOT_PASSWORD}" >"${password_dir}/root" || return 1
    printf '%s' "${MARIADB_PASSWORD}" >"${password_dir}/user" || return 1
    "$@" --set-file "${key}.rootPassword=${password_dir}/root" --set-file "${key}.password=${password_dir}/user"
)

# Grant permissions to MariaDB user (always run for internal MariaDB)
grant_mariadb_user_permissions() {
    local ns="${MARIADB_NAMESPACE}"

    log_info "Granting permissions to MariaDB user '${MARIADB_USER}'..."

    # Find the correct pod name
    local pod_name
    pod_name=$(kubectl -n "${ns}" get pods -l app=mariadb -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)

    if [[ -z "${pod_name}" ]]; then
        log_warn "MariaDB Pod not found, skipping permission grant"
        return 1
    fi

    # Wait for MariaDB to be fully ready
    log_info "Waiting for MariaDB to be ready (Pod: ${pod_name})..."
    local max_attempts=15
    local attempt=0
    while [[ $attempt -lt $max_attempts ]]; do
        if kubectl -n "${ns}" exec "${pod_name}" -- mariadb-admin ping -h localhost -u root -p"${MARIADB_ROOT_PASSWORD}" &>/dev/null; then
            break
        fi
        ((attempt++))
        sleep 2
    done

    # Grant all privileges to the user
    local sql_commands="GRANT ALL PRIVILEGES ON *.* TO '${MARIADB_USER}'@'%' WITH GRANT OPTION;"
    sql_commands+=" FLUSH PRIVILEGES;"

    if echo "${sql_commands}" | kubectl -n "${ns}" exec -i "${pod_name}" -- mariadb -u root -p"${MARIADB_ROOT_PASSWORD}" 2>&1; then
        log_info "✓ Successfully granted all privileges to '${MARIADB_USER}'@'%'"
    else
        log_error "✗ Failed to grant privileges to '${MARIADB_USER}'@'%'"
        return 1
    fi
}

# Create additional databases and grant permissions to adp user
setup_mariadb_databases() {
    local ns="${MARIADB_NAMESPACE}"
    local mariadb_host="mariadb.${ns}.svc.cluster.local"
    local mariadb_port="3306"

    # Always grant user permissions first
    grant_mariadb_user_permissions

    # The data-migrator also creates these databases in current bundles. Keep
    # this idempotent fallback because MariaDB may be installed independently or
    # upgraded before the migrator hook runs.
    local isf_manifest core_manifest
    isf_manifest="${ISF_VERSION_MANIFEST_FILE:-$(resolve_embedded_release_manifest "isf" "${HELM_CHART_VERSION:-}")}"
    core_manifest="${CORE_VERSION_MANIFEST_FILE:-$(resolve_embedded_release_manifest "bkn-foundry" "${HELM_CHART_VERSION:-}")}"

    if [[ -f "${isf_manifest}" ]] && should_skip_db_init_for_manifest "${isf_manifest}"; then
        log_info "Identity service manifest ${isf_manifest} has pre-stage data-migrator; retaining idempotent database setup"
    fi

    if [[ -f "${core_manifest}" ]] && should_skip_db_init_for_manifest "${core_manifest}"; then
        log_info "Core manifest ${core_manifest} has pre-stage data-migrator; retaining idempotent database setup"
    fi

    log_info "Setting up additional databases and permissions..."

    # Find the correct pod name (could be mariadb-0 or mariadb-0 depending on chart)
    local pod_name
    pod_name=$(kubectl -n "${ns}" get pods -l app=mariadb -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)

    if [[ -z "${pod_name}" ]]; then
        log_warn "MariaDB Pod not found, skipping database setup"
        return 1
    fi

    # Wait for MariaDB to be fully ready
    log_info "Waiting for MariaDB to be ready (Pod: ${pod_name})..."
    local max_attempts=15
    local attempt=0
    while [[ $attempt -lt $max_attempts ]]; do
        if kubectl -n "${ns}" exec "${pod_name}" -- mariadb-admin ping -h localhost -u root -p"${MARIADB_ROOT_PASSWORD}" &>/dev/null; then
            break
        fi
        ((attempt++))
        sleep 2
    done

    # List of databases to create
    local databases=(
        "safe"
        "bkn_trace"
    )

    # Execute SQL commands to create databases
    log_info "Creating databases..."
    local sql_commands="CREATE DATABASE IF NOT EXISTS \`${MARIADB_DATABASE}\` CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;"
    for db in "${databases[@]}"; do
        sql_commands+=" CREATE DATABASE IF NOT EXISTS \`${db}\` CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;"
    done

    if echo "${sql_commands}" | kubectl -n "${ns}" exec -i "${pod_name}" -- mariadb -u root -p"${MARIADB_ROOT_PASSWORD}" 2>&1; then
        log_info "✓ Successfully created databases"
    else
        log_warn "⚠ Some databases may already exist or failed to create"
    fi

    log_info "MariaDB database setup completed"
}

# Install single-node MariaDB 11 using mariadb Helm chart
install_mariadb_helm() {
    log_info "Installing MariaDB (single-node) via mariadb Helm chart..."

    local ns="${MARIADB_NAMESPACE}"
    local fresh_install="true"
    local reuse_existing_values="false"

    if [[ "${BKN_INFRA_RECONCILE_MARIADB_CHART:-false}" == true ]]; then
        local release installed_chart release_status metadata existing_image image_tag offline_repo
        local -a upgrade_image_args=()
        if ! release="$(helm list -n "${ns}" --all --filter '^mariadb$' --no-headers)"; then
            log_error "Cannot check the installed MariaDB Chart in ${ns}."
            return 1
        fi
        if [[ -n "${release}" ]]; then
            # Helm's table places status and chart after the timestamp, which contains spaces.
            if ! read -r release_status installed_chart < <(awk -F '\t' '$1 ~ /^mariadb[[:space:]]*$/ {print $5, $6}' <<<"${release}") ||
                [[ "${release_status}" != deployed || -z "${installed_chart}" ]]; then
                log_error "MariaDB in ${ns} must be in deployed state before infra install can continue."
                return 1
            fi
            if [[ "${installed_chart}" == "mariadb-${MARIADB_CHART_VERSION}" ]]; then
                _mariadb_load_verified_passwords || return 1
                log_info "MariaDB already uses ${installed_chart}. Skipping Chart upgrade."
                return 0
            fi
            if [[ "${installed_chart}" != mariadb-1.0.0 || "${MARIADB_CHART_VERSION}" != 1.0.1 ]]; then
                log_error "Unsupported MariaDB Chart transition: ${installed_chart} to mariadb-${MARIADB_CHART_VERSION}."
                return 1
            fi
            if [[ ! -f "${MARIADB_CHART_TGZ}" ]] ||
                ! metadata="$(helm show chart "${MARIADB_CHART_TGZ}")" ||
                ! awk '$1 == "name:" && $2 == "mariadb" {name=1}
                       $1 == "version:" && $2 == "1.0.1" {version=1}
                       END {exit !(name && version)}' <<<"${metadata}"; then
                log_error "A local mariadb-1.0.1 Chart is required: ${MARIADB_CHART_TGZ}"
                return 1
            fi
            if [[ "${OFFLINE_MODE}" == true ]]; then
                offline_repo="${OFFLINE_REGISTRY}/openbkn-ai/mariadb"
                existing_image="$(kubectl get statefulset -n "${ns}" \
                    -l app.kubernetes.io/instance=mariadb \
                    -o 'jsonpath={range .items[*]}{.spec.template.spec.containers[?(@.name=="mariadb")].image}{"\n"}{end}')" || return 1
                image_tag="${existing_image##*:}"
                case "${existing_image%:*}" in
                    "${offline_repo}"|swr.cn-east-3.myhuaweicloud.com/openbkn-ai/mariadb|ghcr.io/openbkn-ai/mariadb) ;;
                    *)
                        log_error "Cannot map the existing MariaDB image to the offline registry; MariaDB was not upgraded."
                        return 1 ;;
                esac
                if [[ ! "${image_tag}" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$ ]]; then
                    log_error "Expected one tagged MariaDB image; MariaDB was not upgraded."
                    return 1
                fi
                if ! crictl pull "${offline_repo}:${image_tag}" >/dev/null; then
                    log_error "Cannot pull ${offline_repo}:${image_tag}; MariaDB was not upgraded."
                    return 1
                fi
                upgrade_image_args=(--set-string "image.repository=${offline_repo}" --set-string "image.tag=${image_tag}")
            fi
            _mariadb_load_verified_passwords || return 1
            log_info "Upgrading MariaDB Chart from 1.0.0 to 1.0.1; the MariaDB Pod will restart."
            _mariadb_helm_with_passwords mariadb.auth helm upgrade mariadb "${MARIADB_CHART_TGZ}" -n "${ns}" --reuse-values \
                --set-string "mariadb.config.maxAllowedPacket=${MARIADB_MAX_ALLOWED_PACKET}" \
                "${upgrade_image_args[@]}" \
                --atomic --wait --timeout=600s
            return $?
        fi
    fi

    # Check if MariaDB is already installed
    if helm status mariadb -n "${ns}" >/dev/null 2>&1; then
        local limit_status
        if bkn_helm_release_has_resource_limits mariadb "${ns}"; then
            log_info "MariaDB has resource limits. Reconciling chart values to remove them."
        else
            limit_status=$?
            if [[ "${limit_status}" == "1" ]]; then
                log_info "MariaDB is already installed without resource limits. Skipping upgrade."
                return 0
            fi
            log_error "Could not inspect MariaDB Helm manifest for resource limits; skipping upgrade."
            return 1
        fi
        fresh_install="false"
        reuse_existing_values="true"
    fi

    if [[ "${reuse_existing_values}" == "true" ]]; then
        _mariadb_load_verified_passwords || return 1
    else
        MARIADB_PASSWORD="$(_mariadb_config_secret password)"
        if [[ -z "${MARIADB_PASSWORD}" ]]; then
            MARIADB_PASSWORD="$(generate_random_password 10)"
            log_info "Generated random 10-character MariaDB password"
        fi
        MARIADB_ROOT_PASSWORD="$(_mariadb_config_secret root_password)"
        if [[ -z "${MARIADB_ROOT_PASSWORD}" ]]; then
            MARIADB_ROOT_PASSWORD="$(generate_random_password 10)"
            log_info "Generated random 10-character MariaDB root password"
        fi
    fi

    if [[ "${reuse_existing_values}" == "true" ]]; then
        local existing_user existing_db
        existing_user=$(config_yaml_dep_field rds user)
        existing_db=$(config_yaml_dep_field rds database)
        [[ -n "${existing_user}" ]] && MARIADB_USER="${existing_user}"
        [[ -n "${existing_db}" ]] && MARIADB_DATABASE="${existing_db}"
    fi

    _mariadb_resolve_image_defaults
    # Parse image registry/repository/tag from MARIADB_IMAGE
    local image_without_tag="${MARIADB_IMAGE%:*}"
    local image_tag="${MARIADB_IMAGE##*:}"
    local chart_ref="mariadb"
    local use_local_chart="false"
    if [[ -f "${MARIADB_CHART_TGZ}" ]]; then
        chart_ref="${MARIADB_CHART_TGZ}"
        use_local_chart="true"
        log_info "Using local MariaDB chart: ${chart_ref}"
    else
        log_info "Using remote MariaDB chart: ${chart_ref} (version ${MARIADB_CHART_VERSION})"
    fi

    kubectl create namespace "${ns}" 2>/dev/null || true

    local persistence_enabled="${MARIADB_PERSISTENCE_ENABLED}"
    if [[ "${persistence_enabled}" == "true" ]]; then
        if [[ -z "$(kubectl get storageclass --no-headers 2>/dev/null)" ]]; then
            log_warn "No StorageClass found. MariaDB PVC will stay Pending."
            if [[ "${AUTO_INSTALL_LOCALPV}" == "true" ]]; then
                install_localpv
            fi
            if [[ -z "$(kubectl get storageclass --no-headers 2>/dev/null)" ]]; then
                log_warn "Still no StorageClass found. Disabling MariaDB persistence to avoid Pending PVC."
                persistence_enabled="false"
            fi
        fi
    fi

    local -a helm_args
    helm_args=(
        upgrade --install mariadb "${chart_ref}"
        --namespace "${ns}"
        --set image.repository="${image_without_tag}"
        --set image.tag="${image_tag}"
        --set mariadb.auth.database="${MARIADB_DATABASE}"
        --set mariadb.auth.username="${MARIADB_USER}"
        --set mariadb.config.maxConnections="${MARIADB_MAX_CONNECTIONS}"
        --set mariadb.config.maxAllowedPacket="${MARIADB_MAX_ALLOWED_PACKET}"
        --set mariadb.persistence.enabled="${persistence_enabled}"
    )

    if [[ "${persistence_enabled}" == "true" ]]; then
        helm_args+=(--set mariadb.persistence.size="${MARIADB_STORAGE_SIZE}")
        if [[ -n "${MARIADB_STORAGE_CLASS}" ]]; then
            helm_args+=(--set mariadb.persistence.storageClassName="${MARIADB_STORAGE_CLASS}")
        fi
    fi

    # Requests remain configurable, but limits must stay unset.  Passing JSON
    # null is important on upgrades: Helm otherwise retains a limit from the
    # previous release values.
    if [[ -n "${MARIADB_MEMORY_REQUEST}" ]]; then
        helm_args+=(--set resources.requests.memory="${MARIADB_MEMORY_REQUEST}")
    fi
    if [[ -n "${MARIADB_CPU_REQUEST}" ]]; then
        helm_args+=(--set resources.requests.cpu="${MARIADB_CPU_REQUEST}")
    fi
    helm_args+=(--set-json "resources.limits=null")

    helm_args+=(--wait --timeout=600s)

    log_info "Installing MariaDB with values:"
    log_info "  Chart: ${chart_ref}"
    log_info "  Namespace: ${ns}"
    log_info "  Image: ${image_without_tag}:${image_tag}"
    log_info "  Max Connections: ${MARIADB_MAX_CONNECTIONS}"
    log_info "  Max Allowed Packet: ${MARIADB_MAX_ALLOWED_PACKET}"
    log_info "  Storage: ${persistence_enabled}"

    if [[ "${reuse_existing_values}" == "true" ]]; then
        _mariadb_helm_with_passwords mariadb.auth bkn_helm_upgrade_without_resource_limits mariadb "${ns}" "${helm_args[@]}" || return 1
    else
        _mariadb_helm_with_passwords mariadb.auth helm "${helm_args[@]}" || return 1
    fi

    # Wait for MariaDB Pod to be ready
    log_info "Waiting for MariaDB Pod to be ready..."
    kubectl wait --for=condition=ready pod -l "app.kubernetes.io/instance=mariadb" -n "${ns}" --timeout=300s 2>/dev/null || {
        log_warn "MariaDB Pod may not be ready yet"
    }

    log_info "MariaDB installed successfully"
    log_info "MariaDB connection info:"
    log_info "  Host: mariadb.${ns}.svc.cluster.local"
    log_info "  Port: 3306"
    log_info "  Database: ${MARIADB_DATABASE}"
    log_info "  Username: ${MARIADB_USER}"
    # Never print the passwords: install logs are kept and shared.
    log_info "  Passwords: depServices.rds.password / root_password in ${CONFIG_YAML_PATH} (and the MariaDB Secret in ${ns})"

    # Create additional databases and grant permissions
    setup_mariadb_databases

    sync_config_rds_for_in_cluster_mariadb

    if [[ "${fresh_install}" == "true" && "${AUTO_GENERATE_CONFIG}" == "true" ]]; then
        log_info "Updating conf/config.yaml after MariaDB fresh install..."
        generate_config_yaml
        # Update RDS type to internal since MariaDB is installed internally
        update_rds_type_to_internal
    fi
}

# Install single-node MariaDB 11 via manifest (official mariadb image)
install_mariadb_official() {
    log_info "Installing MariaDB (single-node) via manifest..."

    local ns="${MARIADB_NAMESPACE}"

    # MariaDB password handling
    local existing_pass=$(_mariadb_config_secret password)
    if [[ -n "${existing_pass}" ]]; then
        MARIADB_PASSWORD="${existing_pass}"
        log_info "Using existing MariaDB password from config.yaml"
    else
        MARIADB_PASSWORD=$(generate_random_password 10)
        log_info "Generated random 10-character MariaDB password"
    fi

    local existing_root_pass=$(_mariadb_config_secret root_password)
    if [[ -n "${existing_root_pass}" ]]; then
        MARIADB_ROOT_PASSWORD="${existing_root_pass}"
        log_info "Using existing MariaDB root password from config.yaml"
    else
        MARIADB_ROOT_PASSWORD=$(generate_random_password 10)
        log_info "Generated random 10-character MariaDB root password"
    fi

    if kubectl -n "${ns}" get statefulset mariadb >/dev/null 2>&1; then
        log_info "MariaDB is already installed (StatefulSet exists). Skipping installation."
        # Even if MariaDB is already installed, regenerate config.yaml if password is missing
        local existing_pass
        existing_pass=$(grep -A 20 "^  rds:" "${CONFIG_YAML_PATH}" 2>/dev/null | grep "password:" | head -1 | awk '{print $2}' | tr -d "'\"")
        if [[ -z "${existing_pass}" ]] && [[ "${AUTO_GENERATE_CONFIG}" == "true" ]]; then
            log_info "MariaDB password is missing in config.yaml, regenerating..."
            generate_config_yaml
            update_rds_type_to_internal
        fi
        return 0
    fi

    _mariadb_resolve_image_defaults

    # Create namespace if not exists
    kubectl create namespace "${ns}" 2>/dev/null || true

    local persistence_enabled="${MARIADB_PERSISTENCE_ENABLED}"
    if [[ "${persistence_enabled}" == "true" ]]; then
        if [[ -z "$(kubectl get storageclass --no-headers 2>/dev/null)" ]]; then
            log_warn "No StorageClass found. MariaDB PVC will stay Pending."
            if [[ "${AUTO_INSTALL_LOCALPV}" == "true" ]]; then
                install_localpv
            fi

            if [[ -z "$(kubectl get storageclass --no-headers 2>/dev/null)" ]]; then
                log_warn "Still no StorageClass found. Disabling MariaDB persistence to avoid Pending PVC."
                persistence_enabled="false"
            fi
        fi
    fi

    # Best-effort cleanup if a previous Bitnami release exists.
    helm uninstall mariadb -n "${ns}" 2>/dev/null || true
    kubectl -n "${ns}" delete statefulset mariadb 2>/dev/null || true
    kubectl -n "${ns}" delete svc mariadb mariadb-headless 2>/dev/null || true
    kubectl -n "${ns}" delete secret mariadb-auth 2>/dev/null || true

    cat <<EOF | kubectl apply -f -
apiVersion: v1
kind: Secret
metadata:
  name: mariadb-auth
  namespace: ${ns}
type: Opaque
stringData:
  mariadb-root-password: "${MARIADB_ROOT_PASSWORD}"
  mariadb-database: "${MARIADB_DATABASE}"
  mariadb-user: "${MARIADB_USER}"
  mariadb-password: "${MARIADB_PASSWORD}"
---
apiVersion: v1
kind: Service
metadata:
  name: mariadb
  namespace: ${ns}
  labels:
    app: mariadb
spec:
  type: ClusterIP
  selector:
    app: mariadb
  ports:
    - name: mysql
      port: 3306
      targetPort: 3306
---
apiVersion: v1
kind: Service
metadata:
  name: mariadb-headless
  namespace: ${ns}
  labels:
    app: mariadb
spec:
  clusterIP: None
  selector:
    app: mariadb
  ports:
    - name: mysql
      port: 3306
      targetPort: 3306
EOF

    if [[ "${persistence_enabled}" == "true" ]]; then
        local storage_class_yaml=""
        if [[ -n "${MARIADB_STORAGE_CLASS}" ]]; then
            storage_class_yaml="        storageClassName: \"${MARIADB_STORAGE_CLASS}\""
        fi

        cat <<EOF | kubectl apply -f -
apiVersion: apps/v1
kind: StatefulSet
metadata:
  name: mariadb
  namespace: ${ns}
spec:
  serviceName: mariadb-headless
  replicas: 1
  selector:
    matchLabels:
      app: mariadb
  template:
    metadata:
      labels:
        app: mariadb
    spec:
      containers:
        - name: mariadb
          image: ${MARIADB_IMAGE}
          imagePullPolicy: IfNotPresent
          ports:
            - name: mysql
              containerPort: 3306
          args:
            - --max-connections=${MARIADB_MAX_CONNECTIONS}
            - --max-allowed-packet=${MARIADB_MAX_ALLOWED_PACKET}
          env:
            - name: MARIADB_ROOT_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: mariadb-auth
                  key: mariadb-root-password
            - name: MARIADB_DATABASE
              valueFrom:
                secretKeyRef:
                  name: mariadb-auth
                  key: mariadb-database
            - name: MARIADB_USER
              valueFrom:
                secretKeyRef:
                  name: mariadb-auth
                  key: mariadb-user
            - name: MARIADB_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: mariadb-auth
                  key: mariadb-password
          volumeMounts:
            - name: data
              mountPath: /var/lib/mysql
          readinessProbe:
            tcpSocket:
              port: 3306
            initialDelaySeconds: 10
            periodSeconds: 5
          livenessProbe:
            tcpSocket:
              port: 3306
            initialDelaySeconds: 30
            periodSeconds: 10
          resources:
            requests:
              cpu: 250m
              memory: 256Mi
            limits:
              cpu: 375m
              memory: 384Mi
  volumeClaimTemplates:
    - metadata:
        name: data
      spec:
        accessModes:
          - ReadWriteOnce
        resources:
          requests:
            storage: ${MARIADB_STORAGE_SIZE}
${storage_class_yaml}
EOF
    else
        cat <<EOF | kubectl apply -f -
apiVersion: apps/v1
kind: StatefulSet
metadata:
  name: mariadb
  namespace: ${ns}
spec:
  serviceName: mariadb-headless
  replicas: 1
  selector:
    matchLabels:
      app: mariadb
  template:
    metadata:
      labels:
        app: mariadb
    spec:
      containers:
        - name: mariadb
          image: ${MARIADB_IMAGE}
          imagePullPolicy: IfNotPresent
          ports:
            - name: mysql
              containerPort: 3306
          args:
            - --max-connections=${MARIADB_MAX_CONNECTIONS}
            - --max-allowed-packet=${MARIADB_MAX_ALLOWED_PACKET}
          env:
            - name: MARIADB_ROOT_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: mariadb-auth
                  key: mariadb-root-password
            - name: MARIADB_DATABASE
              valueFrom:
                secretKeyRef:
                  name: mariadb-auth
                  key: mariadb-database
            - name: MARIADB_USER
              valueFrom:
                secretKeyRef:
                  name: mariadb-auth
                  key: mariadb-user
            - name: MARIADB_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: mariadb-auth
                  key: mariadb-password
          volumeMounts:
            - name: data
              mountPath: /var/lib/mysql
          readinessProbe:
            tcpSocket:
              port: 3306
            initialDelaySeconds: 10
            periodSeconds: 5
          livenessProbe:
            tcpSocket:
              port: 3306
            initialDelaySeconds: 30
            periodSeconds: 10
          resources:
            requests:
              cpu: 250m
              memory: 256Mi
            limits:
              cpu: 375m
              memory: 384Mi
      volumes:
        - name: data
          emptyDir: {}
EOF
    fi

    kubectl -n "${ns}" rollout status statefulset/mariadb --timeout=600s 2>/dev/null || true
    kubectl -n "${ns}" wait --for=condition=Ready pod/mariadb-0 --timeout=600s 2>/dev/null || true
    
    log_info "MariaDB installed successfully"
    log_info "MariaDB connection info:"
    log_info "  Host: mariadb.${ns}.svc.cluster.local"
    log_info "  Port: 3306"
    log_info "  Database: ${MARIADB_DATABASE}"
    log_info "  Username: ${MARIADB_USER}"
    # Never print the passwords: install logs are kept and shared.
    log_info "  Passwords: depServices.rds.password / root_password in ${CONFIG_YAML_PATH} (and the MariaDB Secret in ${ns})"

    # Create additional databases and grant permissions
    setup_mariadb_databases

    if [[ "${AUTO_GENERATE_CONFIG}" == "true" ]]; then
        log_info "Updating conf/config.yaml after MariaDB fresh install..."
        generate_config_yaml
        # Update RDS type to internal since MariaDB is installed internally
        update_rds_type_to_internal
    fi
}

# Install single-node MariaDB 11 using Bitnami chart (requires Bitnami image layout)
install_mariadb_bitnami() {
    log_info "Installing MariaDB (single-node) via Bitnami Helm chart..."

    local ns="${MARIADB_NAMESPACE}"
    local fresh_install="true"

    # Check if MariaDB is already installed
    if is_helm_installed "mariadb" "${ns}"; then
        fresh_install="false"
        log_info "MariaDB is already installed (Helm release exists). Skipping installation."
        # Even if MariaDB is already installed, regenerate config.yaml if password is missing
        local existing_pass
        existing_pass=$(grep -A 20 "^  rds:" "${CONFIG_YAML_PATH}" 2>/dev/null | grep "password:" | head -1 | awk '{print $2}' | tr -d "'\"")
        if [[ -z "${existing_pass}" ]] && [[ "${AUTO_GENERATE_CONFIG}" == "true" ]]; then
            log_info "MariaDB password is missing in config.yaml, regenerating..."
            generate_config_yaml
            update_rds_type_to_internal
        fi
        return 0
    fi

    # MariaDB password handling
    local existing_pass=$(_mariadb_config_secret password)
    if [[ -n "${existing_pass}" ]]; then
        MARIADB_PASSWORD="${existing_pass}"
        log_info "Using existing MariaDB password from config.yaml"
    else
        MARIADB_PASSWORD=$(generate_random_password 10)
        log_info "Generated random 10-character MariaDB password"
    fi

    local existing_root_pass=$(_mariadb_config_secret root_password)
    if [[ -n "${existing_root_pass}" ]]; then
        MARIADB_ROOT_PASSWORD="${existing_root_pass}"
        log_info "Using existing MariaDB root password from config.yaml"
    else
        MARIADB_ROOT_PASSWORD=$(generate_random_password 10)
        log_info "Generated random 10-character MariaDB root password"
    fi

    _mariadb_resolve_image_defaults

    # Parse image registry/repository/tag from MARIADB_IMAGE
    local image_without_tag="${MARIADB_IMAGE%:*}"
    local image_tag="${MARIADB_IMAGE##*:}"
    local image_registry="${image_without_tag%%/*}"
    local image_repo="${image_without_tag#*/}"

    local chart_ref="bitnami/mariadb"
    local use_local_chart="false"
    if [[ -f "${MARIADB_CHART_TGZ}" ]]; then
        chart_ref="${MARIADB_CHART_TGZ}"
        use_local_chart="true"
        log_info "Using local MariaDB chart: ${chart_ref}"
    else
        log_info "Using remote MariaDB chart: ${chart_ref} (version ${MARIADB_CHART_VERSION})"
    fi

    kubectl create namespace "${ns}" 2>/dev/null || true

    local persistence_enabled="${MARIADB_PERSISTENCE_ENABLED}"
    if [[ "${persistence_enabled}" == "true" ]]; then
        if [[ -z "$(kubectl get storageclass --no-headers 2>/dev/null)" ]]; then
            log_warn "No StorageClass found. MariaDB PVC will stay Pending."
            if [[ "${AUTO_INSTALL_LOCALPV}" == "true" ]]; then
                install_localpv
            fi
            if [[ -z "$(kubectl get storageclass --no-headers 2>/dev/null)" ]]; then
                log_warn "Still no StorageClass found. Disabling MariaDB persistence to avoid Pending PVC."
                persistence_enabled="false"
            fi
        fi
    fi

    if [[ "${use_local_chart}" != "true" ]]; then
        helm repo add --force-update bitnami "${HELM_REPO_BITNAMI}"
        helm repo update
    fi

    local -a helm_args
    helm_args=(
        upgrade --install mariadb "${chart_ref}"
        --namespace "${ns}"
        --set image.registry="${image_registry}"
        --set image.repository="${image_repo}"
        --set image.tag="${image_tag}"
        --set architecture=standalone
        --set auth.rootPassword="${MARIADB_ROOT_PASSWORD}"
        --set auth.database="${MARIADB_DATABASE}"
        --set auth.username="${MARIADB_USER}"
        --set auth.password="${MARIADB_PASSWORD}"
        --set primary.extraFlags="--max-connections=${MARIADB_MAX_CONNECTIONS} --max-allowed-packet=${MARIADB_MAX_ALLOWED_PACKET}"
        --wait --timeout=600s
    )

    if [[ "${use_local_chart}" != "true" ]]; then
        helm_args+=(--version "${MARIADB_CHART_VERSION}")
    fi

    if [[ "${persistence_enabled}" == "true" ]]; then
        helm_args+=(
            --set primary.persistence.enabled=true
            --set primary.persistence.size="${MARIADB_STORAGE_SIZE}"
        )
        if [[ -n "${MARIADB_STORAGE_CLASS}" ]]; then
            helm_args+=(--set primary.persistence.storageClass="${MARIADB_STORAGE_CLASS}")
        fi
    else
        helm_args+=(--set primary.persistence.enabled=false)
    fi

    helm "${helm_args[@]}"

    # Wait for MariaDB Pod to be ready
    log_info "Waiting for MariaDB Pod to be ready..."
    kubectl wait --for=condition=ready pod -l "app.kubernetes.io/instance=mariadb" -n "${ns}" --timeout=300s 2>/dev/null || {
        log_warn "MariaDB Pod may not be ready yet"
    }

    log_info "MariaDB installed successfully"
    log_info "MariaDB connection info:"
    log_info "  Host: mariadb.${ns}.svc.cluster.local"
    log_info "  Port: 3306"
    log_info "  Database: ${MARIADB_DATABASE}"
    log_info "  Username: ${MARIADB_USER}"
    # Never print the passwords: install logs are kept and shared.
    log_info "  Passwords: depServices.rds.password / root_password in ${CONFIG_YAML_PATH} (and the MariaDB Secret in ${ns})"

    # Create additional databases and grant permissions
    setup_mariadb_databases

    if [[ "${fresh_install}" == "true" && "${AUTO_GENERATE_CONFIG}" == "true" ]]; then
        log_info "Updating conf/config.yaml after MariaDB fresh install..."
        generate_config_yaml
        # Update RDS type to internal since MariaDB is installed internally
        update_rds_type_to_internal
    fi
}

install_mariadb() {
    _mariadb_resolve_image_defaults

    # Use mariadb Helm chart by default
    install_mariadb_helm
}

# Check if bkn-foundry (Core) services are installed before uninstalling MariaDB.
# Returns 0 (success) if NOT installed, 1 (error) if installed.
check_bkn_foundry_not_installed() {
    local namespace="${CORE_NAMESPACE:-openbkn}"
    
    # Check for core releases by looking for known release names
    # These are the main bkn-foundry services that depend on MariaDB
    local -a core_releases=(
        "bkn-backend"
        "ontology-query"
        "agent-retrieval"
        "bkn-safe"
        "vega-backend"
    )
    
    local found_releases=()
    for release in "${core_releases[@]}"; do
        if helm status "${release}" -n "${namespace}" >/dev/null 2>&1; then
            found_releases+=("${release}")
        fi
    done
    
    if [[ ${#found_releases[@]} -gt 0 ]]; then
        log_error "Cannot uninstall MariaDB: bkn-foundry services are still installed."
        log_error "Found installed releases in namespace '${namespace}':"
        for release in "${found_releases[@]}"; do
            log_error "  - ${release}"
        done
        log_error ""
        log_error "Please uninstall bkn-foundry first:"
        log_error "  bash deploy.sh foundry uninstall"
        log_error ""
        log_error "Or use --force to bypass this check (WARNING: will break bkn-foundry services):"
        log_error "  bash deploy.sh mariadb uninstall --force"
        return 1
    fi
    
    return 0
}

uninstall_mariadb() {
    local ns="${MARIADB_NAMESPACE}"
    local force="${MARIADB_UNINSTALL_FORCE:-false}"
    
    # Check if bkn-foundry is installed unless --force is specified
    if [[ "${force}" != "true" ]]; then
        if ! check_bkn_foundry_not_installed; then
            return 1
        fi
    else
        log_warn "Force mode enabled: skipping bkn-foundry check. This may break existing services!"
    fi
    
    log_info "Uninstalling MariaDB from namespace ${ns}..."

    # Use Helm to uninstall the release (automatically removes all managed resources)
    if helm status mariadb -n "${ns}" >/dev/null 2>&1; then
        log_info "Removing Helm release: mariadb"
        helm uninstall mariadb -n "${ns}"
        log_warn "Deleting MariaDB PVCs (data loss!)"
        kubectl delete pvc -n "${ns}" -l app.kubernetes.io/instance=mariadb 2>/dev/null || true
        kubectl delete pvc -n "${ns}" -l app.kubernetes.io/name=mariadb 2>/dev/null || true
        kubectl delete pvc -n "${ns}" data-mariadb-0 2>/dev/null || true
    else
        log_info "Helm release mariadb not found, skipping Helm uninstall"
    fi

    log_info "MariaDB uninstall done"
}
