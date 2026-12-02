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
