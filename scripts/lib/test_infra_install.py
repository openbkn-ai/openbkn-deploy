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
eval "$(declare -f main | sed '1s/main/real_main/')"
main() {
    if [[ "$*" == 'k8s install' ]]; then
        echo "k8s:${OFFLINE_MODE}:${OFFLINE_REGISTRY}" >> "$CALLS"
        echo "prepared-runtime:${offline_infra_bootstrap:-false}" >> "$CALLS"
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
        self.assertIn('prepared-runtime:true', self.calls())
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
        self.assertIn('prepared-runtime:false', self.calls())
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

    def test_prepared_runtime_checks_cri_and_exact_local_images(self):
        script = '''source "$REPO/deploy.sh"
OFFLINE_REGISTRY=registry.test:5000
systemctl() { [[ "$*" == 'is-active --quiet containerd' ]]; }
containerd() {
    printf '[plugins."io.containerd.cri.v1.images".pinned_images]\\nsandbox = "%s"\\n' "$OFFLINE_REGISTRY/pause:3.9"
}
crictl() {
    if [[ "${*: -1}" == info ]]; then
        [[ "$FAILURE" != cri ]] || return 1
        printf '{"status":{"conditions":[{"type":"RuntimeReady","status":%s}]},"config":{"containerd":{"runtimes":{"runc":{"options":{"SystemdCgroup":%s}}}}}}\\n' "$READY" "$CGROUP"
    else
        printf 'checked:%s\\n' "${*: -1}"
        [[ "$FAILURE" != image ]]
    fi
}
kubeadm() {
    [[ "$*" == 'config images list --config ./fixture.yaml' ]] || return 1
    if [[ "$FAILURE" == public ]]; then echo registry.k8s.io/pause:3.9; return; fi
    printf '%s\\n' "$OFFLINE_REGISTRY/pause:3.9" "$OFFLINE_REGISTRY/etcd:3.5.15-0"
}
check_prepared_offline_runtime && check_offline_kubeadm_images ./fixture.yaml
'''
        for failure, expected in (('', 'checked:registry.test:5000/etcd:3.5.15-0'),
                                  ('cri', 'could not reach containerd CRI'),
                                  ('runtime', 'RuntimeReady=false'),
                                  ('cgroup', 'SystemdCgroup=true'),
                                  ('public', 'outside the offline registry'),
                                  ('image', 'Cannot pull required offline image')):
            with self.subTest(failure=failure):
                result = subprocess.run(['bash', '-c', script], capture_output=True, text=True,
                    env={**os.environ, 'REPO': str(ROOT), 'FAILURE': failure,
                         'READY': 'false' if failure == 'runtime' else 'true',
                         'CGROUP': 'false' if failure == 'cgroup' else 'true'})
                self.assertEqual(result.returncode == 0, not failure, result.stdout + result.stderr)
                self.assertIn(expected, result.stdout + result.stderr)
                if not failure:
                    self.assertEqual(result.stdout.count('checked:registry.test:5000/pause:3.9'), 1)

    def test_fresh_offline_infra_uses_prepared_runtime_without_installing_it(self):
        script = '''source "$REPO/deploy.sh"
# Keep this test independent of an existing cluster on the test host.
definition="$(declare -f main)"
admin_config=/etc/kubernetes/admin.conf
eval "${definition//"$admin_config"/"$ABSENT_ADMIN_CONF"}"
check_root() { :; }
prepare_infra_install() { :; }
check_prepared_offline_runtime() { echo validate-runtime; }
install_containerd() { echo configure-runtime; }
detect_package_manager() { :; }
install_kubernetes() {
    if [[ "$OFFLINE_MODE" == true ]]; then
        echo validate-kubernetes
        [[ "$FAILURE" != kubernetes ]]
    fi
}
helm() {
    if [[ "$FAILURE" == helm ]]; then return 1; fi
    echo v3.0.0
}
install_helm() { :; }
check_prerequisites() { :; }
reconcile_openbkn_firewall() { :; }
init_k8s_master() { echo "init:$1"; }
allow_master_scheduling() { :; }
install_cni() { :; }
wait_for_dns() { :; }
show_status() { :; }
kubectl() { return 1; }
AUTO_INSTALL_LOCALPV=false
AUTO_INSTALL_INGRESS_NGINX=false
AUTO_GENERATE_CONFIG=false
eval "$(declare -f main | sed '1s/main/real_main/')"
main() {
    if [[ "$*" == 'data-services install' ]]; then echo data-services; return 0; fi
    real_main "$@"
}
main "$@"
'''
        for flags, failure, expected, forbidden in (
            (['--offline'], '', 'validate-runtime\nvalidate-kubernetes\ninit:true\ndata-services', 'configure-runtime'),
            (['--offline'], 'kubernetes', 'validate-kubernetes', 'init:'),
            (['--offline'], 'helm', 'requires a working Helm binary', 'init:'),
            ([], '', 'configure-runtime\ninit:false\ndata-services', 'validate-runtime'),
        ):
            with self.subTest(flags=flags, failure=failure):
                result = subprocess.run(['bash', '-c', script, '_', *flags, 'infra', 'install'],
                    capture_output=True, text=True, env={**os.environ, 'REPO': str(ROOT),
                        'OFFLINE_MODE': 'false', 'FAILURE': failure,
                        'ABSENT_ADMIN_CONF': str(self.path / 'absent.conf')})
                self.assertEqual(result.returncode == 0, not failure, result.stdout + result.stderr)
                self.assertIn(expected, result.stdout + result.stderr)
                self.assertNotIn(forbidden, result.stdout)
