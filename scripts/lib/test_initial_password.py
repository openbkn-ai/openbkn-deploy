"""Console credential lifecycle tests; no cluster commands are executed."""
import contextlib
import io
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import yaml
import initial_password as module

ROOT = Path(__file__).resolve().parents[2]


class InitialPasswordTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.path = Path(self.tmp.name) / 'config.yaml'
        self.path.write_text('namespace: openbkn\ndepServices: {rds: {host: prepared-db}}\n')
        self.env = patch.dict(os.environ, {'BKN_SAFE_INITIAL_PASSWORD': ''})
        self.env.start()
        self.addCleanup(self.env.stop)

    def configure(self, **kwargs):
        with contextlib.redirect_stdout(io.StringIO()) as output:
            module.configure(self.path, **kwargs)
        config = yaml.safe_load(self.path.read_text())
        self.assertEqual(config['depServices']['rds']['host'], 'prepared-db')
        password = config['bknSafe']['initialPassword']
        self.assertNotIn(password, output.getvalue())
        self.assertEqual(self.path.stat().st_mode & 0o777, 0o600)
        return password

    def test_first_application_install_prompts_and_retry_preserves_password(self):
        with patch.object(module.sys.stdin, 'isatty', return_value=True), \
             patch.object(module.getpass, 'getpass', side_effect=['wrong', 'mismatch', 'chosen', 'chosen']) as prompt:
            self.assertEqual(self.configure(), 'chosen')
        self.assertEqual(prompt.call_count, 4)
        with patch.dict(os.environ, BKN_SAFE_INITIAL_PASSWORD='replacement'), \
             patch.object(module.getpass, 'getpass', side_effect=AssertionError('retry prompt')):
            self.assertEqual(self.configure(), 'chosen')

    def test_environment_yes_noninteractive_and_enter_defaults(self):
        for mode in ('env', 'yes', 'pipe', 'enter'):
            with self.subTest(mode=mode):
                self.path.write_text('depServices: {rds: {host: prepared-db}}\n')
                with patch.dict(os.environ, BKN_SAFE_INITIAL_PASSWORD='preset' if mode == 'env' else ''), \
                     patch.object(module.sys.stdin, 'isatty', return_value=mode != 'pipe'), \
                     patch.object(module.getpass, 'getpass', side_effect=[''] if mode == 'enter' else AssertionError('unexpected prompt')):
                    password = self.configure(yes=mode == 'yes')
                self.assertTrue(password)
                if mode == 'env':
                    self.assertEqual(password, 'preset')

    def test_invalid_password_leaves_config_unchanged(self):
        before = self.path.read_bytes()
        with patch.dict(os.environ, BKN_SAFE_INITIAL_PASSWORD='bad\npassword'):
            with self.assertRaises(ValueError):
                module.configure(self.path)
        self.assertEqual(self.path.read_bytes(), before)

    def test_shell_entry_skips_upgrades_and_manifests_without_safe(self):
        script = '''source "$REPO/scripts/lib/common.sh"
source "$REPO/scripts/services/openbkn.sh"
python3() { echo unexpected-password-helper; return 1; }
_openbkn_prepare_initial_password true bkn-safe || exit 1
_openbkn_prepare_initial_password false bkn-backend || exit 1
'''
        result = subprocess.run(['bash', '-c', script], capture_output=True, text=True,
                                env={**os.environ, 'REPO': str(ROOT)})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('Existing bkn-safe', result.stdout)
        self.assertNotIn('unexpected-password-helper', result.stdout)

    def test_password_hook_follows_address_and_precedes_installation(self):
        source = (ROOT / 'deploy.sh').read_text()
        sequence = ('confirm_access_address_before_install || return 1',
                    '_openbkn_configure_initial_password_before_install || return 1',
                    'install_openbkn')
        start = source.index(sequence[0])
        positions = [source.index(item, start) for item in sequence]
        self.assertEqual(positions, sorted(positions))
        app = (ROOT / 'scripts/services/openbkn.sh').read_text()
        self.assertNotIn('_openbkn_prepare_initial_password', app[app.index('_install_openbkn_impl() {'):])

    def test_latest_collects_password_using_local_template_before_remote_resolution(self):
        script = '\n'.join([
            'source "$REPO/scripts/lib/common.sh"',
            'source "$REPO/scripts/services/openbkn.sh"',
            '_openbkn_release_exists() { return 1; }',
            '_openbkn_resolve_latest_manifest() { echo unexpected-download >&2; return 1; }',
            '_openbkn_configure_initial_password_before_install',
        ])
        result = subprocess.run(['bash', '-c', script], capture_output=True, text=True,
            env={**os.environ, 'REPO': str(ROOT), 'SCRIPT_DIR': str(ROOT),
                 'CONFIG_YAML_PATH': str(self.path), 'CORE_USE_LATEST_MANIFEST': 'true',
                 'BKN_SAFE_INITIAL_PASSWORD': 'early-test-password'})
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(yaml.safe_load(self.path.read_text())['bknSafe']['initialPassword'], 'early-test-password')
        self.assertNotIn('unexpected-download', result.stderr)

    def test_cli_continues_to_install_after_reusing_configured_password(self):
        self.path.write_text('namespace: openbkn\nbknSafe: {initialPassword: retained-test-password}\n')
        script = '\n'.join([
            'source "$REPO/deploy.sh"',
            '_openbkn_release_exists() { return 1; }',
            'install_openbkn() { echo REACHED_APPLICATION_INSTALL; }',
            'main openbkn install --latest --access_address=https://test.invalid/',
        ])
        result = subprocess.run(['bash', '-c', script], capture_output=True, text=True,
            env={**os.environ, 'REPO': str(ROOT), 'CONFIG_YAML_PATH': str(self.path)})
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn('retaining it without prompting', result.stdout)
        self.assertIn('REACHED_APPLICATION_INSTALL', result.stdout)
        self.assertNotIn('retained-test-password', result.stdout + result.stderr)

    def test_shell_fresh_install_runs_password_preparation(self):
        script = '\n'.join([
            'source "$REPO/scripts/services/openbkn.sh"',
            '_openbkn_prepare_initial_password false core-data-migrator bkn-safe bkn-backend',
        ])
        result = subprocess.run(['bash', '-c', script], capture_output=True, text=True,
            env={**os.environ, 'REPO': str(ROOT), 'SCRIPT_DIR': str(ROOT),
                 'CONFIG_YAML_PATH': str(self.path), 'BKN_SAFE_INITIAL_PASSWORD': 'fresh-test-password'})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(yaml.safe_load(self.path.read_text())['bknSafe']['initialPassword'], 'fresh-test-password')
        self.assertNotIn('fresh-test-password', result.stdout + result.stderr)

    def test_config_generation_never_initializes_password_and_preserves_existing(self):
        script = '''source "$REPO/scripts/lib/common.sh"
source "$REPO/scripts/services/config.sh"
kubectl() { return 1; }
helm() { return 1; }
load_image_registry_from_config() { :; }
first_service_with_port() { :; }
generate_random_password() { echo unexpected-password-generation >&2; return 1; }
generate_config_yaml
'''
        for saved in (None, 'saved password with spaces'):
            with self.subTest(saved=saved):
                self.path.write_text(yaml.safe_dump({'bknSafe': {'initialPassword': saved}}) if saved else '{}\n')
                result = subprocess.run(['bash', '-c', script], capture_output=True, text=True,
                    env={**os.environ, 'REPO': str(ROOT), 'CONFIG_YAML_PATH': str(self.path),
                         'BKN_SAFE_INITIAL_PASSWORD': 'must-not-be-used-by-infra'})
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertNotIn('unexpected-password-generation', result.stderr)
                self.assertEqual(yaml.safe_load(self.path.read_text())['bknSafe'].get('initialPassword'), saved)
