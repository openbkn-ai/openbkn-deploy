"""Offline infra contract tests; all host and cluster operations are simulated."""
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile
import unittest
import io

ROOT = Path(__file__).resolve().parents[2]
VERSIONS = {'mariadb': '1.0.1', 'redis': '1.11.2', 'kafka': '32.4.3',
            'opensearch': '2.36.0', 'ingress-nginx': '4.13.1'}


class InfraInstallTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.path = Path(self.tmp.name)
        self.charts = self.path / 'charts with spaces'
        self.charts.mkdir()
        for name, version in VERSIONS.items():
            self.chart(name, version)

    def chart(self, name, version, metadata_version=None):
        content = f'apiVersion: v2\nname: {name}\nversion: {metadata_version or version}\n'.encode()
        with tarfile.open(self.charts / f'{name}-{version}.tgz', 'w:gz') as archive:
            info = tarfile.TarInfo(f'{name}/Chart.yaml'); info.size = len(content)
            archive.addfile(info, io.BytesIO(content))

    def run_case(self, args, setup='', success=True):
        # Real Helm reads local archives; network/host mutation commands are traps.
        script = '''source "$REPO/deploy.sh"
k8s_dependency_validate() { [[ ${BAD_K8S:-false} != true ]]; }
_k8s_bootstrap_version() { echo v1.28.15; }
_k8s_ensure_cni_bin_plugins() { [[ ${BAD_CNI:-false} != true ]]; }
bkn_require_supported_helm() { return 0; }
command() {
    if [[ "$1" == -v ]]; then
        [[ "$2" != "${MISSING_BIN:-none}" ]]; return $?
    fi
    builtin command "$@"
}
kubectl() { return 1; }
curl() { echo UNEXPECTED_NETWORK; return 1; }
wget() { echo UNEXPECTED_NETWORK; return 1; }
show_status() { :; }
reconcile_offline_infra_images() { :; }
eval "$(declare -f main | sed '1s/main/real_main/')"
main() {
    if [[ "$*" == 'k8s install' ]]; then
        echo "k8s:${OFFLINE_MODE}:${OFFLINE_REGISTRY}" >> "$CALLS"
        return "${FAIL_K8S:-0}"
    elif [[ "$*" == 'data-services install' ]]; then
        echo "data:${MARIADB_CHART_TGZ}:${REDIS_CHART_TGZ}:${KAFKA_CHART_TGZ}:${OPENSEARCH_CHART_TGZ}:${INGRESS_NGINX_CHART_TGZ}" >> "$CALLS"
        return "${FAIL_DATA:-0}"
    fi
    real_main "$@"
}
'''+setup+'\nmain '+args
        result = subprocess.run(['bash', '-c', script], text=True, capture_output=True,
            env={**os.environ, 'REPO': str(ROOT), 'CHARTS': str(self.charts),
                 'CALLS': str(self.path / 'calls'), 'OFFLINE_MODE': 'false',
                 'OFFLINE_REGISTRY': 'registry.openbkn.ai:5000',
                 'AUTO_INSTALL_INGRESS_NGINX': 'true', 'AUTO_INSTALL_LOCALPV': 'true'})
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        self.assertNotIn('UNEXPECTED_NETWORK', result.stdout + result.stderr)
        return result

    def calls(self):
        path = self.path / 'calls'
        return path.read_text() if path.exists() else ''

    def test_default_offline_registry_and_all_local_archives(self):
        self.run_case('--offline infra install --charts_dir="$CHARTS"')
        self.assertIn('k8s:true:registry.openbkn.ai:5000', self.calls())
        for name, version in VERSIONS.items():
            self.assertIn(str(self.charts / f'{name}-{version}.tgz'), self.calls())

    def test_custom_registry_and_separate_directory_argument(self):
        self.run_case('--offline=internal.test:5000 infra install --charts_dir "$CHARTS"')
        self.assertIn('k8s:true:internal.test:5000', self.calls())

    def test_offline_defaults_to_bundled_charts_without_socat(self):
        result = self.run_case('--offline infra install', 'MISSING_BIN=socat')
        self.assertIn('socat', result.stdout)
        self.assertIn('k8s:true:registry.openbkn.ai:5000', self.calls())
        for name, version in VERSIONS.items():
            self.assertIn(str(ROOT / 'charts' / f'{name}-{version}.tgz'), self.calls())

    def test_online_without_directory_retains_original_behavior(self):
        self.run_case('infra install')
        self.assertIn('k8s:false:', self.calls())
        self.assertIn(str(ROOT / 'charts/mariadb-1.0.1.tgz'), self.calls())

    def test_missing_chart_directory_and_unknown_arguments_fail_before_writes(self):
        for args in ('--offline infra install --charts_dir',
                     '--offline infra install --charts_dir=/absent', 'infra install --unknown',
                     '--offline=https://bad.test infra install --charts_dir="$CHARTS"'):
            with self.subTest(args=args):
                self.run_case(args, success=False)
                self.assertEqual(self.calls(), '')

    def test_missing_archives_are_reported_together(self):
        for name in ('mariadb', 'kafka'):
            (self.charts / f'{name}-{VERSIONS[name]}.tgz').unlink()
        result = self.run_case('--offline infra install --charts_dir="$CHARTS"', success=False)
        self.assertIn('mariadb-1.0.1.tgz', result.stdout)
        self.assertIn('kafka-32.4.3.tgz', result.stdout)
        self.assertEqual(self.calls(), '')

    def test_wrong_archive_metadata_is_rejected(self):
        self.chart('kafka', VERSIONS['kafka'], '99.0.0')
        self.run_case('--offline infra install --charts_dir="$CHARTS"', success=False)
        self.assertEqual(self.calls(), '')

    def test_missing_host_tools_cni_and_local_manifests_stop_before_writes(self):
        setup = '''MISSING_BIN=runc
BAD_K8S=true
BAD_CNI=true
FLANNEL_MANIFEST_PATH=/absent/flannel.yaml
LOCALPV_MANIFEST_PATH=/absent/storage.yaml'''
        result = self.run_case('--offline infra install --charts_dir="$CHARTS"', setup, success=False)
        for text in ('runc', 'kubeadm', '/absent/flannel.yaml', '/absent/storage.yaml'):
            self.assertIn(text, result.stdout)
        self.assertEqual(self.calls(), '')

    def test_disabled_ingress_does_not_require_its_chart(self):
        (self.charts / 'ingress-nginx-4.13.1.tgz').unlink()
        self.run_case('--offline infra install --charts_dir="$CHARTS"', 'AUTO_INSTALL_INGRESS_NGINX=false')
        self.assertIn('k8s:true:', self.calls())

    def test_child_failures_propagate_without_success_message(self):
        for stage in ('K8S', 'DATA'):
            with self.subTest(stage=stage):
                result = self.run_case('infra install', f'FAIL_{stage}=1', success=False)
                self.assertNotIn('Infrastructure deployment completed', result.stdout)

    def test_offline_kubeadm_uses_local_exact_version_and_online_keeps_default(self):
        script = '''source "$REPO/deploy.sh"
kubeadm() { echo v1.28.15; }
OFFLINE_MODE=true
write_kubeadm_config 192.0.2.1
OFFLINE_MODE=false
write_kubeadm_config 192.0.2.1
'''
        result = subprocess.run(['bash', '-c', script], capture_output=True, text=True,
                                env={**os.environ, 'REPO': str(ROOT)})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('kubernetesVersion: v1.28.15', result.stdout)
        self.assertIn('kubernetesVersion: stable-1.28', result.stdout)
