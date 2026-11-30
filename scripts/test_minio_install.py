"""MinIO installation regression tests; Kubernetes calls are simulated."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
KUBECTL = r'''#!/usr/bin/env python3
import json, os, pathlib, sys
root = pathlib.Path(os.environ['FIXTURE'])
args = sys.argv[1:]
with (root / 'calls').open('a') as out:
    out.write(json.dumps(args) + '\n')
state = json.loads((root / 'objects').read_text())
if args[:2] == ['get', 'namespace']:
    print('namespace/test')
elif args[:2] == ['get', 'storageclass']:
    print(json.dumps({'items': [] if os.environ.get('NO_CLASS') else [{'metadata': {'name': 'local-path', 'annotations': {'storageclass.kubernetes.io/is-default-class': 'true'}}}]}))
elif args[0] == 'get':
    if os.environ.get('READ_FAIL'):
        sys.exit(1)
    print(json.dumps({'items': state}))
elif args[:2] == ['create', '-f']:
    items = json.loads(pathlib.Path(args[2]).read_text())['items']
    (root / 'created').write_text(json.dumps(items))
    state.extend(items)
    (root / 'objects').write_text(json.dumps(state))
elif args[0] in ('wait', 'rollout'):
    if os.environ.get('WAIT_FAIL'):
        sys.exit(1)
else:
    sys.exit('unexpected kubectl command')
'''


class MinioInstallTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        (self.root / 'objects').write_text('[]')
        (self.root / 'kubectl').write_text(KUBECTL)
        (self.root / 'kubectl').chmod(0o755)

    def run_install(self, success=True, **env):
        script = 'source "$REPO/scripts/lib/common.sh"; source "$REPO/scripts/services/minio.sh"; if install_minio; then exit 0; else exit 1; fi'
        result = subprocess.run(['bash', '-c', script], text=True, capture_output=True,
            env={**os.environ, 'PATH': str(self.root) + ':' + os.environ['PATH'],
                 'FIXTURE': str(self.root), 'REPO': str(ROOT), 'CONFIG_YAML_PATH': '/nonexistent',
                 'CORE_NAMESPACE': 'test', 'OFFLINE_MODE': 'true', 'OFFLINE_REGISTRY': 'offline.test:5000', **env})
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        return result

    def objects(self):
        return json.loads((self.root / 'objects').read_text())

    def test_fresh_install_has_persistent_storage_private_credentials_and_offline_image(self):
        result = self.run_install()
        objects = {x['kind']: x for x in self.objects()}
        pod = objects['Deployment']['spec']['template']['spec']
        self.assertEqual(pod['containers'][0]['image'], 'offline.test:5000/openbkn-ai/minio:RELEASE.2025-09-07T16-13-09Z')
        self.assertEqual(pod['volumes'][0]['persistentVolumeClaim']['claimName'], 'minio')
        self.assertEqual(objects['PersistentVolumeClaim']['spec']['storageClassName'], 'local-path')
        password = objects['Secret']['stringData']['MINIO_ROOT_PASSWORD']
        self.assertGreaterEqual(len(password), 32)
        self.assertNotIn(password, result.stdout + result.stderr)
        self.assertEqual(objects['Service']['metadata']['namespace'], 'test')

    def test_repeat_reuses_every_resource_and_does_not_rotate_password(self):
        self.run_install()
        before = (self.root / 'objects').read_text()
        (self.root / 'created').unlink()
        self.run_install()
        self.assertEqual((self.root / 'objects').read_text(), before)
        self.assertFalse((self.root / 'created').exists())

    def test_existing_sandbox_service_is_not_adopted(self):
        service = {'kind': 'Service', 'metadata': {'name': 'minio', 'annotations': {'meta.helm.sh/release-name': 'sandbox'}}}
        (self.root / 'objects').write_text(json.dumps([service]))
        self.run_install()
        self.assertEqual(self.objects(), [service])
        self.assertFalse((self.root / 'created').exists())

    def test_api_failure_and_unready_service_fail_without_creating(self):
        self.run_install(success=False, READ_FAIL='1')
        self.assertFalse((self.root / 'created').exists())
        (self.root / 'objects').write_text(json.dumps([{'kind': 'Service', 'metadata': {'name': 'minio'}}]))
        self.run_install(success=False, WAIT_FAIL='1')
        self.assertFalse((self.root / 'created').exists())

    def test_missing_storage_class_and_foreign_partial_install_fail(self):
        self.run_install(success=False, NO_CLASS='1')
        self.assertFalse((self.root / 'created').exists())
        (self.root / 'objects').write_text(json.dumps([{'kind': 'PersistentVolumeClaim', 'metadata': {'name': 'minio'}}]))
        self.run_install(success=False)
        self.assertFalse((self.root / 'created').exists())

    def test_custom_image_storage_size_and_pull_secret(self):
        self.run_install(MINIO_IMAGE='mirror.test/custom/minio:v1', MINIO_STORAGE_CLASS='custom',
            MINIO_STORAGE_SIZE='20Gi', MINIO_IMAGE_PULL_SECRET='private-pull')
        objects = {x['kind']: x for x in self.objects()}
        pod = objects['Deployment']['spec']['template']['spec']
        self.assertEqual(pod['containers'][0]['image'], 'mirror.test/custom/minio:v1')
        self.assertEqual(pod['imagePullSecrets'], [{'name': 'private-pull'}])
        self.assertEqual(objects['PersistentVolumeClaim']['spec']['resources']['requests']['storage'], '20Gi')

    def test_partial_install_keeps_existing_secret_and_pvc(self):
        import base64
        labels = {'app.kubernetes.io/managed-by': 'openbkn-deploy'}
        original = [{'kind': 'Secret', 'metadata': {'name': 'openbkn-minio-auth', 'labels': labels},
            'data': {key: base64.b64encode(value.encode()).decode() for key, value in
                     [('MINIO_ROOT_USER', 'retained'), ('MINIO_ROOT_PASSWORD', 'retained-password')]}},
            {'kind': 'PersistentVolumeClaim', 'metadata': {'name': 'minio', 'labels': labels}}]
        (self.root / 'objects').write_text(json.dumps(original))
        self.run_install()
        self.assertEqual(self.objects()[:2], original)
        self.assertEqual({x['kind'] for x in json.loads((self.root / 'created').read_text())}, {'Deployment', 'Service'})

    def test_community_data_services_calls_minio(self):
        text = (ROOT / 'scripts/lib/common.sh').read_text()
        body = text.split('ensure_data_services() {', 1)[1].split('\n}', 1)[0]
        self.assertIn('install_minio || return 1', body)
        self.assertIn('scripts/services/minio.sh', (ROOT / 'deploy.sh').read_text())

    def test_existing_volume_without_credentials_is_not_given_a_new_password(self):
        (self.root / 'objects').write_text(json.dumps([{'kind': 'PersistentVolumeClaim',
            'metadata': {'name': 'minio', 'labels': {'app.kubernetes.io/managed-by': 'openbkn-deploy'}}}]))
        result = self.run_install(success=False)
        self.assertIn('restore the original Secret', result.stderr)
        self.assertFalse((self.root / 'created').exists())


if __name__ == '__main__':
    unittest.main()
