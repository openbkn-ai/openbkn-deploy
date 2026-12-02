import unittest
from offline_infra_images import rewrite, images

class OfflineImagesTest(unittest.TestCase):
    def test_registry_rewrite_preserves_tags_and_nested_values(self):
        old = {'image': 'ghcr.io/openbkn-ai/redis:custom-tag', 'init': [{'image': 'registry.aliyuncs.com/google_containers/pause:3.9'}], 'password': 'keep-this', 'storage': {'size': '5Gi'}}
        new = rewrite(old, 'internal:5000')
        self.assertEqual(new['image'], 'internal:5000/openbkn-ai/redis:custom-tag')
        self.assertEqual(new['password'], old['password'])
        self.assertEqual(new['storage'], old['storage'])
        self.assertIn('internal:5000/google_containers/pause:3.9', images(new))
        self.assertEqual(rewrite(new, 'internal:5000'), new)

    def test_split_kafka_registry(self):
        self.assertEqual(rewrite({'registry': 'swr.cn-east-3.myhuaweicloud.com', 'repository': 'openbkn-ai/bitnami/kafka'}, 'local:5000'), {'registry': 'local:5000', 'repository': 'openbkn-ai/bitnami/kafka'})

    def test_inline_config_and_registry_values(self):
        self.assertEqual(rewrite('image.registry: swr.cn-east-3.myhuaweicloud.com/openbkn-ai\n', 'local:5000'), 'image.registry: local:5000/openbkn-ai\n')

class JsonMigrationTest(unittest.TestCase):
    def test_only_image_values_change(self):
        from offline_infra_images import rewrite_image_values, image_set_args
        old = {'image': {'registry': 'swr.cn-east-3.myhuaweicloud.com',
                         'repository': 'openbkn-ai/bitnami/kafka', 'tag': 'custom'},
               'extraInitContainers': [{'name': 'cleanup', 'image': 'ghcr.io/openbkn-ai/busybox:1.36'}],
               'password': 'ghcr.io/openbkn-ai/do-not-change',
               'storage': {'size': '10Gi'}}
        new = rewrite_image_values(old, 'local:5000')
        self.assertEqual(new['password'], old['password'])
        self.assertEqual(new['storage'], old['storage'])
        self.assertEqual(new['image']['tag'], 'custom')
        args = image_set_args(old, new)
        self.assertEqual(args, ['--set-string', 'image.registry=local:5000',
                               '--set-string', 'extraInitContainers[0].image=local:5000/openbkn-ai/busybox:1.36'])

    def test_real_helm_accepts_json_values_and_image_arguments(self):
        import json
        from pathlib import Path
        import subprocess
        import tempfile
        from offline_infra_images import rewrite_image_values, image_set_args
        with tempfile.TemporaryDirectory() as directory:
            chart = Path(directory)
            (chart / 'Chart.yaml').write_text('apiVersion: v2\nname: check\nversion: 1.0.0\n')
            (chart / 'templates').mkdir()
            (chart / 'templates' / 'values.yaml').write_text('{{ .Values | toJson }}')
            old = {'image': {'repository': 'ghcr.io/openbkn-ai/redis:tag'},
                   'password': "keep spaces,quotes'\\and: #symbols", 'storage': {'size': '10Gi'}}
            values = chart / 'values.json'
            values.write_text(json.dumps(old))
            new = rewrite_image_values(old, 'local:5000')
            output = subprocess.check_output(['helm', 'template', 'check', str(chart),
                '-f', str(values), *image_set_args(old, new)], text=True)
            actual = json.loads('\n'.join(line for line in output.splitlines()
                                          if line and not line.startswith(('#', '---'))))
            self.assertEqual(actual, new)

    def test_manifest_decode_uses_client_dry_run(self):
        import json
        from unittest.mock import patch
        from offline_infra_images import read_manifest
        with patch('offline_infra_images.run', return_value=json.dumps({'kind': 'List', 'items': []})) as run:
            self.assertEqual(read_manifest('/tmp/input.yaml')['kind'], 'List')
            run.assert_called_once_with('kubectl', 'create', '--dry-run=client', '--validate=false',
                                        '-f', '/tmp/input.yaml', '-o', 'json')
