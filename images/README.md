# deploy/images

OCI image tarballs pre-loaded into k3s containerd before k3s starts.

k3s auto-imports any `*.tar` / `*.tar.gz` / `*.tar.zst` placed under
`/var/lib/rancher/k3s/agent/images/` at agent startup, so seeding the
host with these tarballs avoids the docker.io round-trip that breaks on
hosts where:

- DNS only returns `AAAA` records for `docker.io` / `cloudfront`
- IPv6 default route exists but packets can't reach the registry
- The kubelet/containerd Go resolver picks IPv6 first and stalls

`deploy/scripts/services/k3s.sh::_seed_k3s_system_images()` copies the
matching tarballs into `/var/lib/rancher/k3s/agent/images/` before
`curl ... | sh` runs the rancher k3s installer.

## Files

| File | Source | Why |
|------|--------|-----|
| `busybox-1.36.1.tar` | `docker.io/rancher/mirrored-library-busybox:1.36.1` | local-path-provisioner helper-pod; first-boot PVC provisioning hangs without it on broken-DNS hosts |

## Refresh

The tarballs are multi-arch (`linux/amd64` + `linux/arm64`). Re-export
from any k3s host that has the image cached:

```bash
sudo k3s ctr -n k8s.io images pull --platform linux/amd64 \
  docker.io/rancher/mirrored-library-busybox:1.36.1
sudo k3s ctr -n k8s.io images pull --platform linux/arm64 \
  docker.io/rancher/mirrored-library-busybox:1.36.1
sudo k3s ctr -n k8s.io images export \
  --platform linux/amd64 --platform linux/arm64 \
  busybox-1.36.1.tar \
  docker.io/rancher/mirrored-library-busybox:1.36.1
```

The export format is OCI image index (manifest list), which k3s loads
correctly per node architecture on startup.

## 电商业务系统（可选）

在线安装时，部署程序读取产品版本清单中 `releases.bkn-sample-studio.commerceAdminDigest` 的双架构索引摘要。带有此字段的版本默认启用电商服务，无需设置环境变量。首次部署创建零副本 StatefulSet，安装样例时才拉取镜像并启动。升级时保留现有副本数。未声明摘要的历史清单仍沿用原行为。显式关闭可设置 `OPENBKN_COMMERCE_ADMIN_ENABLED=false`，如有运行中的样例，应先卸载样例。

电商是在线安装的可选功能。无效的镜像配置会跳过电商服务，无效的站点地址仅隐藏入口。平台完成部署后，单独安装与 Sample Studio 同版本的 bkn-commerce-admin Chart。失败仅告警，不重试主模块，不接管已有的同名资源。共享数据库或 Studio 本身失败依然会报错。修复后重新执行在线安装即可重试电商功能。

电商镜像沿用 Studio 的 `image.registry`，默认使用 `swr.cn-east-3.myhuaweicloud.com/openbkn-ai`。选择其他仓库前应同步同一摘要。在线使用 `IfNotPresent` 并继承 `imagePullSecrets`。仅在覆盖版本时需要 `OPENBKN_COMMERCE_ADMIN_DIGEST`。直接使用 Helm 时在 Studio 设置 `commerceAdmin.enabled=true`，在独立 Chart 中设置 `image.digest`。

发行时从已验证的镜像索引更新 `scripts/bkn-foundry.template.yaml`，生成新版本清单时保留该字段，并选择具备电商能力的 bkn-sample-studio Chart 及配套安装器。历史锁定版本不回填。

离线安装使用 `--offline`，或保留旧版预置方式并省略在线摘要。若同时指定摘要，必须与预置引用一致。直接使用 Helm 时仅设置 `commerceAdmin.enabled=true` 和完整的 `commerceAdmin.image` 引用。不要同时设置 digest 与 image。

在授权的产品发行包中放入 bkn-samples/tools/ecommerce_admin 生成的 images/commerce-admin.tar 和 images/commerce-admin.ref。每个可调度节点均需在安装前导入该镜像。K3s 单机安装沿用 images/*.tar 预置机制。升级的集群需核对每个节点实际解析的镜像摘要。离线模式使用 Never 拉取策略。

电商管理系统通过集群内部 Service 直接提供免 Token 的业务接口。电商 Ingress 不限制来源 IP，任何能访问入口的人均可读写演示数据。OpenBKN 自身的登录与授权保持不变。

业务系统与样例共用 bkn-sample-database MariaDB 实例，使用 ecommerce_ops_zh_cn 逻辑库。Chart 在原数据库 Secret 中自动生成并保留 commerce-admin-password。业务容器只读取此键，应用账号仅有本库 SELECT、INSERT、UPDATE、DELETE 权限。若使用 sampleDatabase.existingSecret，须在该 Secret 中预先提供独立的 commerce-admin-password，不能与 mariadb-root-password 相同。卸载样例仅清理本次安装的账号和样例资源，保留共享实例与 Secret。

离线预置仍需显式设置 OPENBKN_COMMERCE_ADMIN_ENABLED=true。

### Studio 业务系统入口

在线部署沿用 Studio 的 Ingress 类，在独立的电商 Chart 中创建同源入口 `/ecommerce-admin/`。

已有独立入口时，可将独立 HTTPS 站点转至同一发布命名空间内的 bkn-commerce-admin:8000，保留根路径、/static/ 和 /api/。将该站点的源地址填入 OPENBKN_COMMERCE_UI_ORIGIN，例如 https://commerce.internal。产品 Chart 对应 commerceAdmin.uiOrigin。在线部署指定独立入口后关闭默认电商 Ingress。该地址不含路径、查询参数或凭证。

安装成功且持有电商服务记录后，Studio 展示“打开业务系统”。关闭 Studio Ingress 且未配置站点时隐藏该链接，后台行动仍使用集群内 Service。仅需本机调试时可使用 kubectl -n openbkn port-forward service/bkn-commerce-admin 8000:8000 并访问 http://127.0.0.1:8000。
