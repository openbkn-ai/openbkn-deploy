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

部署 OpenBKN 时，安装器会在平台部署完成后单独安装 `bkn-commerce-admin` Helm release。首次安装创建副本数为 0 的 StatefulSet，升级时保留当前副本数。安装电商样例时，Studio 将副本数调至 1，卸载样例时调回 0。样例安装阶段无需再次安装 Chart。

| 部署方式 | 启用条件 |
| --- | --- |
| 在线，使用远程 Chart | 版本清单提供 `releases.bkn-sample-studio.commerceAdminDigest` 或显式指定镜像摘要时，默认安装与 Studio 同版本的电商 Chart。 |
| 在线，使用本地 Chart | 在 `--charts_dir` 指定的目录中放入配套的 `bkn-commerce-admin-<版本>.tgz`。安装器优先查找与 Studio 指定版本匹配的包，找不到时按名称查找本地包。 |
| 离线（`--offline`） | 与在线使用本地 Chart 的要求相同。还需确保节点能从离线仓库获取对应镜像，或已预置相同引用的镜像。 |

默认无需设置启用变量。设置 `OPENBKN_COMMERCE_ADMIN_ENABLED=false` 可跳过电商安装，不会删除已有 release。如有运行中的电商样例，请先卸载样例。使用本地 Chart 时，若缺少电商包，安装器会告警并跳过电商功能，不会改从远程下载。电商 Chart 安装失败仅告警，修复后可重新执行产品安装。Studio 或共享数据库安装失败仍会报错。

电商镜像沿用 Studio 的 `image.registry` 和 `imagePullSecrets`，拉取策略为 `IfNotPresent`。镜像摘要优先使用 `OPENBKN_COMMERCE_ADMIN_DIGEST`，其次使用版本清单中的摘要。两者均未提供时，本地 Chart 使用自带的 `image.digest`。离线部署前请核对仓库路径和镜像摘要，避免首次启动样例时找不到镜像。

发行时从已验证的双架构镜像索引更新 `scripts/bkn-foundry.template.yaml` 中的 `commerceAdminDigest`，生成新版本清单时保留该字段，历史锁定版本不回填。直接使用 Helm 时，在 Studio 中设置 `commerceAdmin.enabled=true`，并在独立电商 Chart 中配置 `image.registry` 和 `image.digest`。

执行 `./deploy.sh foundry uninstall` 时，安装器先卸载目标命名空间中的 `bkn-commerce-admin`，再卸载 Studio 等服务。此步骤不依赖当前电商开关。请勿在同一命名空间下用相同的 release 名和 Chart 单独部署需要保留的电商服务。

集群内部 Service 直接提供免 Token 的业务接口。对外访问前请核对所用电商 Chart 的 Ingress 认证配置，避免未经授权的用户读写演示数据。

业务系统与样例共用 bkn-sample-database MariaDB 实例，使用 ecommerce_ops_zh_cn 逻辑库。Chart 在原数据库 Secret 中自动生成并保留 commerce-admin-password。业务容器只读取此键，应用账号仅有本库 SELECT、INSERT、UPDATE、DELETE 权限。若使用 sampleDatabase.existingSecret，须在该 Secret 中预先提供独立的 commerce-admin-password，不能与 mariadb-root-password 相同。卸载样例仅清理本次安装的账号和样例资源，保留共享实例与 Secret。

### Studio 业务系统入口

启用 Studio Ingress 且未指定独立入口时，电商 Chart 沿用 Studio 的 Ingress 类，创建同源入口 `/ecommerce-admin/`。

已有独立入口时，可将独立 HTTPS 站点转至同一发布命名空间内的 `bkn-commerce-admin:8000`，保留根路径、`/static/` 和 `/api/`。将该站点的源地址填入 `OPENBKN_COMMERCE_UI_ORIGIN`，例如 `https://commerce.internal`，对应 Studio 的 `commerceAdmin.uiOrigin`。指定有效的独立入口后关闭默认电商 Ingress。该地址不含路径、查询参数或凭证。

安装成功且持有电商服务记录后，Studio 展示“打开业务系统”。关闭 Studio Ingress 且未配置站点时隐藏该链接，后台行动仍使用集群内 Service。仅需本机调试时可使用 kubectl -n openbkn port-forward service/bkn-commerce-admin 8000:8000 并访问 http://127.0.0.1:8000。
