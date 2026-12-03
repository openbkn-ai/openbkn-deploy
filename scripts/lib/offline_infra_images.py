# Copyright openbkn.ai
# Licensed under the OpenBKN License. See LICENSE-OPENBKN.txt in the project root.
"""Reconcile installer-owned infrastructure images without changing their versions."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time
import re

PREFIXES = ('swr.cn-east-3.myhuaweicloud.com/openbkn-ai', 'ghcr.io/openbkn-ai',
            'registry.aliyuncs.com/google_containers', 'registry.k8s.io')


def rewrite(value, registry):
    if isinstance(value, dict):
        return {k: rewrite(v, registry) for k, v in value.items()}
    if isinstance(value, list):
        return [rewrite(v, registry) for v in value]
    if isinstance(value, str):
        if value in ('swr.cn-east-3.myhuaweicloud.com', 'ghcr.io'):
            return registry
        for prefix in PREFIXES:
            suffix = '/openbkn-ai' if 'openbkn-ai' in prefix else '/google_containers'
            value = value.replace(prefix, registry + suffix)
    return value


def run(*args):
    return subprocess.check_output(args, text=True, timeout=30)


def images(obj):
    result = set()
    if isinstance(obj, dict):
        for key, value in obj.items():
            if key == 'image' and isinstance(value, str):
                result.add(value)
            else:
                result.update(images(value))
    elif isinstance(obj, list):
        for value in obj:
            result.update(images(value))
    return result


def read_manifest(path):
    # kubectl uses Kubernetes' YAML decoder. This creates no cluster resource.
    output = run('kubectl', 'create', '--dry-run=client', '--validate=false',
                 '-f', str(path), '-o', 'json')
    # Some kubectl versions print one JSON object per YAML document, rather
    # than a single List. Decode each object without splitting on JSON lines.
    decoder = json.JSONDecoder()
    objects = []
    offset = 0
    while offset < len(output):
        if output[offset].isspace():
            offset += 1
            continue
        obj, offset = decoder.raw_decode(output, offset)
        objects.append(obj)
    if len(objects) == 1:
        return objects[0]
    return {'apiVersion': 'v1', 'kind': 'List', 'items': objects}


def rewrite_image_values(value, registry, image_field=False):
    # Do not rewrite credentials or arbitrary business configuration strings.
    if isinstance(value, dict):
        return {k: rewrite_image_values(v, registry,
                image_field or k.lower() in ('image', 'imageregistry', 'dockerregistry'))
                for k, v in value.items()}
    if isinstance(value, list):
        return [rewrite_image_values(v, registry, image_field) for v in value]
    return rewrite(value, registry) if image_field else value


def image_set_args(old, new, path=''):
    result = []
    if isinstance(old, dict):
        for key in old:
            escaped = re.sub(r'([\\.\[\],])', r'\\\1', key)
            result.extend(image_set_args(old[key], new[key], path + ('.' if path else '') + escaped))
    elif isinstance(old, list):
        for index, value in enumerate(old):
            result.extend(image_set_args(value, new[index], path + '[' + str(index) + ']'))
    elif old != new:
        result.extend(['--set-string', path + '=' + new.replace('\\', '\\\\').replace(',', '\\,')])
    return result


def main():
    registry = os.environ['OFFLINE_REGISTRY'].rstrip('/')
    charts = json.loads(os.environ['OFFLINE_INFRA_CHARTS'])
    backup = Path(tempfile.mkdtemp(prefix='offline-infra-', dir='/var/tmp'))
    os.chmod(backup, 0o700)
    print('[INFO] Offline image migration backup: ' + str(backup), flush=True)
    releases = []
    for release in json.loads(run('helm', 'list', '-A', '--all', '-o', 'json')):
        name, ns = release['name'], release['namespace']
        if ns != os.environ.get('RESOURCE_NAMESPACE', 'resource') or name not in ('redis', 'mariadb', 'kafka', 'opensearch'):
            continue
        if release['status'] != 'deployed':
            raise RuntimeError(f'{ns}/{name}: release is not deployed; recover it before offline migration')
        chart = charts[name]
        metadata = run('helm', 'show', 'chart', chart)
        def field(name):
            match = re.search(r'^' + name + r':\s*[\"\']?([^\s\"\']+)', metadata, re.M)
            if not match:
                raise RuntimeError('Missing Chart metadata field: ' + name)
            return match.group(1)
        if release['chart'] != field('name') + '-' + field('version'):
            raise RuntimeError(f'{ns}/{name}: local Chart version differs from installed Chart; provide the matching archive')
        old = json.loads(run('helm', 'get', 'values', name, '-n', ns, '-a', '-o', 'json')) or {}
        new = rewrite_image_values(old, registry)
        if old == new:
            continue
        old_path = backup / f'{ns}-{name}-values.json'
        old_path.write_text(json.dumps(old))
        new_path = backup / f'{ns}-{name}-offline.json'
        new_path.write_text(json.dumps(new))
        image_args = image_set_args(old, new)
        rendered_path = backup / f'{ns}-{name}-rendered.yaml'
        rendered_path.write_text(run('helm', 'template', name, chart, '-n', ns, '-f', str(old_path), *image_args))
        rendered = read_manifest(rendered_path)
        releases.append((name, ns, chart, image_args, rendered))

    resources = []
    allowed = {('kube-system', 'coredns'), ('kube-system', 'kube-proxy'),
               ('kube-system', 'kube-flannel-ds'), ('kube-flannel', 'kube-flannel-ds'),
               ('kube-system', 'local-path-provisioner'),
               (os.environ.get('MINIO_NAMESPACE') or os.environ.get('CORE_NAMESPACE', 'openbkn'), 'minio')}
    allowed.update((os.environ.get('RESOURCE_NAMESPACE', 'resource'), name) for name in ('redis-redis', 'mariadb', 'kafka-controller', 'kafka-broker', 'opensearch-cluster-master'))
    for obj in json.loads(run('kubectl', 'get', 'deployment,daemonset,statefulset', '-A', '-o', 'json'))['items']:
        ns, name = obj['metadata']['namespace'], obj['metadata']['name']
        if (ns, name) not in allowed:
            continue
        spec = obj['spec']['template']['spec']
        new = json.loads(json.dumps(spec))
        for category in ('containers', 'initContainers'):
            for container in new.get(category, []):
                container['image'] = rewrite(container['image'], registry)
        if spec != new:
            (backup / f'{ns}-{name}.json').write_text(json.dumps(obj))
            resources.append((obj['kind'].lower(), ns, name, new))

    static = []
    for path in sorted(Path('/etc/kubernetes/manifests').glob('*.yaml')):
        obj = read_manifest(path)
        if not isinstance(obj, dict) or obj.get('kind') != 'Pod':
            continue
        new = json.loads(json.dumps(obj))
        for category in ('containers', 'initContainers'):
            for container in new['spec'].get(category, []):
                container['image'] = rewrite(container['image'], registry)
        if obj != new:
            (backup / path.name).write_text(path.read_text())
            static.append((path, new))

    configmaps = []
    for ns, name in [('kube-system', 'kubeadm-config'), ('kube-system', 'kube-proxy'), ('kube-system', 'local-path-config')]:
        obj = json.loads(run('kubectl', 'get', 'configmap', name, '-n', ns, '--ignore-not-found', '-o', 'json') or '{}')
        old = obj.get('data', {})
        new = rewrite(old, registry)
        if old != new:
            (backup / f'{ns}-{name}-configmap.json').write_text(json.dumps(obj))
            configmaps.append((ns, name, new))

    required = set()
    for _, _, _, _, rendered in releases:
        required.update(images(rendered))
    for _, _, _, spec in resources:
        required.update(images(spec))
    for _, obj in static:
        required.update(images(obj))
    for image in sorted(required):
        if not image.startswith(registry + '/'):
            raise RuntimeError('Unmapped infrastructure image: ' + image)
        print('[INFO] Checking offline image: ' + image, flush=True)
        subprocess.run(['crictl', 'pull', image], check=True, stdout=subprocess.DEVNULL)

    for name, ns, chart, image_args, _ in releases:
        print(f'[INFO] Switching {ns}/{name} to offline images', flush=True)
        subprocess.run(['helm', 'upgrade', name, chart, '-n', ns, '--reuse-values', *image_args, '--wait', '--timeout=600s'], check=True, stdout=subprocess.DEVNULL)
    for ns, name, data in configmaps:
        subprocess.run(['kubectl', 'patch', 'configmap', name, '-n', ns, '--type=merge', '-p', json.dumps({'data': data})], check=True)
    for kind, ns, name, spec in resources:
        patch = {'spec': {'template': {'spec': {k: [{'name': c['name'], 'image': c['image']} for c in spec[k]] for k in ('containers', 'initContainers') if k in spec}}}}
        subprocess.run(['kubectl', 'patch', kind, name, '-n', ns, '--type=strategic', '-p', json.dumps(patch)], check=True)
        subprocess.run(['kubectl', 'rollout', 'status', kind + '/' + name, '-n', ns, '--timeout=600s'], check=True)
    for path, obj in static:
        # Keep backups outside the kubelet manifest directory.
        with tempfile.NamedTemporaryFile(mode='w', dir=path.parent, prefix='.', delete=False) as stream:
            # Kubernetes accepts JSON manifests; let kubectl handle YAML decoding.
            json.dump(obj, stream)
        os.chmod(stream.name, path.stat().st_mode & 0o777)
        os.replace(stream.name, path)
        deadline = time.monotonic() + 180
        while time.monotonic() < deadline:
            try:
                pods = json.loads(run('kubectl', 'get', 'pods', '-n', obj['metadata'].get('namespace', 'kube-system'), '-o', 'json'))['items']
                matches = [p for p in pods if p['metadata']['name'].startswith(obj['metadata']['name'] + '-')]
                if matches and all(images(p['spec']) == images(obj['spec']) and any(c['type'] == 'Ready' and c['status'] == 'True' for c in p.get('status', {}).get('conditions', [])) for p in matches):
                    break
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
                pass
            time.sleep(3)
        else:
            raise RuntimeError('Static Pod failed to become ready: ' + str(path))
    print('[INFO] Offline infrastructure image reconciliation completed', flush=True)


if __name__ == '__main__':
    main()
