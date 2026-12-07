"""Community routing and rejection of retired commercial entry points."""
from pathlib import Path
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[2]


class EditionCliTest(unittest.TestCase):
    def run_cli(self, *args):
        script = '''
source "$1/deploy.sh"
shift
confirm_access_address_before_install(){ echo ACCESS_PROMPT; }
_openbkn_configure_initial_password_before_install(){ echo PASSWORD_PROMPT; }
install_openbkn(){
    printf 'INSTALL|%s|%s|%s|%s\\n' "$CORE_USE_LATEST_MANIFEST" "$CORE_LOCAL_CHARTS_DIR" "$CORE_VERSION_MANIFEST_FILE" "$OFFLINE_REGISTRY"
}
kubectl(){ return 1; }
helm(){ echo UNEXPECTED_HELM; return 99; }
OFFLINE_MODE=false
OFFLINE_REGISTRY=registry.openbkn.ai:5000
main "$@"
'''
        return subprocess.run(['bash', '-eu', '-c', script, 'routing-test', str(ROOT), *args],
                              capture_output=True, text=True)

    def test_community_aliases_keep_the_install_flow(self):
        for alias in ('openbkn', 'bkn-foundry', 'foundry', 'bkn'):
            with self.subTest(alias=alias):
                result = self.run_cli(alias, 'install', '--latest', '--set', 'resources.requests.cpu=0m')
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertIn('ACCESS_PROMPT\nPASSWORD_PROMPT\nINSTALL|true|', result.stdout)

    def test_offline_community_keeps_local_charts_and_manifest(self):
        result = self.run_cli('--offline=node1:5000', 'openbkn', 'install',
                              '--charts_dir=/local/charts', '--version_file=/local/community.yaml')
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn('INSTALL|false|/local/charts|/local/community.yaml|node1:5000', result.stdout)

    def test_retired_commercial_inputs_stop_before_prompts_or_installation(self):
        commands = [('openbkn-ee', 'install'), ('--offline', 'openbkn-ee', 'install')]
        for option in ('--commercial-manifest', '--commercial-values'):
            commands.extend([('openbkn', 'install', option, '/delivery.json'),
                             ('openbkn', 'install', option + '=/delivery.json')])
        for args in commands:
            with self.subTest(args=args):
                result = self.run_cli(*args)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('openbkn-ee/deploy', result.stdout + result.stderr)
                self.assertNotIn('PROMPT', result.stdout)
                self.assertNotIn('INSTALL|', result.stdout)
                self.assertNotIn('UNEXPECTED_HELM', result.stdout)


if __name__ == '__main__':
    unittest.main()
