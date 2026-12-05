# OpenBKN 部署

中文 | [English](README.md)

一键将 **OpenBKN** 部署到单节点 Kubernetes 集群。

本仓库提供脚本安装 OpenBKN 及其依赖，包括 Kubernetes、基础设施服务和数据服务。

MariaDB 与 OpenSearch 的单文件备份、跨环境恢复及首次快照目录配置，见 [备份恢复操作说明](BACKUP.zh.md)。命令入口为 `deploy.sh backup check|run` 和 `deploy.sh restore check|run`。

**平台说明：** **Linux** 是推荐且文档最完整的目标环境（`preflight.sh`、k3s/kubeadm、数据服务等）。**macOS** 仅作**本机开发/验证**可选方案（Docker + kind + `dev/mac.sh`），详见 **[Mac 安装（开发向）](dev/README.zh.md)**（[English](dev/README.md)），**不能**替代 Linux 上的生产安装。

[![License](https://img.shields.io/badge/license-Apache%202.0-blue.svg)](../LICENSE.txt)

## 商业版安装

社区版继续使用 `openbkn install`，原有流程不变；商业版使用 `openbkn-ee install`。专业版和企业版安装相同的商业服务，功能由运行时 License 控制。旧的 `openbkn install --commercial-manifest=...` 保留兼容，但同样遵守下面的商业安装规则。新入口不接管旧 `openbkn-ee.sh` 安装环境。

不带 `--latest` 时为离线安装，必须通过 `--charts_dir=<目录>` 指定完整的本地 Chart 包；不会查询最新版本或下载缺少的 Chart。Chart 包的版本及内容必须与社区清单和商业清单匹配。镜像仓库可用模块参数 `--registry=<host[:port]>` 指定，也兼容放在模块名前的 `--offline=<host[:port]>`；省略时沿用社区离线仓库配置 `OFFLINE_REGISTRY`，默认 `registry.openbkn.ai:5000`。必须提前将全部镜像同步到该仓库。商业部署清单位于本仓库 `commercial/0.2.2/commercial-manifest.json`，锁定商业镜像和 Chart 版本，并引用同目录的 `values/` 和 `runtime-profile.json`；请保留目录结构。商业部署数据、生成、打包和安装脚本均由 `openbkn-deploy` 维护，不依赖旧 EE 部署目录。默认根据 `--version` 或最新内置平台清单选择同版本商业清单，并使用商业清单 `platformVersion` 对应的内置社区清单；也可用 `--commercial-manifest` 和 `--version_file` 显式指定，两份清单的平台版本须一致。交付包中的清单路径与仓库不同，请按下方打包说明显式指定。安装主机需要 Python 3 和 PyYAML。

使用内置清单和默认离线镜像仓库时，最简命令是：

```bash
sudo bash ./deploy.sh openbkn-ee install --charts_dir=/opt/openbkn/charts
```

指定交付清单和镜像仓库：

```bash
sudo bash ./deploy.sh openbkn-ee install \
  --registry=registry.example:5000 \
  --version_file=/opt/openbkn/community/openbkn.yaml \
  --charts_dir=/opt/openbkn/charts \
  --commercial-manifest=./commercial/0.2.2/commercial-manifest.json
```

开发测试使用 `--latest`，根据当前检出的 `main` 或 `release/X.Y.Z` 分支查询社区及商业 Chart、商业镜像，并在安装前锁定和打印本次选择的版本。镜像仓库默认 SWR，也可通过 `--registry` 指定。此时 `--charts_dir` 可选，用作缓存：只复用与解析结果匹配的包，缺少时从清单配置的 Chart 仓库下载。镜像仓库参数不改变 Chart 仓库：

```bash
sudo bash ./deploy.sh openbkn-ee install --latest \
  --registry=swr.cn-east-3.myhuaweicloud.com \
  --commercial-manifest=./commercial/0.2.2/commercial-manifest.json
```

也可以在执行安装的用户环境中同时设置 `SWR_USER` 和 `SWR_PASSWORD`。安装器用临时认证文件查询镜像，并在目标命名空间创建 `openbkn-commercial-pull` Secret，为商业工作负载注入引用；Helm Hook 使用的默认 ServiceAccount 会追加该 Secret，保留已有引用。已有同名 Secret 内容不一致时停止，不会自动覆盖。凭据文件仅保存在安装临时目录，退出后清理。省略这两个变量时，继续使用已有 `skopeo login` 和用户自行配置的拉取凭据。使用 `sudo` 时需确保变量传入 root 环境。

```bash
export SWR_USER='仓库用户名'
read -rsp '仓库登录密钥: ' SWR_PASSWORD; echo
export SWR_PASSWORD
sudo --preserve-env=SWR_USER,SWR_PASSWORD bash ./deploy.sh \
  openbkn-ee install --latest --registry=swr.cn-east-3.myhuaweicloud.com \
  --commercial-manifest=./commercial/0.2.2/commercial-manifest.json
unset SWR_PASSWORD
```

需要 Git 检出、`skopeo`、可访问清单对应的 GHCR Chart 仓库和选定的镜像仓库。未提供环境变量时，私有仓库需先为**运行安装命令的用户**配置 `skopeo login` 凭据。商业 Chart 的版本线必须与商业清单的 platformVersion 一致，release 分支还须与该版本一致；镜像必须有匹配分支和 Chart 版本线的时间戳标签；缺失或无权查询时安装会停止。可选的 `--version_file` 用作组件组成模板，其版本由 `--latest` 重新解析。该模式用于开发测试，版本按组件分别选择，不能证明跨组件兼容性；完全离线交付使用固定清单。

当前商业清单暂不安装或升级 `kb-api`，也不需要为它提供对象存储配置；集群中已有的知识库不会被卸载。`--commercial-values` 仍可按 release 名称提供其他商业组件的环境配置。

商业清单是商业组件的版本来源，直接维护其 Chart 版本、镜像 tag、values 和消费者关系。需要制作 RC 或预览清单时，使用本仓库脚本生成独立交付目录（不读取旧 EE 清单或 Chart lock）：

```bash
python3 scripts/gen-commercial-manifest.py \
  --manifest=commercial/0.2.2/commercial-manifest.json \
  --out=/tmp/openbkn-commercial-preview \
  --image-tag=bkn-backend=0.2.2-main.example
```

准备好全部本地 Chart 后，可打包安装器、商业清单及配置、配套社区清单和 Chart：

```bash
python3 scripts/pack-commercial.py \
  --manifest=commercial/0.2.2/commercial-manifest.json \
  --community=release-manifests/0.2.2/openbkn.yaml \
  --charts-dir=/opt/openbkn/charts \
  --out=/tmp/openbkn-commercial-0.2.2.tar.gz
```

打包只读取本地文件，不下载 Chart、不访问或同步镜像仓库；镜像应提前同步到内网仓库。将数据服务 Chart 一并放入 `--charts-dir`。压缩包根目录为 `openbkn-commercial/`，解压后安装参数使用 `--version_file=./community.yaml --charts_dir=./charts --commercial-manifest=./commercial/commercial-manifest.json`，并指定实际离线仓库和环境配置。

知识库相关配置示例暂时保留在 `commercial/0.2.2/values/`，当前清单不会使用它们。不要把镜像坐标放入环境配置；版本以交付清单为准。

镜像路径约定为 `<registry>/openbkn-ai/...`（社区）和 `<registry>/openbkn-ai-ee/...`（商业）。Chart 中跟随主镜像 registry 的第三方镜像也须同步至最终渲染的路径，例如 bkn-safe 的 postgres、Hydra 依赖可能位于商业命名空间。私有仓库使用事先准备的拉取凭据，可通过每个 release 的 `imagePullSecrets` 配置。独立指定镜像的子容器、hook 或可选解析服务也必须配置为内网地址。

新入口在基础设施引导前检查全部应用 Chart 的文件及内部版本；应用 Helm 更新前渲染所有计划内 release，拒绝容器镜像指向内网仓库以外的地址。此检查不证明仓库中存在镜像、架构正确或凭据可用，仍须事先完成镜像同步和节点拉取验证。缺资源或配置时不会回退到公网；支持开发测试用 `--latest`；不能与 `--image-tag` 或 `--runtime-profile` 同时使用。

后续重装或升级须再次提供对应版本的两份清单、Chart 和商业参数；安装器保留 Helm 用户配置、环境变量及持久密钥。商业配置默认值随交付更新，自定义值优先保留；本次显式提供的 `--commercial-values` 可更新已有自定义值。使用过的 Eval 密钥缺失或损坏时停止并要求恢复。安装部分失败可修复后重跑；不提供自动降级或数据库回滚。新入口只用于 `install`，不会扩展现有卸载命令。

## 企业能力的部署描述

企业包通过 `--runtime-profile=<JSON>` 为社区安装器提供每个服务的配置、镜像坐标和持久密钥要求。安装器不内置企业工具定义，也不执行部署描述中的脚本。

```bash
bash ./deploy.sh -y openbkn install --version=0.2.2 \
  --runtime-profile=/path/to/enterprise-bundle/eval-runtime-profile.json
```

安装前先使用当前 Chart 渲染并核对配置支持。首次创建持久密钥；升级、重装复用已有密钥。已在使用的密钥缺失、损坏或与运行配置冲突时，安装停止并要求恢复，不生成替代密钥。运行中的手工配置补丁会合入 Helm 值；密钥统一转为 Secret 引用，服务地址和显式关闭状态保留。

选中的部署描述保存在目标命名空间的 `openbkn-runtime-profile` Secret。后续同版本的普通 `openbkn install` 自动沿用；跨平台版本升级需要对应的新部署描述，防止覆盖成社区镜像。已有其他扩展提供者时拒绝覆盖。企业镜像的拉取凭据沿用集群既有配置；数据库仍由平台迁移器管理。

部署描述只指定企业镜像仓库，不长期固定 tag。发布版安装采用各 Chart 默认的镜像 tag；`--latest` 在本次安装中为企业镜像选择当前分支最新的带时间戳构建（有企业镜像时需安装 `skopeo`）；`--image-tag=TAG` 只指定本次安装中描述管理的企业镜像，社区镜像继续使用所选 Chart。复用旧描述时会去掉旧的固定 tag。`main` 的兼容性依据本次选出的企业镜像所对应 Chart 的发布版本判断；跨发布版本仍需匹配的新描述。

部署描述的 `valueEnv` 将 Helm 值路径（支持 `licenseHub.url` 这样的嵌套路径）映射到容器环境变量。非独占映射保留 Helm 值和运行中环境变量中的自定义字面值；仍由部署描述管理的默认值随新版描述更新。扩展提供者的独占保护继续由 `exclusiveValues` 控制。
非独占映射为空字符串或 null 时使用部署描述的默认值；空的运行环境变量不会清空已有非空 Helm 自定义值。安装器读取不带 `--all` 的用户 Helm 值，不会把 Chart 默认值当成用户覆盖项。
切换到新企业包时，即使平台版本相同，也应通过 `--runtime-profile` 传入新包的部署描述。不传入时仅复用已保存的描述，不会获取新版企业配置。


## Linux：默认 `k8s`（kubeadm）与可选 k3s

**`KUBE_DISTRO` 默认为 `k8s`**（包管理安装 Kubernetes + 单节点 **kubeadm**）。**k3s** 为可选的更轻的单节点栈。若已用 `deploy.sh k3s install` 装好集群，后续的 **`preflight.sh`** / **`openbkn`** 请保持 distro 一致：在子模块名前加 **`--distro=k3s`**，或 **`export KUBE_DISTRO=k3s`**，否则 `preflight` 可能报 k3s 与 kubeadm 路径不一致，bootstrap 行为也容易对不上。

### kubeadm / `KUBE_DISTRO=k8s`（默认）

单节点 kubeadm 流程为 **`bash ./deploy.sh k8s install`**（`deploy/scripts/services/k8s.sh`）。若 `kubectl` 已可用，`ensure_k8s` 会跳过重复安装；随后 **`ensure_platform_prerequisites`** 会安装随平台一起交付的 **data-services**（MariaDB、Redis、Kafka、OpenSearch 等），再装 Core。**macOS kind** 不写宿主机 kubeadm：**`OPENBKN_SKIP_PLATFORM_BOOTSTRAP` 下，`openbkn install` 会先跑与 `data-services install` 相同的 Helm 数据层**，见下文 macOS。历史写法 **`kubeadm`** 仍可作为 **`k8s`** 的别名。

**`deploy.sh` 全局参数**（`--distro`、`-y`、`--force-upgrade`、`--config` 等）必须写在**子模块名之前**。正确：`bash ./deploy.sh --distro=k3s openbkn install`。错误：`bash ./deploy.sh openbkn install --distro=k3s`（末尾的 `--distro` 不会按全局参数解析）。不想改命令顺序时可用：`export KUBE_DISTRO=k3s` 再执行 `bash ./deploy.sh openbkn install`。

```bash
bash ./deploy.sh k8s install
bash ./deploy.sh openbkn install
```

### k3s（可选 — 轻量单节点）

使用官方 k3s 安装脚本（禁用 Traefik；仍会安装 **ingress-nginx** 以保持与现有 chart/accessAddress 一致）。可通过 `K3S_INSTALL_URL`、`INSTALL_K3S_VERSION`、`INSTALL_K3S_MIRROR` 等环境变量切换镜像或版本。

```bash
cd openbkn-deploy

bash ./deploy.sh k3s install

# 与 k3s 对齐 distro，供 preflight 与平台 bootstrap 使用：
bash ./deploy.sh --distro=k3s openbkn install
# 或：export KUBE_DISTRO=k3s && bash ./deploy.sh openbkn install
```

查看状态：`bash ./deploy.sh k3s status`；卸载：`bash ./deploy.sh k3s uninstall`。

### `accessAddress` 与 Kubernetes API（`kubeconfig`）

**安装配置里的 `accessAddress`** 是用户通过 Ingress 访问的 **HTTP(S) 基址**（常见为公网 IP 或域名，端口 **80/443**），与 **`kubectl` / `helm` 连接控制面（6443）** 的方式**无关**。

在 **与 k3s 同一台 Linux 主机** 上跑 **`kubectl` / `helm`** 时，请使用 **`/etc/rancher/k3s/k3s.yaml`**（拷贝到 `~/.kube/config` 并修正属主后，通常 **`server: https://127.0.0.1:6443`**）。**不要**仅为「统一成公网」而把 API 的 `server:` 改成弹性公网 IP：未正确开放 **6443**、未配 **tls-san** 或存在 **回环/NAT（hairpin）** 时，很容易出现 **`dial tcp …6443: i/o timeout`**。若从**机房外**管理集群，再在确认安全组与证书的前提下使用可访问的 `server:`。

### macOS（可选 — 本机 kind 开发）

**仅供 Mac 上做验证；正式安装请以本文 Linux 章节为准。** 本机用 **kind** 起 Kubernetes，不在 Mac 上跑 `preflight.sh` / `k3s install`。**`mac.sh` 设置 `OPENBKN_SKIP_PLATFORM_BOOTSTRAP`**。**`openbkn install` 会先执行 `ensure_data_services`**（与单独跑 `data-services install` 一致：MariaDB、Redis、Kafka、OpenSearch）；**`mac.sh` 默认 `AUTO_INSTALL_INGRESS_NGINX=false`**，避免重复装 ingress。需要跳过自带数据层时使用 **`OPENBKN_SKIP_DATA_SERVICES_BUNDLE=true`**（高级用法 / 外接中间件）。仍可单独执行 **`data-services install`** 只做数据层或刷新。**Apple Silicon：** kind 节点为 **arm64**；**步骤见 [dev/README.zh.md](dev/README.zh.md)。**

```bash
cd openbkn-deploy   # 仓库根目录
bash ./dev/mac.sh doctor
# 可选：用 Homebrew 补全缺失工具 — bash ./dev/mac.sh doctor --fix（或 -y doctor --fix 跳过确认）
bash ./dev/mac.sh cluster up
bash ./dev/mac.sh openbkn install       # 全量含必选 bkn-safe（认证已启用）；前置自动装 data-services（与 data-services install 相同）
# 可选：bash ./dev/mac.sh data-services install   # 仅数据层 / 刷新
# 可选：bash ./dev/mac.sh openbkn download
# 可选：bash ./dev/mac.sh onboard；需非交互时在命令前加 -y
```

默认配置：`dev/conf/mac-config.yaml`。`isf` 会转调 `deploy.sh` —— 见 [dev/README.zh.md](dev/README.zh.md)。

### docker compose（可选 — 不用 Kubernetes 的单机栈）

不需要 k8s / Helm：`compose/` 提供一组 compose 文件，在单台主机上起同一套服务（网关、中间件、认证、全部业务服务）。
服务名与端口和 `charts/` 保持一致，chart 里由 `{{ .Values.* }}` 渲染的配置已展开成静态文件。面向**本地 / 单机 / 内网验证**，
不是生产方案；数据保存在本机 Docker volume 中。

```bash
cd compose
cp .env.example .env        # 按需修改 PUBLIC_BASE_URL 与密码
docker compose up -d
docker compose ps           # 全绿后访问 http://localhost:8080（初始账号 admin / 111111）
```

可选栈：`-f docker-compose.trace.yml`（BKN Trace）、`-f docker-compose.sandbox.yml --profile sandbox`（沙箱控制面，需宿主 `docker.sock`）。
详见 [compose/README.zh.md](compose/README.zh.md)。`OPENBKN_VERSION` 默认 `0.2.1`（与当前已上架镜像一致）。

## 🚀 Quick Start

### 主机前置条件

安装命令需要以 `root` 用户执行，或通过 `sudo` 执行。

```bash
# 1. 关闭防火墙
systemctl stop firewalld && systemctl disable firewalld

# 2. 关闭 Swap
swapoff -a && sed -i '/ swap / s/^/#/' /etc/fstab

# 3. 调整 SELinux（脚本可处理，但建议预先设为宽松）
setenforce 0

# 4. 安装 containerd.io
dnf install containerd.io
```

### 保留 firewalld（可选）

默认流程沿用关闭主机防火墙的兼容模式。若必须保留或重新开启 `firewalld`，在安装前显式启用 OpenBKN 的规则收敛；脚本会启动并设为开机启动 `firewalld`，只开放实际 Ingress 的 HTTP/HTTPS 端口，将实际 Pod/Service 网段和已发现的 CNI 接口放入内部 `trusted` 区域。Kubernetes API 默认仅允许节点自身访问，`6443` 不对公网开放。

```bash
export OPENBKN_FIREWALL_ENABLED=true
# 仅远程管理集群时才设置；多个网段以逗号分隔。
# export K8S_API_ALLOWED_CIDRS="10.10.0.0/16,192.168.1.50/32"
bash ./deploy.sh openbkn install
```

Ingress 端口从已安装 Controller 的 `hostPort` 或 `nodePort` 读取，因此会适配 `INGRESS_NGINX_HTTP_PORT`、`INGRESS_NGINX_HTTPS_PORT` 的自定义值；每次安装或升级都会重新收敛规则。

启用状态会持久化在 `/etc/openbkn-deploy/firewall-enabled`。后续升级即使不再设置 `OPENBKN_FIREWALL_ENABLED`，也会继续使用并收敛 OpenBKN 的防火墙规则；若本次显式设置为 `false`，则本次执行跳过防火墙管理。使用 `OPENBKN_FIREWALL_ENABLED=forget` 可永久取消 OpenBKN 托管状态，但不会关闭 firewalld 或删除已有规则。

### 安装 OpenBKN

```bash
# 1. 克隆仓库
git clone https://github.com/openbkn-ai/deploy.git openbkn-deploy
cd openbkn-deploy

# 2.（推荐）装机前体检 / 修复
sudo bash ./preflight.sh                # 仅检查（默认）
sudo bash ./preflight.sh --fix          # 检查 + 交互修复
sudo bash ./preflight.sh --fix -y       # 全部自动确认修复
sudo bash ./preflight.sh --list-fixes   # 预览将会执行哪些修复，不改任何东西
sudo bash ./preflight.sh --help         # 全部参数（--role、--skip、--report、--output=json 等）
# 默认体检对齐 k8s/kubeadm；走单节点 k3s 时用：sudo bash ./preflight.sh --distro=k3s
#（与 deploy 共用环境变量 KUBE_DISTRO=k3s）

# 3. 安装 OpenBKN（同时安装 install-status 运维页）
# 默认启用容器日志查看；安装成功返回前会等待 install-status 就绪。
sudo bash ./deploy.sh openbkn install
# 默认走 kubeadm（k8s）。若改用单节点 k3s（--distro 须写在 openbkn 之前）：
# sudo bash ./deploy.sh --distro=k3s openbkn install
# 或：export KUBE_DISTRO=k3s；再执行上面的安装命令
# 脚本会交互式提示输入访问地址，并自动检测 API Server 地址。

# 或显式指定地址（跳过交互提示）：
#   --access_address       客户端访问 OpenBKN 服务的地址（可以是 IP 或域名）
#   --api_server_address   K8s API Server 绑定的本机网卡 IP（必须是真实的网卡地址）
#                          新建 kubeadm 集群时也用于本机控制面和本地 etcd 地址
sudo bash ./deploy.sh openbkn install \
  --access_address=<你的IP> \
  --api_server_address=<你的IP>

# 如果 `--access_address` 里带了端口，脚本在安装 ingress-nginx 时会把它
# 用到对应协议的 ingress 端口上（例如 https://...:8443 会更新 HTTPS 端口，
# http://...:8080 会更新 HTTP 端口）。

# （可选）自定义 ingress 端口（默认 80/443）：
export INGRESS_NGINX_HTTP_PORT=8080
export INGRESS_NGINX_HTTPS_PORT=8443
# 修改后请重新执行同一个安装命令；脚本现在会检测端口漂移并升级
# 已存在的 ingress-nginx release。

# 4.（推荐）安装后引导
#    注册 LLM + embedding（已有则跳过）；只有当默认 embedding 实际变更时才会 patch BKN ConfigMap；
#    在全量（bkn-safe）安装下还会创建业务用户 `test`、把 `openbkn admin role list` 中所有角色都挂上、
#    切换 `openbkn` 到该用户身份。
sudo bash ./onboard.sh        # 交互模式
sudo bash ./onboard.sh -y     # 非交互模式（按默认）
sudo bash ./onboard.sh --help # 全部参数（--config=models.yaml、--enable-bkn-search 等）
```

> 服务安装完成后，deploy 会自动将内置 MinIO 的 `bkn-oss` 桶注册为默认对象存储（`minio-default`）。此步骤需要 Kubernetes 权限，不需要平台 admin 登录，已有启用的默认存储时会跳过。初始化失败只输出警告和重试命令，不影响平台安装结果；onboard 也会重试同一初始化。可通过 `OSS_DEFAULT_BUCKET` / `OSS_DEFAULT_STORAGE_NAME` 自定义，设置 `ONBOARD_SKIP_OSS_STORAGE=true` 可在两个流程中跳过。每次 Kubernetes 就绪等待默认 120 秒，可通过 `OSS_STORAGE_READY_TIMEOUT` 修改。

> **为什么要 `sudo`？** `onboard.sh` 会读 `$HOME/.openbkn-ai/config.yaml`（由 `sudo deploy.sh` 写到 `/root/.openbkn-ai/` 下）并把 `bkn` 认证 token 写到 `$HOME/.bkn`。不加 `sudo` 会回退到仓库内模板 `conf/config.yaml`，可能解析出和安装时不一致的 access URL。**macOS 开发路径**（`bash ./dev/mac.sh onboard`）**不需要** `sudo`。脚本启动时也会打印这条提示；可用 `ONBOARD_SUDO_HINT_DISABLED=1` 关闭。

> 完整的 preflight / onboard 流程与 Mermaid 流程图见 [help/zh/install.md — Post-install：`onboard.sh`](../help/zh/install.md#post-installonboardsh安装后引导)。

> **`onboard.sh` 终端输出为英文**。种子 admin 首次登录强制改密；onboard 会在凭据登录前自动清除（自助 `/api/safe/v1/auth/change-password`）。说明见 [`dev/README.zh.md`](../dev/README.zh.md)。产品文档 [`help/zh/install.md`](../help/zh/install.md)、[`help/en/install.md`](../help/en/install.md)。

### 开发/测试：选择 chart 版本（`--version_file`）

组合模板中明确指定的 chart 版本会被保留，并检查该版本已存在于 GHCR；
`main` 占位符仍按分支、稳定版和主线的既有规则解析。样例服务固定使用
`0.1.0-main.20261013062625.shaafa25ac`，包含动态卸载修复 #125（通过 #130
同步到 0.2.0），对应 chart 已固定服务镜像摘要。编制 0.2.0 正式发布清单时
应保留此组件版本；刷新样例目录不会更新服务镜像。

正式安装会在提交进仓库的 manifest（`release-manifests/0.1.5/openbkn.yaml`）里
**钉死**各 chart 版本 —— 即 lockfile，可复现。

**开发/测试**通常想要最新构建，而 CI 只会重新发布某分支**实际改动到**的组件。
`scripts/gen-dev-manifest.sh` 会从 GHCR 逐 chart 解析版本，生成一份 manifest，
用 `--version_file` 传入安装：

```bash
# 最新 stable —— 每个 chart 取最高干净 semver（如 0.1.0）
./scripts/gen-dev-manifest.sh --out=/tmp/m.yaml

# 测某分支 —— 该分支重建过的组件用分支构建；其余回退到最新 stable，
# 再回退到 --base 分支（默认 main）
./scripts/gen-dev-manifest.sh --branch=fix/my-thing --out=/tmp/m.yaml

# 用生成的 manifest 安装
sudo bash ./deploy.sh --distro=k3s openbkn install --version_file=/tmp/m.yaml
```

逐 chart 解析（stable 优先）：`--branch` 最新构建 → 最新 stable → `--base` 最新构建 → 报错。
release 分支先全量构建，之后只更新有改动的 chart。生成的 manifest 会逐 chart 标注
来源（`branch` / `stable` / `base`）。需要 `python3`；详见 `./scripts/gen-dev-manifest.sh -h`。

要安装**当前检出分支的最新构建**，在 `main` 或 `release/X.Y.Z` 上使用 `--latest`。
release 分支逐 chart 取最新 `X.Y.Z-release.<日期>.sha…` 构建；缺少分支构建时
回退到最新 stable，再回退到 main。其他分支或 detached HEAD 会报错：

```bash
./scripts/gen-dev-manifest.sh --latest --out=/tmp/m.yaml
```

> macOS 注意：系统自带 `python3` 可能缺 CA 证书，导致逐 chart 静默解析成 `NOT FOUND`。
> 设 `SSL_CERT_FILE=/etc/ssl/cert.pem`（或 `pip install certifi`）。`--latest` 从本仓库
> checkout 读取分支名，需检出 `main` 或 `release/X.Y.Z`。

### 受限网络安装（国内 / 连不上 docker.io / GHCR 拉取慢）

集群连不上 `docker.io` 或拉不动 GHCR 镜像层（read timeout）时，`openbkn install` 支持
三个参数，让**脚本自己处理**——无需手动 `crictl pull`/重打 tag：

- **`--registry=<swr / ghcr / host/ns>`** —— **BKN 镜像**以及内置 **数据服务 / ingress** 镜像的 registry（`--set image.registry` 的糖）。`swr` → `swr.cn-east-3.myhuaweicloud.com/openbkn-ai`，`ghcr` → `ghcr.io/openbkn-ai`。优先级：显式 `--set image.registry=…` > `--registry` > `--config` YAML 里已有的 `image.registry`（尊重，如 `dev/conf/mac-config.yaml`）> 默认 `swr`（当配置文件未设置 `image.registry` 时）。SWR 与 GHCR 同步同样的 `…-main.<日期>.sha…` 构建 tag。
- **`--dockerhub-mirror=<auto / host / off>`** —— **第三方镜像**（otel/hydra/postgres/minio）的 containerd `docker.io` mirror。写 `/etc/containerd/certs.d/docker.io/hosts.toml`（需 root + containerd 配了 `config_path` certs.d；否则告警跳过、不报错）。**默认 `auto`** —— 探测候选列表，选第一个能经 mirror（`?ns=docker.io`）协议服务本栈 docker.io 镜像的（标志镜像 `oryd/hydra`；`docker.m.daocloud.io` 对带 namespace 的仓库会 403，所以固定默认不安全）。传 host 钉死某个（如 `docker.1panel.live`）；`off` 关闭。候选列表可用 `OPENBKN_DOCKERHUB_MIRROR_CANDIDATES` 覆盖。
- **`--latest`** —— 没给 `--version_file` 时安装本仓库当前 `main` 或 `release/X.Y.Z` 分支的最新构建（需 `git`）。

```bash
# 最新构建 + BKN 镜像走 SWR + docker.io 第三方走默认 mirror：
sudo bash ./deploy.sh openbkn install --latest --registry=swr

# 或用预生成的 manifest（如在开发机生成，目标机无 git）：
sudo bash ./deploy.sh openbkn install --version_file=/tmp/m.yaml --registry=swr
```

> 手工把 BKN 镜像搬进离线集群：0.1.5 起发布的版本都带单架构 tag
> `<image>:<version>-amd64` 与 `<image>:<version>-arm64`（更早的版本只有多架构的
> `<image>:<version>`）。在任意机器上按目标节点架构 `docker pull` 其一（不用 `--platform`，
> 不用 skopeo），打回不带后缀的版本 tag，再导入节点的 containerd（k3s 上用 `k3s ctr`）：
>
> ```bash
> docker pull ghcr.io/openbkn-ai/bkn-backend:0.1.5-arm64
> docker tag  ghcr.io/openbkn-ai/bkn-backend:0.1.5-arm64 ghcr.io/openbkn-ai/bkn-backend:0.1.5
> docker save ghcr.io/openbkn-ai/bkn-backend:0.1.5 -o bkn-backend.tar
> # 目标节点上：
> ctr -n k8s.io images import bkn-backend.tar
> ```

> 提交的迁移会修复 DB schema 漂移（如 `vega-backend` 0.9.x），但只在 **data-migrator
> pre-install job 运行时**生效——即走 `openbkn install`，不是裸 `kubectl set image`。

### 资源配置

可通过环境变量设置所有 Core 服务的 Kubernetes 资源请求和限制：

```bash
# 设置 CPU 和内存请求
OPENBKN_CORE_REQ_CPU=200m OPENBKN_CORE_REQ_MEM=512Mi \
  sudo bash ./deploy.sh openbkn install

# 设置完整的资源限制
OPENBKN_CORE_REQ_CPU=200m OPENBKN_CORE_REQ_MEM=512Mi \
  OPENBKN_CORE_LIM_CPU=2 OPENBKN_CORE_LIM_MEM=2Gi \
  sudo bash ./deploy.sh openbkn install
```

| 环境变量 | 说明 | 示例值 |
| --- | --- | --- |
| `OPENBKN_CORE_REQ_CPU` | CPU 请求值（requests） | `200m`, `1` |
| `OPENBKN_CORE_REQ_MEM` | 内存请求值（requests） | `512Mi`, `1Gi` |
| `OPENBKN_CORE_LIM_CPU` | CPU 限制值（limits） | `2`, `4` |
| `OPENBKN_CORE_LIM_MEM` | 内存限制值（limits） | `2Gi`, `4Gi` |

> **注意**：
> - 这些变量默认为空，不设置时使用 Helm Chart 的默认值
> - k3s 模式下默认会设置轻量级资源配置（CPU 请求 100m，内存请求 128Mi），可通过上述环境变量覆盖
> - 设置会统一应用到所有 bkn-core 的 release

### OpenSearch 分片上限

随平台安装的 OpenSearch 为单节点。OpenSearch 自身默认每个节点最多 1000 个打开的分片；达到上限后无法再创建索引，依赖新建索引的功能会失败（例如确认知识库模型）。安装脚本按 `OPENSEARCH_MAX_SHARDS_PER_NODE`（默认 `3000`）在 `opensearch.yml` 中写入 `cluster.max_shards_per_node`：

```bash
OPENSEARCH_MAX_SHARDS_PER_NODE=5000 sudo bash ./deploy.sh opensearch install
```

> **容量说明**：
> - 每个知识库项目为每种对象、关系和证据类型各保留一个索引，约 15-20 个；目前每个索引占一个分片。因此默认的 3000 在平台自身索引之外，约可容纳 140 个这样的项目。
> - 每个打开的分片都会占用 OpenSearch 堆内存。上限调到远高于默认值时，请同时用 `deploy.sh opensearch set-memory <size>` 调大内存。
> - 全新安装会写入该设置。安装脚本校正已有 release 时，仅在 `opensearch.yml` 尚未设置时补上，已设置的值不会被覆盖。无需校正的已有 release 保持不变，可在运行时直接调高（无需重启）：
>
>   ```bash
>   kubectl -n resource exec opensearch-cluster-master-0 -- curl -s -XPUT localhost:9200/_cluster/settings \
>     -H 'Content-Type: application/json' -d '{"persistent":{"cluster.max_shards_per_node":3000}}'
>   ```

## 📋 Prerequisites

### 系统要求

| 项目 | 最低配置（测试、学习使用） | 推荐配置（生产环境最低配置） |
| --- | --- | --- |
| 操作系统 | CentOS 8+、OpenEuler 23+ 或兼容 Linux | CentOS 8+ |
| CPU | 4 核 | 16 核及以上 |
| 内存 | 8 GB | 32 GB 及以上 |
| 磁盘 | 50 GB | 500 GB 及以上 |
| 权限 | root 或可使用 sudo 的用户 | root 或可使用 sudo 的用户 |

> **配置与验证范围**：最低配置仅面向测试和学习，尚需完整部署及运行验证，不代表默认安装已验证可用。资源较少时建议显式使用 `sudo bash ./deploy.sh --distro=k3s openbkn install`；默认 kubeadm 路径沿用各 Chart 的资源配置。以上要求不会自动调整各服务资源，也不保证生产负载下的容量。
>
> **预检口径**：GB 按十进制计算（1 GB = 1,000,000,000 字节），CPU 按 `nproc` 返回的逻辑核数检查。低于最低要求记为 `FAIL`，达到最低但未达到推荐配置记为 `WARN`，达到推荐配置记为 `OK`。磁盘检查 `/`、`/var` 和容器镜像目录所在文件系统的**剩余空间**，不是磁盘标称总容量；同一文件系统的检查结果不累加。镜像与数据共用磁盘预算，不再单独要求镜像目录具有 100 GiB 空间。50 GB 余量有限，仍需为系统、镜像、数据增长及升级预留空间。

### 网络要求

部署脚本需要访问以下域名：

| 域名 | 用途 |
| --- | --- |
| `mirrors.aliyun.com` | RPM 软件包源 |
| `mirrors.tuna.tsinghua.edu.cn` | `containerd.io` RPM 源 |
| `registry.aliyuncs.com` | Kubernetes 组件镜像 |
| `swr.cn-east-3.myhuaweicloud.com` | OpenBKN 应用镜像仓库 |
| `repo.huaweicloud.com` | Helm 二进制下载 |
| `openbkn-ai.github.io` | OPenbkn Helm Chart 仓库 |
| `rancher-mirror.rancher.cn` | k3s 安装脚本/二进制（k3s 快速路径；可用 `K3S_INSTALL_URL` 覆盖） |

## 📦 部署模型

`openbkn` 是本仓库的 OpenBKN 产品入口，安装链路如下：

1. 安装或补齐单节点 Kubernetes、local-path storage、ingress-nginx。
2. 安装或补齐数据服务：MariaDB、Redis、Kafka、OpenSearch。
3. 部署 OpenBKN 应用层 chart。

Core 应用层包括数据服务管理、应用部署和任务编排相关的 chart。



## 🔧 Usage

### 推荐命令

```bash
# 安装 OpenBKN（推荐入口）
./deploy.sh openbkn install

# 查看 Core 状态
./deploy.sh openbkn status

# 卸载 Core
./deploy.sh openbkn uninstall

# 集群与 Pod 状态
kubectl get nodes
kubectl get pods -A
```

### 安装状态与健康

`openbkn status` 输出一张实时详细表(供服务器上运维查看):对清单里每个 release 显示
**期望版本 vs 实际部署版本**、app 版本、helm revision/状态、workload ready 数(标记
`DRIFT`/`MISSING`)、内置依赖服务,以及逐服务的**应用健康**(经 apiserver service proxy
探测:`/health/ready` → `/api/v1/health` → `/healthz` → `/health`,分类为
`up` / `degraded` / `no-endpoint`)。

```bash
# 实时详细状态表(版本、ready、drift、服务健康)
./deploy.sh openbkn status

# 不重装,(重新)发布非敏感 JSON 快照 + /install-status 端点。
# `openbkn install` 结束时会自动执行。
./deploy.sh openbkn publish-status
```

离线环境请在重新发布 install-status 前带上 `--offline`，并先同步最新镜像（包括
`openbkn-ai/library/nginx:1.27-alpine`）：

```bash
./scripts/sync-k8s-images.sh <offline-registry>
./deploy.sh --offline=<offline-registry> openbkn publish-status
```

通过仅管理员可访问的 ingress/端口提供运维面板（由一个极小的 nginx 托管
ConfigMap，见 `conf/install-status/`）。管理员入口跳转时会将 Studio Access Token
放在 URL Fragment 中，页面不再提供手工 Token 输入框：

- `GET /install-status` —— HTML 页面,展示各 release、逐服务健康、依赖拓扑(自动刷新;
  纯静态,无构建步骤 / 无 CDN)。
- `GET /install-status.json` —— 页面消费的原始 JSON 快照（需要管理员 Token）。

```bash
# 管理员跳转目标： https://<access-address>/install-status#token=<Studio-access-token>
# 英文界面： https://<access-address>/install-status?lang=en
# 中文界面： https://<access-address>/install-status?lang=zh （默认）
```

页面显示容器等待/退出原因、退出码、Deployment/StatefulSet/DaemonSet/Job 的期望与实际状态、最近安全摘要 Warning Event，以及工作负载探针配置摘要。每个 Pod 可展开查看脱敏的 Describe 摘要（生命周期、Pod Conditions、Init Container、容器状态和关联 Warning Event），其中 Init Container 也可查看日志；不包含节点/IP、注解、环境变量、挂载或 Event 原文。页面注明 Pods、Workloads、Events 各自最近一次成功采集时间，超过 90 秒会标为过期。版本、依赖和 HTTP 健康检查来自最近一次发布；Pod、工作负载和 Event 每 30 秒采集。发布版本表区分 Chart 版本和当前镜像版本来源。

每个容器还提供最近日志和上次退出日志入口。跳转 Token 从 URL Fragment 读取（不会发送给 nginx），随即从地址栏清除；为支持当前标签页刷新，页面将 Token 暂存在 `sessionStorage` 中，最多保留 15 分钟，不写入长期存储。运维页与 Studio 必须同源；Studio 退出、Cookie 中的 Token 变化、超过期限或接口返回 401/403 后会删除暂存 Token，并提示从 Studio 管理员菜单重新打开。状态、Pods、Workloads、Events 和日志接口都会分别通过 bkn-safe 的 Studio `is_admin` 规则校验。日志不会自动获取，也不会写入 JSON；点击后在模态弹窗中查看，可切换 recent/previous、搜索当前已加载行，按关闭或 Esc 退出时清除显示内容。最多读取 200 行、64 KiB，页面默认请求 100 行。审计记录用户名、目标容器、请求行数和结果，不记录日志内容或凭据；通过 `kubectl -n <namespace> logs deployment/install-status -c log-reader` 查看。

日志读取默认启用，并要求同一个管理员 Token。应用日志可能包含凭据；如该环境不允许管理员在页面读取日志，可显式关闭并重新发布：

```bash
INSTALL_STATUS_LOGS_ENABLED=false ./deploy.sh openbkn publish-status
```

仅更新现有 `install-status` Deployment 和 Service，不创建第二个工作负载或通用运维 API；同一 Pod 新增 Python 日志读取容器，在线默认使用 `swr.cn-east-3.myhuaweicloud.com/openbkn-ai/library/python:3.12-alpine`。离线部署前执行镜像同步，或用 `INSTALL_STATUS_PYTHON_IMAGE` 指定可用镜像。若镜像无法拉取，滚动更新会停留在旧版 Pod。原 ServiceAccount 具有本命名空间内读取 Pod 日志、Events、Deployment、StatefulSet、DaemonSet 和 Job 的只读权限。

状态视图包含产品/各 release 版本、ready 数、依赖服务连接拓扑、逐服务分类健康 —— 且**刻意不含任何凭据**:
采集器([scripts/lib/install_status.py](scripts/lib/install_status.py))按白名单取字段(只留
host/port/type,丢弃 password/user/key/token),也不暴露健康端点的原始响应体(其中可能含内部
版本/拓扑)。ConfigMap 每次安装刷新,nginx 每请求读取挂载文件,无需重启 Pod。

### Studio 一键体验

标准产品清单包含 `bkn-sample-studio`。安装脚本通过 Chart 的 `baseURL` 配置传递现有集群内 ingress-nginx HTTP 入口，不依赖外部 HTTPS 访问地址，继续支持管理员显式 `--set` 覆盖。即使 Chart 版本未改变，也会更新样例服务中留存的错误网关地址。发布的样例 Chart 固定服务及执行器镜像摘要。安装脚本不根据 Chart 版本或组件名称推断 API 兼容性。

使用支持标准 API 默认配置的样例服务版本时，将 `platform.version`、`platform.capabilities` 留空：服务通过 `GET /api/bkn-backend/v1/health` 读取后端版本，并校验所需 API 适配器名称是否由安装器实现。目标 API 的实际可用性、权限和许可由安装调用判定，失败记录到对应步骤。`GET /api/safe/v1/capabilities` 描述授权能力，不作为样例 API 清单。旧版样例服务仍需显式配置，请使用包含默认配置改动的已发布版本。配置见 [样例服务部署指南](https://github.com/openbkn-ai/bkn-samples/blob/main/docs/sample-service-deployment.md)。配置／预检通过不能替代完整全新产品安装验收。

登录后进入 Studio 首页 → 一键体验，点击“刷新样例”扫描官方版本，查看说明并安装。没有在线目录时，管理员可以“导入离线包”，其固定数据镜像仍须在集群可用。内部 `openbkn-samples` Kubernetes 命名空间由 Chart 管理。当前按一个环境一个 OpenBKN 实例交付；不支持已安装样例的原地升级和卸载。样例开发及版本变更见 [开发指南](https://github.com/openbkn-ai/bkn-samples/blob/main/docs/SAMPLE_DEVELOPMENT_GUIDE.md)。

## 📁 Project Structure

```text
deploy/
├── deploy.sh                 # 主入口脚本
├── conf/                     # 内置配置与静态清单
│   └── install-status/       # /install-status 端点清单(nginx + ingress)
├── release-manifests/        # 按版本组织的发布物料
├── scripts/
│   ├── lib/                  # 公共函数(install_status.py:状态采集器)
│   ├── services/             # 各产品与依赖服务安装脚本(status.sh:安装状态)
│   └── sql/                  # 按版本组织的 SQL 初始化脚本
└── .tmp/charts/              # download 命令生成的本地 chart 缓存
```

## 🗑️ Uninstall

`bash deploy.sh openbkn uninstall` 只卸载 Core 应用层。

```bash
# 1. 卸载 Core 应用层
./deploy.sh openbkn uninstall

```
`bash deploy.sh k8s reset` 重置 Kubernetes 集群，包括数据服务和core。

```bash
# 重置 Kubernetes 集群
./deploy.sh k8s reset
```

## 🔍 Troubleshooting

### CoreDNS 不就绪

```bash
# 检查防火墙是否关闭
systemctl status firewalld

# 重启 CoreDNS
kubectl -n kube-system delete pod -l k8s-app=kube-dns
```

### Pod 拉取镜像失败

```bash
# 检查网络连通性
curl -I https://swr.cn-east-3.myhuaweicloud.com

# 检查 containerd 配置
cat /etc/containerd/config.toml
```

### Kubernetes apt / yum 源缺失或 404

`deploy.sh openbkn install` 在需要新建 kubeadm 集群时自动准备 Kubernetes 依赖，无需先运行 preflight。部署入口与 preflight 定向修复共用换源、组件安装及版本验证、CNI 补齐逻辑；已有可用组件直接复用，不自动升级。下载设有超时和有限重试；换源保留备份，刷新失败时恢复原配置。安装或版本锁定失败会在集群初始化前停止部署。RPM 系统保留配置的 `K8S_RPM_REPO_BASEURL` / `K8S_RPM_REPO_GPGKEY` 镜像源，必要时会安装 versionlock 插件。

`preflight.sh --check-only` 在**严格模式**（默认）下会报：

```text
[FAIL] Deprecated Kubernetes apt source detected (packages.cloud.google.com) ...
[FAIL] apt has no install candidate for kubeadm — Kubernetes apt source missing or unreachable.
[FAIL] dnf/yum has no install candidate for kubeadm — Kubernetes yum repo missing or unreachable.
```

**推荐修复（一条命令搞定）：**

```bash
sudo bash deploy/preflight.sh --fix --fix-allow=k8s-pkgs-repo
# 也可以一次性把 containerd / helm / Node 等全准备好：
sudo bash deploy/preflight.sh --fix -y
```

`preflight --fix → k8s-pkgs-repo`（旧文档中的 `k8s-apt-source` 仍为 `--fix-allow` 别名）同时覆盖**两种**情况：

- 检测到旧的 `packages.cloud.google.com` 或 `apt.kubernetes.io` 源 → 自动迁移到 `pkgs.k8s.io`。
- 完全没配置 K8s 源 → 直接写入 `/etc/apt/sources.list.d/kubernetes.list`（或 `/etc/yum.repos.d/kubernetes.repo`），指向 `pkgs.k8s.io/core:/stable:/<vX.Y>/deb|rpm/`。

可用 `PREFLIGHT_K8S_APT_MINOR=v1.28` 锁定特定 minor 版本（默认从已安装的 `kubeadm` 推断，回退 `v1.28`）。

**手动备选（Ubuntu/Debian）：**

```bash
sudo apt-mark unhold kubeadm kubelet kubectl || true
sudo apt remove -y kubeadm kubelet kubectl
sudo rm -f /etc/apt/sources.list.d/kubernetes.list
sudo rm -f /etc/apt/keyrings/kubernetes-apt-keyring.gpg
sudo mkdir -p /etc/apt/keyrings

curl -fsSL https://pkgs.k8s.io/core:/stable:/v1.28/deb/Release.key \
  | sudo gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg

echo 'deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/v1.28/deb/ /' \
  | sudo tee /etc/apt/sources.list.d/kubernetes.list

sudo apt update
sudo apt install -y kubelet kubeadm kubectl
sudo apt-mark hold kubelet kubeadm kubectl
```

**手动备选（RHEL/CentOS/openEuler）：**

```bash
sudo tee /etc/yum.repos.d/kubernetes.repo > /dev/null <<'EOF'
[kubernetes]
name=Kubernetes
baseurl=https://pkgs.k8s.io/core:/stable:/v1.28/rpm/
enabled=1
gpgcheck=1
gpgkey=https://pkgs.k8s.io/core:/stable:/v1.28/rpm/repodata/repomd.xml.key
exclude=kubelet kubeadm kubectl cri-tools kubernetes-cni
EOF

sudo dnf install -y --disableexcludes=kubernetes kubeadm kubelet kubectl   # 或者 yum
```

### `containerd` 装不上（没有 `containerd.io` 候选）

原版 Ubuntu 默认不带 Docker CE 源，preflight 会报：

```text
[FAIL] apt has no install candidate for containerd.io OR containerd.
[FAIL] containerd not found ...
```

`preflight --fix → containerd-install` 现在会先试 `containerd.io`（Docker CE 源），失败时**自动回退**到发行版自带的 `containerd` 包：

```bash
sudo bash deploy/preflight.sh --fix --fix-allow=containerd-install
```

如果两者都失败，说明 apt/yum 源本身有问题——先把 `apt-get update` / `dnf repolist` 修好。

### 严格模式与 `--lenient`

`preflight.sh` 默认开启**严格模式**（`PREFLIGHT_STRICT=true`）。下面这些「会阻塞 install 且 `--fix` 能搞定」的项会报 `[FAIL]`（导致 `--check-only` 以退出码 `1` 退出），不再是 `[WARN]`：

- `swap`、`net.ipv4.ip_forward`、`br_netfilter` / `overlay` 内核模块、`bridge-nf-call-*`
- `vm.max_map_count`、`fs.inotify.*`、`ulimit -n soft`
- `containerd` 未安装 / socket 缺失、`kubectl`、`helm`、`overlay` 文件系统
- `apt-get update` 失败、`dnf/yum repolist` 失败、kubeadm / containerd 没有安装候选

如果你**确实**接受风险（比如只是 lab 上的小机器跑个体验），可以临时降回 `[WARN]`：

```bash
sudo bash deploy/preflight.sh --check-only --lenient
# 等价于 PREFLIGHT_STRICT=false PREFLIGHT_STRICT_SOURCES=false sudo bash deploy/preflight.sh
```

### 查看组件日志

```bash
kubectl logs -n <namespace> <pod-name>
```

### OAuth 登录回调地址（redirect_uri）不匹配

登录报 `invalid_request ... 'redirect_uri' ... does not match ... pre-registered redirect urls`：
浏览器发的回调地址不在该登录客户端（`openbkn-studio` 等）的注册列表里。这些客户端存在
Hydra 里，由 bkn-safe chart 的 client-seed Job 按 `accessAddress` 与 `clientSeed.*` 注册。
回调地址 = 浏览器所在地址 + `/studio/callback`（如 `https://<access-address>/studio/callback`）。

```bash
# 1. 统一本地端口（最省事）：前端本地 dev 跑 localhost:8000，
#    回调 http://localhost:8000/studio/callback —— chart 默认已注册，开箱即用。

# 2. 永久 / 生产地址 → 写进 chart 值后重装（seed Job 会重新注册，升级也带着）：
#    bkn-safe/charts/bkn-safe/values.yaml 的 clientSeed.extraWebRedirectUris 增条目。
#    服务器端 studio 的网关回调由 accessAddress 自动推出，无需手填。

# 3. 临时 / dev 地址 → 不重装，调 bkn-safe admin 接口加（需超管，升级会被冲）：
export BKN_HOST=https://<access-address>
openbkn auth login "$BKN_HOST"        # 须为超管会话
bash deploy/scripts/bkn-redirect.sh add  http://localhost:5173/studio/callback
bash deploy/scripts/bkn-redirect.sh list
bash deploy/scripts/bkn-redirect.sh del  http://localhost:5173/studio/callback
```

详见 [bkn-safe/docs/oauth-redirect-uris.md](../bkn-safe/docs/oauth-redirect-uris.md)。

## 📄 License

[Apache License 2.0](../LICENSE)

## Trace Admission 内部控制协议迁移

完整安装会启用 agent-observability 的 Evidence Kafka consumer，复用 publisher 的 broker 与凭据 Secret。部署 Core 前，独立 Admin Job（Java heap 96 MiB、容器内存上限 256 MiB）会在 topic 不存在时创建 `openbkn.evidence.v1` 并配置 `message.timestamp.type=LogAppendTime`，然后验证有效配置；不会在 broker 容器中运行管理工具。已有 topic 不会被自动修改：若使用 CreateTime，安装会停止，须由 Owner 审阅迁移并以新 MCP 事件验收。修改配置不会重写旧消息。Job 在成功或失败后均清理。

外部 Kafka 须允许创建/描述该 topic，或由安装方事先正确配置。`OPENBKN_TRACE_KAFKA_ADMIN_IMAGE` 可指定管理工具镜像，默认复用 bundled Kafka 镜像；`OPENBKN_TRACE_KAFKA_SASL_MECHANISM` 默认 PLAIN，也支持 SCRAM-SHA-256/512。默认新建 topic 为单分区、单副本，与 bundled 单 broker 匹配；多 broker 可用 `OPENBKN_TRACE_TOPIC_PARTITIONS`、`OPENBKN_TRACE_TOPIC_REPLICATION_FACTOR` 调整。显式 `--set kafkaConsumers.evidence.enabled=false` 会跳过前置检查；broker 索引、Secret 名称和 SASL 的 `--set` 覆盖也用于前置检查。

此安装器的 Trace profile 与 Foundry PR #2047 的协议配套：policy、configuration、heartbeat 和 ACK 使用 `agent-observability-internal:8081`，不要求 OAuth client credentials 或 Ed25519 签名密钥。服务端、六类调用方和 Chart 必须使用同一代协议；无旧客户端兼容层。

五类 Evidence publisher 在完整安装时启用 Kafka，并配置内部控制端点。Kafka SASL 仍需要凭据：默认从 `resource/kafka-sasl` 的 `client-passwords` 复制第一个客户端密码到应用 namespace 的 `bkn-trace-evidence-kafka`，用户名来自 `KAFKA_CLIENT_USER`。外接 Kafka 应事先准备目标 Secret 的 `username`/`password`，可用 `OPENBKN_TRACE_KAFKA_SECRET` 指定名字。该 Secret 与已移除的 Admission OAuth/签名 Secret 不同。Artifact 投递继续使用现有凭据。

**升级前检查：**

1. 先确认服务器、publisher、Collector 和 Chart 的版本组合都包含该协议。相同 Chart 版本下，安装器也会重新核对已安装的 publisher/control profile，修复旧版禁用或未配置的 publisher。
2. 审阅 `networkPolicy.allowedClients`，覆盖六类实际调用方。旧默认列表没有 Backend、ontology-query 和 Collector。安装器的资源 limits 清理路径会导出旧 Helm effective values，因此即使没有 `--reuse-values`，也可能保留旧 allowlist；须显式更新列表。自定义 namespace/Pod labels 也须相应调整。
3. 默认 kubeadm 安装使用 Flannel。Flannel 数据面本身不执行 NetworkPolicy；仅创建策略对象不能验收内部访问隔离。目标环境须配置并验证策略执行组件。Flannel 官方说明：https://github.com/flannel-io/flannel/blob/master/Documentation/netpol.md 。k3s 或其他环境也须验证实际执行效果。
4. 成组升级后，验证六类调用方可以读取 policy/configuration、发送 heartbeat/ACK，非允许 Pod 访问 8081 失败，公开 listener 的内部路径返回 404，并完成一次启用/禁用的状态收敛与 Evidence 投递验证。

回滚须成组恢复原服务器、客户端、Collector 和 Chart；旧版需要的 OAuth/签名配置也须恢复。上述步骤应在目标测试环境执行并记录结果，未通过前 #2043/#2046 保持开放。

本地回归（不连接集群）：

```bash
bash scripts/services/openbkn_trace_control_test.sh
bash scripts/services/openbkn_trace_profile_test.sh
bash scripts/services/openbkn_trace_prerequisites_test.sh
```

`FOUNDRY_ROOT` 可指向匹配的 Foundry checkout，以附加校验 Chart 的索引契约和 data-migrator 的 Trace 数据库声明。独立 checkout 缺少 Foundry 时会明确报告这些跨仓检查跳过；这不替代 Chart 渲染和真实集群验收。

## System Audit 安装迁移（Foundry #2061 / #2094）

本仓库迁移 Foundry PR #2097 的安装器接线，不复制应用代码或 Chart。Chart 默认值 `kafkaConsumers.audit.enabled=false` 不变；完整安装时在 **agent-observability** 的最终 values 中启用 Audit consumer 和 Core publisher，并使用 Core MariaDB、`autoMigrate=true`。默认独立消费组为 `bkn-trace-audit-ledger-v1`，已有组名和 Secret 引用保留。

不需要额外提供 `--config` 文件。沿用现有 Trace 前置逻辑准备 `bkn-trace-core-mariadb`、复用 `bkn-trace-evidence-kafka`；Kafka Secret 名可用 `OPENBKN_TRACE_KAFKA_SECRET` 覆盖。地址、SASL 从安装器已有 MQ 配置读取。外置 Kafka 仍需已有凭据 Secret。不新增用户、不换密码、不改 ACL 或 broker 认证，不影响其它服务的 Kafka 凭据。

发布环境默认使用 `development`；已有有效值或显式覆盖值会保留。在 `main` 分支执行默认安装，无需额外传入环境参数：

```bash
./deploy.sh openbkn install --registry=swr --latest \
  --set resources.requests.cpu=0m --set resources.requests.memory=0Mi
```

消费端和发布端可以复用已有 Kafka 凭据 Secret，不要求生产环境另行提供独立、获批的写入 Secret。仅在需要时显式覆盖 `auditPublisher.environment` 或 `auditPublisher.existingSecret.name`。安装器不会自动创建账号。消费端、发布端的 `existingSecret.usernameKey` / `passwordKey` 默认是 `username` / `password`，支持显式覆盖；密码通过 Secret 引用注入，不作为 Helm 明文参数传递。现有发布端仅支持 PLAIN；不支持的机制在应用升级前报错。

现有 Trace 前置准备完成后、应用 Release 循环之前，安装器暂存目标 AO Chart，通过无集群访问的 `helm template` 检查最终合并 values 和 Secret 键，再运行独立、有时限的 Kafka Admin Job。只为不存在的 `openbkn.audit.v1` 创建 `LogAppendTime` topic；已有 `CreateTime` 会停止安装，需另行审核历史数据迁移，不能用修改配置冒充历史数据修复。不更改现有 topic、不删消息、不重置 offset、不改认证、不改变 Evidence topic 逻辑。Job 成功、失败都会清理。

同版本修复保留 AO 已有的 Chart 用户配置（镜像、资源、Evidence、OpenSearch、EE 等），非 Audit 意外变化会阻断；本次明确指定的参数可以覆盖。只有最终配置一致且原有检查通过才跳过升级。pending 状态不自动卸载，预检后版本被并发修改也会停止。其它 Release 配置及顺序不变。失败返回非零并停止应用循环；已执行的前置准备不会自动回滚。

集群验收：最终 consumer/publisher 都为 true、环境及 Secret 正确、其它服务及 Kafka 认证不变、topic 有效配置是 `LogAppendTime`、消费者和发布端健康；执行真实审计业务操作，System Audit 查询能看到事件且不再返回 `audit_consumer_not_configured`。只返回空的 HTTP 200 不算验收。覆盖新装、同版本修复、重复安装及失败场景。回滚仅恢复 AO 原 Helm revision，不删除数据库表、消息或 offset。

离线回归（Helm 3.18.6、Python 3）：

```bash
PYTHONPATH=scripts/lib python3 -m unittest test_audit_consumer test_audit_helm_render audit_kafka_topic_job_test
bash scripts/services/openbkn_audit_consumer_test.sh
```

测试使用小型 Helm 合并 fixture 和模拟集群，不能替代实际发布 Chart 渲染及目标集群验收。

## Trace/Evidence 准入预算配置

在安装和升级使用的持久 `--config` YAML 中配置 `observability.admissionBudget`。配置生成会保留已有的 `observability` 块。新配置为内置 Collector 提供 `collectorMetricsEndpoint: http://otelcol-contrib:8888/metrics`；使用其他部署拓扑时修改该地址。这些配置不新增 Admission 凭据或权限要求。

四项部署/SLO 阈值（`opensearchCapacityThreshold`、`opensearchHeapThreshold`、`collectorQueueThreshold`、`storagePoolThreshold`）均须填写 `(0, 1]` 内的有限数值，不提供隐式默认值。留空时，依赖预算的配置读取及启用请求不可用，并报告具体配置字段；不会关闭已有采集或中断其他接口。指标端点必须提供 `otelcol_exporter_queue_size` 和大于零的 `otelcol_exporter_queue_capacity`。

每次升级使用同一份持久配置。单次 Helm 覆盖或 `kubectl set env` 无法建立这个配置来源。旧配置应显式补充此块，并在请求启用 Trace/Evidence 前填写四项阈值。同 Chart 版本应用配置变更时，使用 `--force-upgrade`，避免安装器跳过 release。

## MinIO 对象存储

社区完整安装、`data-services install` 和 `infra install` 会准备独立 MinIO，不依赖 Sandbox 或 MinIO Chart。也可单独执行：

```bash
bash deploy.sh minio install
# 离线模式：镜像必须预先放入指定仓库，无须 MinIO Chart。
bash deploy.sh --offline=registry.openbkn.ai:5000 minio install
```

默认镜像为社区镜像仓库下的 `minio:RELEASE.2025-09-07T16-13-09Z`。`scripts/sync-k8s-images.sh` 包含该镜像；安装脚本不负责推送镜像。可通过 `MINIO_IMAGE` 指定完整镜像，或通过 `MINIO_IMAGE_REGISTRY` 指定仓库；离线模式沿用社区离线仓库规则。私有仓库可用 `MINIO_IMAGE_PULL_SECRET` 引用同命名空间内已准备好的拉取凭据。

默认在 `CORE_NAMESPACE`（默认 `openbkn`）创建 `minio` Deployment、Service、10Gi PVC，以及 `openbkn-minio-auth` Secret。需要默认 StorageClass，或设置 `MINIO_STORAGE_CLASS`；本地目录由对应存储提供器管理。可用 `MINIO_STORAGE_SIZE` 设置首次创建的容量，`MINIO_NAMESPACE` 覆盖独立安装的命名空间。应用需要与 MinIO 位于同一命名空间。

凭据首次安装时生成；也可通过 `MINIO_ROOT_USER`、`MINIO_ROOT_PASSWORD` 预先传入。重复执行保留已有数据、容量和凭据；已有 Service 时检查就绪后复用，不接管 Sandbox 等其他安装器的资源。缺少原凭据、资源归属冲突或 API 查询失败时停止，不自动重建。`MINIO_REQUEST_CPU`、`MINIO_REQUEST_MEMORY` 可设置首次创建的资源请求，`MINIO_READY_TIMEOUT` 默认 `300s`。

社区应用安装结束后，已有 OSS 初始化流程会创建/复用 `bkn-oss` bucket，并注册默认存储。单独执行 `minio install` 只准备存储服务。应用卸载及 `data-services uninstall` 保留 MinIO、PVC 和凭据；暂不提供 MinIO 自动卸载或数据清理命令。

### 控制台管理员初始密码

`infra install`、`data-services install` 和 `config generate` 只准备基础设施及连接配置，不询问或生成业务初始密码；重新生成配置会保留已有的 `bknSafe.initialPassword`。

`openbkn install` 在确认访问地址后、查询远程版本及安装基础设施前处理密码。首次安装 `bkn-safe` 时，优先沿用配置中的密码，其次使用 `BKN_SAFE_INITIAL_PASSWORD`；否则在交互终端隐藏输入并二次确认，回车生成随机密码。`-y` 或非交互执行时自动生成随机密码。密码写入配置文件的 `bknSafe.initialPassword`，权限为 `0600`，不在终端显示。已有 `bkn-safe` 的重装或升级跳过初始化，不询问或重置密码。管理员用户名仍为 `admin`。

### 基础设施离线安装

社区版升级到商业版时复用已有 infra，不自动迁移已有基础组件的镜像地址，也不修改控制面静态 Pod 清单。全新离线安装继续使用指定的离线镜像仓库。已有公网镜像不会自动导入内网仓库；如需完全断网运行，须另行准备镜像和迁移方案。


离线模式会为 containerd 1.x/2.x 启用对应 CRI 插件的仓库 hosts 目录，保留已有 hosts.toml 和自定义目录。新建的仓库配置默认使用 HTTP；HTTPS 仓库可设置 `OFFLINE_REGISTRY_SCHEME=https`，证书及认证需提前准备。在线模式不应用这项离线仓库配置。


在线安装仍使用 `bash deploy.sh infra install`。离线模式将全局 `--offline` 放在模块名前，默认使用仓库自带的 `charts/`；如需其他 Chart，可指定 `--charts_dir`：

```bash
# 默认镜像仓库 registry.openbkn.ai:5000
bash deploy.sh --offline infra install

# 自定义内网镜像仓库
bash deploy.sh --offline=192.168.1.100:5000 infra install \
  --charts_dir=/opt/openbkn/charts
```

这一路径使用 kubeadm，要求提前安装主机依赖，不负责导入 RPM/DEB 或自动安装离线软件包。需要 kubeadm、kubelet、kubectl、containerd、runc、Helm 3、crictl、iptables、conntrack、Python 3、OpenSSL，以及 `/opt/cni/bin/loopback` 等 CNI 插件；主机还需具备现有安装脚本要求的 systemd、内核和基础系统工具。缺少可选工具 socat 时会提示，部分容器运行时的端口转发可能需要它。containerd 须已配置可访问内网仓库的协议、证书及认证。

Chart 目录中须提供下面的完整归档（包括所需子 Chart），默认版本如下。若通过环境变量调整组件的 `*_CHART_VERSION`，归档文件名与内部 `Chart.yaml` 版本必须同步一致：

- `mariadb-1.0.1.tgz`
- `redis-1.11.2.tgz`
- `kafka-32.4.3.tgz`
- `opensearch-2.36.0.tgz`
- `ingress-nginx-4.13.1.tgz`（`AUTO_INSTALL_INGRESS_NGINX=false` 时不需要）

MinIO 继续由脚本直接安装，无须 Chart。仓库内的 `conf/kube-flannel.yml`、`conf/local-path-storage.yaml` 必须随交付物保留，关闭自动存储安装时不检查后者。脚本在安装前汇总检查工具、版本、Chart 内容和本地清单；不完整则停止，不回退到公网获取缺失文件。检查不验证镜像是否已在仓库中或节点实际拉取权限，需在交付前验证。

镜像应预先同步到内网仓库。可在有网的准备环境运行 `scripts/sync-k8s-images.sh <仓库地址> <K8s精确版本>`，并核对自定义镜像及版本的覆盖情况。K8s 镜像沿用 `<仓库>/google_containers`，数据服务及 Flannel/存储镜像沿用 `<仓库>/openbkn-ai` 的路径规则。离线初始化使用本机 `kubeadm version -o short` 的精确版本，不查询公网 `stable` 版本；同步镜像时须使用相同版本。

基础设施安装完成后，再使用同一镜像仓库执行 `openbkn install`。基础设施步骤不询问业务初始密码。此离线流程仍会访问内网镜像仓库及 Kubernetes API，原在线命令行为保持不变。
