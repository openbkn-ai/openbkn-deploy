"""Credential initialization regression tests without PyYAML or cluster access."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class InitialPasswordTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.config = Path(self.tmp.name) / 'config.yaml'
        self.config.write_text('namespace: openbkn\nbknSafe:\n  url: http://safe\nother: kept\n')

    def run_shell(self, body, password='test-secret'):
        return subprocess.run(['bash', '-c', 'source "$REPO/scripts/lib/common.sh"\n'
                               'source "$REPO/scripts/services/openbkn.sh"\n' + body],
                              text=True, capture_output=True,
                              env={**os.environ, 'REPO': str(ROOT), 'SCRIPT_DIR': str(ROOT),
                                   'CONFIG_YAML_PATH': str(self.config),
                                   'BKN_SAFE_INITIAL_PASSWORD': password})

    def test_fresh_and_retry(self):
        for password in ('test-secret', 'replacement'):
            result = self.run_shell('_openbkn_prepare_initial_password false bkn-safe', password)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertNotIn(password, result.stdout + result.stderr)
        text = self.config.read_text()
        self.assertIn("  initialPassword: 'test-secret'\n", text)
        self.assertIn('other: kept\n', text)
        self.assertEqual(self.config.stat().st_mode & 0o777, 0o600)

    def test_upgrade_and_missing_safe_do_not_change_config(self):
        before = self.config.read_bytes()
        for args in ('true bkn-safe', 'false bkn-backend'):
            self.assertEqual(self.run_shell('_openbkn_prepare_initial_password ' + args).returncode, 0)
            self.assertEqual(self.config.read_bytes(), before)

    def test_generated_password_and_new_section(self):
        self.config.write_text('namespace: openbkn\n')
        result = self.run_shell('_openbkn_prepare_initial_password false bkn-safe', '')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertRegex(self.config.read_text(), r"bknSafe:\n  initialPassword: '[a-zA-Z0-9]{8}'\n")

    def test_unsupported_format_does_not_overwrite(self):
        self.config.write_text('bknSafe: {initialPassword: existing}\n')
        before = self.config.read_bytes()
        result = self.run_shell('_openbkn_prepare_initial_password false bkn-safe')
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.config.read_bytes(), before)

    def test_invalid_password_does_not_overwrite(self):
        before = self.config.read_bytes()
        result = self.run_shell('_openbkn_prepare_initial_password false bkn-safe', 'bad\npassword')
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.config.read_bytes(), before)

    def test_special_password_round_trip_without_yaml(self):
        password = "space 'quote' \\ slash,comma:#$!{}[]true"
        result = self.run_shell('_openbkn_prepare_initial_password false bkn-safe')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.config.write_text('namespace: openbkn\nbknSafe:\n  url: http://safe\n')
        result = self.run_shell('_openbkn_prepare_initial_password false bkn-safe; _openbkn_read_initial_password', password)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines()[-1], password)
        result = self.run_shell('_openbkn_prepare_initial_password false bkn-safe', 'replacement')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('retaining it', result.stdout)

    def test_prompt_precedes_installation(self):
        source = (ROOT / 'deploy.sh').read_text()
        start = source.index('confirm_access_address_before_install || return 1')
        self.assertLess(source.index('_openbkn_configure_initial_password_before_install || return 1', start),
                        source.index('install_openbkn', start))


if __name__ == '__main__':
    unittest.main()
