# Copyright openbkn.ai
# Licensed under the OpenBKN License. See LICENSE-OPENBKN.txt in the project root.
"""Exercise real CLI routing/preflight with all installation writes stubbed."""
import json
from pathlib import Path
import shlex
import shutil
import subprocess
import unittest

import test_commercial_manifest as fixtures


ROOT = Path(__file__).resolve().parents[2]


class EditionCliTest(unittest.TestCase):
    def setUp(self):
        fixture = fixtures.CommercialPlanTest()
        fixture.setUp()
        self.addCleanup(fixture.doCleanups)
        self.root = fixture.root
        self.community = fixture.community
        self.manifest = fixture.manifest

    def run_cli(self, *args, setup=''):
        script = '''
source "$1/deploy.sh"
shift
confirm_access_address_before_install(){ echo PROMPT; }
_openbkn_configure_initial_password_before_install(){ echo PASSWORD_PROMPT; }
install_openbkn(){
    printf 'INSTALL|%s|%s|%s|%s|%s|%s\\n' "$CORE_COMMERCIAL_MANIFEST" "$CORE_VERSION_MANIFEST_FILE" "$OFFLINE_MODE" "$OFFLINE_REGISTRY" "$CORE_USE_LATEST_MANIFEST" "$CORE_LOCAL_CHARTS_DIR"
}
kubectl(){ echo UNEXPECTED_CLUSTER_WRITE; return 99; }
helm(){ echo UNEXPECTED_HELM; return 99; }
'''
        # Do not inherit delivery defaults or credentials from the real machine.
        script += '''
CORE_COMMERCIAL_MANIFEST=""
CORE_COMMERCIAL_VALUES=""
CORE_VERSION_MANIFEST_FILE=""
CORE_LOCAL_CHARTS_DIR=""
CORE_RUNTIME_PROFILE=""
CORE_USE_LATEST_MANIFEST=false
CORE_IMAGE_REGISTRY=""
HELM_CHART_VERSION=""
OFFLINE_MODE=false
OFFLINE_REGISTRY=registry.openbkn.ai:5000
'''
        script += setup + '\nmain "$@"\n'
        return subprocess.run(['bash', '-eu', '-c', script, 'edition-test', str(ROOT), *args],
                              capture_output=True, text=True)

    def offline_args(self):
        manifest = self.root / 'commercial.json'
        manifest.write_text(json.dumps(self.manifest))
        return ['--charts_dir=' + str(self.root),
                '--commercial-manifest=' + str(manifest),
                '--version_file=' + str(self.community)]

    def assert_rejected(self, result, message):
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn(message, result.stdout + result.stderr)
        self.assertNotIn('PROMPT', result.stdout)
        self.assertNotIn('PASSWORD_PROMPT', result.stdout)
        self.assertNotIn('INSTALL|', result.stdout)
        self.assertNotIn('UNEXPECTED_', result.stdout)

    def test_community_and_legacy_aliases_do_not_select_commercial_defaults(self):
        for module in ('openbkn', 'foundry', 'bkn-foundry', 'bkn'):
            with self.subTest(module=module):
                result = self.run_cli(module, 'install', '--latest')
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn('INSTALL|||false|', result.stdout)

    def test_latest_uses_default_commercial_manifest_and_registry(self):
        result = self.run_cli('openbkn-ee', 'install', '--latest')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('/commercial/0.2.2/commercial-manifest.json||true|swr.cn-east-3.myhuaweicloud.com|true|', result.stdout)

    def test_latest_accepts_registry_and_optional_chart_cache(self):
        for flags in (['--registry=registry.local:5000'], ['--registry=ghcr']):
            result = self.run_cli('openbkn-ee', 'install', '--latest',
                                  '--charts_dir=' + str(self.root), *flags)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('|true|' + str(self.root), result.stdout)
            self.assertIn('|true|' + ('ghcr.io' if flags[0].endswith('ghcr') else 'registry.local:5000') + '|', result.stdout)

    def test_offline_requires_charts_before_prompt(self):
        self.assert_rejected(self.run_cli('openbkn-ee', 'install', '--registry=registry.local'), '--charts_dir')
        self.assert_rejected(self.run_cli('openbkn-ee', 'install', '--charts_dir=' + str(self.root / 'absent')), '--charts_dir')

    def test_offline_reuses_community_default_registry(self):
        for prefix in ([], ['--offline']):
            result = self.run_cli(*prefix, 'openbkn-ee', 'install', *self.offline_args())
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('|true|registry.openbkn.ai:5000|false|', result.stdout)

    def test_offline_reuses_configured_community_registry(self):
        result = self.run_cli('openbkn-ee', 'install', *self.offline_args(),
                              setup='OFFLINE_REGISTRY=internal.local:5000')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('|true|internal.local:5000|false|', result.stdout)

    def test_offline_checks_local_archives_before_prompt(self):
        args = self.offline_args()
        (self.root / 'addon-0.2.2.tgz').unlink()
        self.assert_rejected(self.run_cli('openbkn-ee', 'install', '--registry=registry.local', *args), 'addon-0.2.2.tgz')

    def test_offline_accepts_complete_locked_delivery_and_both_registry_spellings(self):
        args = self.offline_args()
        for argv in (['openbkn-ee', 'install', '--registry=registry.local:5000'],
                     ['--offline=registry.local:5000', 'openbkn-ee', 'install'],
                     ['--offline=registry.local:5000', 'openbkn', 'install']):
            result = self.run_cli(*argv, *args)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('|true|registry.local:5000|false|', result.stdout)

    def test_offline_resolves_bundled_manifests_without_version_file(self):
        repo = self.root / 'repo'
        delivery = repo / 'commercial/0.2.2'
        platform = repo / 'release-manifests/0.2.2'
        delivery.mkdir(parents=True)
        platform.mkdir(parents=True)
        for name in ('runtime.json', 'backend.yaml', 'addon.yaml', 'consumer.yaml'):
            shutil.copy(self.root / name, delivery / name)
        (delivery / 'commercial-manifest.json').write_text(json.dumps(self.manifest))
        shutil.copy(self.community, platform / 'openbkn.yaml')
        # Reuse the actual compiler, while default resolution uses fixture data.
        (repo / 'scripts').mkdir()
        (repo / 'scripts/lib').symlink_to(ROOT / 'scripts/lib', target_is_directory=True)
        result = self.run_cli('openbkn-ee', 'install', '--charts_dir=' + str(self.root),
                              '--registry=registry.local',
                              setup='SCRIPT_DIR=' + shlex.quote(str(repo)) + '\nRELEASE_MANIFESTS_DIR=' + shlex.quote(str(repo / 'release-manifests')))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(str(delivery / 'commercial-manifest.json'), result.stdout)
        self.assertIn(str(platform / 'openbkn.yaml'), result.stdout)

    def test_registry_conflicts_and_invalid_values_fail_before_prompt(self):
        self.assert_rejected(self.run_cli('--offline=one.local', 'openbkn-ee', 'install', '--latest', '--registry=two.local'), 'different image registries')
        for registry in ('https://registry.local', 'registry.local/openbkn-ai', ''):
            self.assert_rejected(self.run_cli('openbkn-ee', 'install', '--latest', '--registry=' + registry), 'registry')

    def test_invalid_parse_fails_before_prompt(self):
        self.assert_rejected(self.run_cli('openbkn-ee', 'install', '--typo'), 'Unknown argument')


if __name__ == '__main__':
    unittest.main()
