#!/usr/bin/env bash
# Copyright openbkn.ai
# Licensed under the OpenBKN License. See LICENSE-OPENBKN.txt in the project root.

# Data belongs to the infrastructure installation, never to an application release.
# Intentionally no uninstall: application removal must not remove object storage.
install_minio() (
    set -euo pipefail
    local ns="${MINIO_NAMESPACE:-${CORE_NAMESPACE:-${NAMESPACE:-openbkn}}}" snapshot work image storage_class
    work="$(mktemp -d)" || exit 1
    chmod 700 "${work}" || exit 1
    trap 'rm -rf "${work}"' EXIT
    local existing_namespace
    existing_namespace="$(kubectl get namespace "${ns}" --ignore-not-found -o name)" || exit 1
    if [[ -z "${existing_namespace}" ]]; then
        kubectl create namespace "${ns}" >/dev/null || exit 1
    fi
    # A failed API/RBAC query must never be interpreted as an empty cluster.
    kubectl get deployment,statefulset,service,pvc,secret -n "${ns}" -o json >"${work}/existing.json" || exit 1
    snapshot="$(python3 - "${work}/existing.json" <<'PY'
import json, sys
items = json.load(open(sys.argv[1]))['items']
service = next((x for x in items if x['kind'] == 'Service' and x['metadata']['name'] == 'minio'), None)
if service:
    print('reuse')
else:
    for obj in items:
        name = obj['metadata']['name']
        if name not in ('minio', 'openbkn-minio-auth'):
            continue
        if obj['metadata'].get('labels', {}).get('app.kubernetes.io/managed-by') != 'openbkn-deploy':
            sys.exit('MinIO resource exists without its Service; inspect ownership before retrying')
    print('install')
PY
    )" || exit 1
    if [[ "${snapshot}" == reuse ]]; then
        log_info "Reusing existing MinIO; retaining its owner, credentials and volumes."
        # Check ready Service backends, including installations owned by Sandbox.
        kubectl wait -n "${ns}" --for=jsonpath='{.subsets[0].addresses[0].ip}' endpoints/minio --timeout="${MINIO_READY_TIMEOUT:-300s}" || exit 1
        return
    fi
    storage_class="${MINIO_STORAGE_CLASS:-${STORAGE_STORAGE_CLASS_NAME:-}}"
    if [[ -z "${storage_class}" ]]; then
        storage_class="$(kubectl get storageclass -o json | python3 -c 'import json,sys; print(next((x["metadata"]["name"] for x in json.load(sys.stdin)["items"] if x["metadata"].get("annotations",{}).get("storageclass.kubernetes.io/is-default-class")=="true"), ""))')"
    fi
    if [[ -z "${storage_class}" ]]; then
        log_error "MinIO requires a default StorageClass or MINIO_STORAGE_CLASS; prepare persistent storage first."
        return 1
    fi
    image="${MINIO_IMAGE:-$(compose_image_ref "$(resolve_openbkn_image_registry "${MINIO_IMAGE_REGISTRY:-}")" minio "${MINIO_IMAGE_TAG:-RELEASE.2025-09-07T16-13-09Z}")}"
    # Render privately; credentials are never command arguments or terminal output.
    MINIO_RENDER_NAMESPACE="${ns}" MINIO_RENDER_IMAGE="${image}" MINIO_RENDER_CLASS="${storage_class}" \
        python3 - "${work}/existing.json" >"${work}/resources.json" <<'PY' || exit 1
import base64, json, os, secrets, sys
ns, image, storage = (os.environ[k] for k in ('MINIO_RENDER_NAMESPACE', 'MINIO_RENDER_IMAGE', 'MINIO_RENDER_CLASS'))
old = {(x['kind'], x['metadata']['name']): x for x in json.load(open(sys.argv[1]))['items']}
labels = {'app.kubernetes.io/managed-by': 'openbkn-deploy', 'component': 'minio'}
def obj(kind, name, **fields):
    return dict(apiVersion='apps/v1' if kind == 'Deployment' else 'v1', kind=kind,
                metadata=dict(name=name, namespace=ns, labels=labels), **fields)
items = []
secret = old.get(('Secret', 'openbkn-minio-auth'))
if secret:
    for key in ('MINIO_ROOT_USER', 'MINIO_ROOT_PASSWORD'):
        if not base64.b64decode(secret.get('data', {}).get(key, ''), validate=True):
            sys.exit('Existing MinIO credentials are incomplete; refusing to rotate them')
else:
    if ('PersistentVolumeClaim', 'minio') in old or ('Deployment', 'minio') in old:
        sys.exit('Existing MinIO storage has no credential Secret; restore the original Secret before retrying')
    items.append(obj('Secret', 'openbkn-minio-auth', type='Opaque', stringData={
        'MINIO_ROOT_USER': os.environ.get('MINIO_ROOT_USER') or 'openbkn',
        'MINIO_ROOT_PASSWORD': os.environ.get('MINIO_ROOT_PASSWORD') or secrets.token_urlsafe(32)}))
if ('PersistentVolumeClaim', 'minio') not in old:
    items.append(obj('PersistentVolumeClaim', 'minio', spec=dict(accessModes=['ReadWriteOnce'],
        storageClassName=storage, resources={'requests': {'storage': os.environ.get('MINIO_STORAGE_SIZE', '10Gi')}})))
container = dict(name='minio', image=image, args=['server', '/data', '--console-address', ':9001'],
    envFrom=[{'secretRef': {'name': 'openbkn-minio-auth'}}],
    ports=[{'name': 'api', 'containerPort': 9000}, {'name': 'console', 'containerPort': 9001}],
    volumeMounts=[{'name': 'data', 'mountPath': '/data'}],
    readinessProbe={'httpGet': {'path': '/minio/health/ready', 'port': 'api'}, 'initialDelaySeconds': 5},
    livenessProbe={'httpGet': {'path': '/minio/health/live', 'port': 'api'}, 'initialDelaySeconds': 30},
    resources={'requests': {'cpu': os.environ.get('MINIO_REQUEST_CPU', '100m'),
                            'memory': os.environ.get('MINIO_REQUEST_MEMORY', '128Mi')}})
pod = dict(containers=[container], volumes=[{'name': 'data', 'persistentVolumeClaim': {'claimName': 'minio'}}])
if os.environ.get('MINIO_IMAGE_PULL_SECRET'):
    pod['imagePullSecrets'] = [{'name': os.environ['MINIO_IMAGE_PULL_SECRET']}]
items.append(obj('Deployment', 'minio', spec=dict(replicas=1, strategy={'type': 'Recreate'},
    selector={'matchLabels': labels}, template={'metadata': {'labels': labels}, 'spec': pod})))
items.append(obj('Service', 'minio', spec=dict(type='ClusterIP', selector=labels,
    ports=[dict(name='api', port=9000, targetPort='api'), dict(name='console', port=9001, targetPort='console')])) )
items = [x for x in items if (x['kind'], x['metadata']['name']) not in old]
json.dump({'apiVersion': 'v1', 'kind': 'List', 'items': items}, sys.stdout)
PY
    # Create-only preserves existing objects and avoids storing credentials in
    # kubectl's last-applied annotation. A concurrent creation fails safely.
    kubectl create -f "${work}/resources.json" >/dev/null || exit 1
    kubectl rollout status deployment/minio -n "${ns}" --timeout="${MINIO_READY_TIMEOUT:-300s}" || exit 1
    log_info "MinIO ready in ${ns}; persistent data and credentials are retained on repeat installation."
)
