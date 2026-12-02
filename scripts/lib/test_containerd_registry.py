import unittest
from containerd_registry import configure

class RegistryTest(unittest.TestCase):
    def test_old_and_new_sections(self):
        for plugin in ('io.containerd.grpc.v1.cri', 'io.containerd.cri.v1.images'):
            for quote in ('"', "'"):
                original = f'[plugins.{quote}{plugin}{quote}.registry]\n  config_path = {quote}{quote}\n[next]\nvalue = 1\n'
                updated, directory = configure(original)
                self.assertEqual(directory, '/etc/containerd/certs.d')
                self.assertIn('[next]\nvalue = 1', updated)
                self.assertEqual(configure(updated), (updated, directory))

    def test_preserve_custom_directory(self):
        original = '[plugins."io.containerd.grpc.v1.cri".registry]\nconfig_path = "/custom"\n'
        self.assertEqual(configure(original), (original, '/custom'))

    def test_missing_registry_section(self):
        updated, _ = configure('version = 3\n[plugins."io.containerd.cri.v1.images"]\nsnapshotter = "overlayfs"\n')
        self.assertIn('[plugins."io.containerd.cri.v1.images".registry]', updated)
