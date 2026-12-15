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

    def test_legacy_registry_prevents_writing_config_path(self):
        for setting in ('mirrors."old.test"', 'configs."old.test".tls'):
            with self.subTest(setting=setting), tempfile.TemporaryDirectory() as directory:
                config = Path(directory) / 'config.toml'
                original = ('[plugins."io.containerd.grpc.v1.cri".registry]\nconfig_path = ""\n'
                            f'[plugins."io.containerd.grpc.v1.cri".registry.{setting}]\n'
                            'value = "keep"\n')
                config.write_text(original)
                result = subprocess.run(['bash', '-c', '''
source "$1"
log_error(){ printf '%s\\n' "$*" >&2; }
configure_containerd_registry_path "$2"
''', '_', str(SCRIPT), str(config)], capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('legacy registry', result.stderr)
                self.assertEqual(config.read_text(), original)

    def test_existing_registry_auth_is_preserved_with_config_path(self):
        for plugin in ('io.containerd.grpc.v1.cri', 'io.containerd.cri.v1.images'):
            for setting in ('configs."registry.test:5000".auth', 'auths."registry.test:5000"'):
                with self.subTest(plugin=plugin, setting=setting), tempfile.TemporaryDirectory() as directory:
                    root = Path(directory)
                    config = root / 'config.toml'
                    original = (f'[plugins."{plugin}".registry]\nconfig_path = "{directory}"\n'
                                f'[plugins."{plugin}".registry.{setting}]\nusername = "user"\n')
                    config.write_text(original)
                    result = subprocess.run(['bash', '-c', '''
source "$1"
log_error(){ printf '%s\\n' "$*" >&2; }
systemctl(){ echo UNEXPECTED_RESTART; return 1; }
configure_offline_containerd_registry "$2" registry.test:5000
''', '_', str(SCRIPT), str(config)], capture_output=True, text=True)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(config.read_text(), original)
                    self.assertIn('http://registry.test:5000',
                                  (root / 'registry.test:5000' / 'hosts.toml').read_text())

    def test_mixed_registry_fails_before_restart_even_when_mirror_exists(self):
        with tempfile.TemporaryDirectory() as directory:
            config = Path(directory) / 'config.toml'
            original = (f'[plugins."io.containerd.grpc.v1.cri".registry]\nconfig_path = "{directory}"\n'
                        '[plugins."io.containerd.grpc.v1.cri".registry.mirrors."registry.test:5000"]\n'
                        'endpoint = ["http://registry.test:5000"]\n')
            config.write_text(original)
            result = subprocess.run(['bash', '-c', '''
source "$1"
log_error(){ printf '%s\\n' "$*" >&2; }
systemctl(){ echo UNEXPECTED_RESTART; }
configure_offline_containerd_registry "$2" registry.test:5000
''', '_', str(SCRIPT), str(config)], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('mixes config_path', result.stderr)
            self.assertNotIn('UNEXPECTED_RESTART', result.stdout)
            self.assertEqual(config.read_text(), original)

    def test_cri_wait_retries_and_stops_at_limit(self):
        script = '''
source "$1"
log_error(){ :; }
sleep(){ :; }
calls=0
crictl(){ calls=$((calls+1)); [[ "$*" == '--timeout=2s info' && "$calls" -ge "$ready_after" ]]; }
ready_after=3
wait_for_containerd_cri || exit 1
[[ "$calls" == 3 ]] || exit 2
calls=0
ready_after=99
if wait_for_containerd_cri; then exit 3; fi
[[ "$calls" == 15 ]]
'''
        result = subprocess.run(['bash', '-c', script, '_', str(SCRIPT)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_registry_restart_wait_and_rollback(self):
        for fail_initial in (False, True):
            with self.subTest(fail_initial=fail_initial), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                config = root / 'config.toml'
                original = ('[plugins."io.containerd.grpc.v1.cri".registry]\n'
                            'config_path = ""\n'
                            '[plugins."io.containerd.grpc.v1.cri".registry.mirrors."docker.io"]\n'
                            'endpoint = ["https://existing.example"]\n')
                config.write_text(original)
                script = '''
source "$1"
log_info(){ :; }
log_error(){ :; }
sleep(){ :; }
config="$2"; fail_initial="$3"; restarts="$4"
systemctl(){ echo restart >> "$restarts"; calls=0; }
crictl(){
    calls=$((calls+1))
    if [[ "$fail_initial" == true && $(wc -l < "$restarts") == 1 ]]; then return 1; fi
    [[ "$calls" -ge 3 ]]
}
configure_offline_containerd_registry "$config" registry.test:5000 http
'''
                result = subprocess.run(['bash', '-c', script, '_', str(SCRIPT), str(config),
                                         str(fail_initial).lower(), str(root / 'restarts')],
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode == 0, not fail_initial, result.stderr)
                restarts = (root / 'restarts').read_text().splitlines()
                self.assertEqual(len(restarts), 2 if fail_initial else 1)
                if fail_initial:
                    self.assertEqual(config.read_text(), original)
                else:
                    self.assertIn('https://existing.example', config.read_text())
                    self.assertIn('http://registry.test:5000', config.read_text())
                    # An identical rerun must not restart the runtime.
                    rerun = subprocess.run(['bash', '-c', script, '_', str(SCRIPT), str(config),
                                            'false', str(root / 'restarts')], capture_output=True, text=True)
                    self.assertEqual(rerun.returncode, 0, rerun.stderr)
                    self.assertEqual((root / 'restarts').read_text().splitlines(), restarts)
