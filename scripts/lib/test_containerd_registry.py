import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).with_name('containerd_registry.sh')

def configure(text):
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / 'config.toml'
        path.write_text(text)
        result = subprocess.run(['bash', '-c', 'source "$1"; configure_containerd_registry_path "$2"', '_', str(SCRIPT), str(path)], check=True, text=True, capture_output=True)
        return path.read_text(), result.stdout.strip()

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
