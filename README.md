# Mihomo Next 1.2.1

适用于 Debian 10 及以上版本、Ubuntu 20.04 及以上版本，支持 amd64 和 arm64。请使用 root 用户运行。

**已安装 1.2.0 的服务器可直接升级脚本，无需重装系统。** 如果服务器上已有 1.1.x 的 `/etc/mihomo-next/info.conf`，脚本会拒绝安装、管理和查看。请重装系统后再使用 1.2.1。脚本不提供旧版迁移或卸载功能。

## 运行脚本

```bash
wget -N https://raw.githubusercontent.com/1432433gg/mihomo-next/main/install.sh && chmod +x install.sh && ./install.sh
```

这条命令下载 `main` 分支上已发布的脚本。缺少 wget 时，先执行 `apt update && apt install -y wget`。测试候选版本时，请在对应版本的完整仓库目录中运行 `bash install.sh`。脚本优先使用本地模板，缺少时才从 `main` 按需下载，每次操作中每个模板最多下载一次。

### 从 1.2.0 升级

单独下载的 **1.2.0** 脚本仍用主菜单 `0` 升级。替换完成后脚本会重新启动一次。看到 **1.2.1** 后，主菜单 `0` 改为退出，以后请用 `9` 升级。克隆的仓库请使用 Git 更新。升级保留 `deployment.conf` 和现有配置。

新安装会自动安装所需依赖。已有 1.2.0 部署在使用 Mihomo 配置比对、同步或管理功能前，请用系统软件源补齐依赖。

```bash
apt-get update
apt-get install -y python3-yaml python3-cryptography iproute2
```

仅打开菜单不会安装软件。请确保系统的 `python3` 能导入 `yaml` 和 `cryptography`，且能使用 `ss` 和 `systemctl`。缺少依赖时，脚本无法确认配置一致，会显示变更提示并拒绝同步。

## 选择部署方式

| 主菜单 | 安装内容 | 访问方式 |
| --- | --- | --- |
| 1 | Mihomo + VLESS Reality + Caddy + Reader | VLESS 与 Reader 共用一个端口，默认 443。Caddy 在 `127.0.0.1:8443` 接收回落流量。 |
| 2 | Mihomo + Shadowsocks 2022 | 支持 TCP 和 UDP，默认从 10000 到 32767 中随机推荐一个空闲端口。无需域名或 Docker。 |
| 3 | Caddy + Reader | 直接通过 HTTPS 访问，默认端口 443，也可自定义。 |

选项 1 必须单独安装。选项 2 和 3 可按任意顺序安装在同一台服务器上，两者需使用不同端口。重复安装同一种部署会保留域名、端口、凭据、Reader 设置和已记录的版本。如需修改，请使用菜单 4。

首次安装会设置亚洲上海时区（`Asia/Shanghai`），配置 chrony 使用 Google 时间服务器，**并关闭 ufw 和 nftables**。请提前安排好服务器的访问控制。

使用选项 1 或 3 时，请将域名解析到服务器的 IPv4 地址，并放行 TCP 80 和所选公网端口。80 用于 ACME 证书验证和 HTTP 跳转。80、8080、8443 为保留端口。Reader 容器的 8080 端口只映射到宿主机的 `127.0.0.1:8080`。

安装后打开 `https://你的域名`，使用其他端口时请带上端口号，例如 `https://你的域名:15443`。第一个注册的用户是管理员，默认只允许注册一个账号。详见 [Reader 使用说明](https://github.com/1432433gg/reader-next)。

## 管理和系统菜单

- **4. 管理 Deployment** 只显示已安装组件的操作，按顺序编号。VLESS 可修改 UUID 和共用端口，Shadowsocks 可修改密码和 SS 端口，独立 Reader 可修改 HTTPS 端口。两者共存时先显示 SS 操作。包含 Reader 的部署还可重新申请 SSL 证书。
- 版本管理按 Mihomo、Caddy、Docker、Reader 和可选 WebView 的顺序显示。输入版本号可指定版本，直接回车选择最新版。子菜单中输入 `0` 返回主菜单。
- **5. 查看 Deployment** 显示当前部署、已安装组件的状态和版本、时间同步、当前时间、证书状态、内核和拥塞控制。这个页面不显示连接凭据。分享前仍请确认域名等信息是否适合公开。
- **6. 查看 Connection** 显示上次保存的连接信息。**页面含 SS 密码、UUID 等敏感信息，请勿公开截图。** 此页面不会显示 Reality 私钥。
- **7. 更新 Linux 内核** 仅适用于 Debian。**8. 安装 BBR 加速** 运行 BBR 安装脚本。
- **9. 升级脚本** 从 `main` 更新单独下载的脚本。**0. 退出脚本** 直接退出。

在管理或连接子菜单中输入 `0` 返回主菜单。菜单输入为空或编号无效时会在当前层重新提示，输入结束时直接退出。端口和版本等参数仍可按回车使用原有默认值。除菜单导航、连接页刷新和脚本升级后的重新启动外，每次运行只执行一项操作。

### 查看和同步连接信息

例如，主菜单输入 `5` 可检查服务状态。输入 `6` 可查看连接信息。Reader 使用默认端口时显示 `https://reader.example.com`，改为 15443 后显示 `https://reader.example.com:15443`。单独部署 Reader 时只提供返回操作。

手动修改 `/etc/mihomo/config.yaml` 后，进入连接页或刷新时，脚本会比较文件和已保存的连接参数。看到黄色的 `[提示] 配置已变更，请同步。` 表示参数不同或无法确认一致。此时页面仍显示已保存的值。仅查看不会重载服务或写回配置。

确认要应用时，在连接页输入 `1`。脚本会重新读取文件，运行 `mihomo -t -d /etc/mihomo`，再对正在运行的服务执行 `systemctl reload mihomo`。它会核对进程和监听端口，并用新参数在本机验证 TCP 和适用的 UDP 通信。同步不访问外部网站，也不会启动或重启服务。SS 页面首次打开时仍会查询公网 IP。

- **Shadowsocks 2022** 支持修改端口、密码、加密方式和 UDP 开关。AES-128-GCM 使用 16 字节密钥，AES-256-GCM 和 ChaCha20-Poly1305 使用 32 字节密钥，均需使用对应的 `2022-blake3-` 算法名和标准 Base64 密码。SS 端口不能占用 Reader 的公网端口。
- **VLESS Reality** 支持修改 UUID、流控（`xtls-rprx-vision` 或空值）、单个 SNI、短 ID 和 Reality 私钥。脚本会推导匹配的公钥。短 ID 可为空或最多 8 字节的十六进制值，建议加引号。SNI 与 Reader 域名独立。
- **VLESS 和 Reader 共用公网端口**。建议直接使用菜单 `4` 修改共用端口，让脚本同时更新 Caddy 的跳转规则。若手动修改，只有 Caddy 的域名、回落地址和 HTTP 跳转端口已匹配时才能同步。冲突时先恢复原端口，再通过菜单 `4` 调整。同步只更新 Mihomo 对应的记录，不改 Caddy、Reader、证书或用户编辑的 YAML。
- 仅支持本项目的单监听器模板和直连规则。保留原监听器名称、类型和监听地址。VLESS 只支持一个用户和一组 Reality 设置。多监听器、多用户、额外路由、重复字段、YAML 锚点或自定义标签等不能可靠识别的配置会被拒绝。格式调整、引号和注释不影响比对。

同步时页面只显示 `正在同步最新信息……` 和 `同步成功` 或 `同步失败`。验证成功后，脚本会原子更新权限为 `600` 的记录，重新读取并刷新页面。失败时保留旧记录和手改文件，可纠正后重试或按 `0` 返回。**重载可能已生效，但后续验证或写入仍可能失败。** 脚本不会自动回滚或重启。请先检查服务、配置和依赖，再重试。直接执行 `systemctl reload mihomo` 也不会更新安装记录。

### 可选的 WebView

使用兼容的 Reader 镜像后，可在菜单 4 中安装或更新 WebView。两项服务使用同一个 Compose 项目网络和验证令牌。WebView 保留健康检查和 Chromium 的 seccomp 配置。交互验证需要 Reader 1.2.4 及以上版本和 WebView 1.1.0 及以上版本。

Reader 数据保存在项目数据卷中。修改 Reader 设置请编辑 `reader.env`，更新时脚本会重新生成 Compose 文件。

## 仓库布局和安装位置

| 仓库中的模板 | 服务器上的文件 |
| --- | --- |
| `mihomo/vless-reality.yaml`、`mihomo/shadowsocks-2022.yaml`、`mihomo/mihomo.service` | `/etc/mihomo/config.yaml`、`/etc/systemd/system/mihomo.service` |
| `caddy/caddy.json`、`caddy/caddy.service` | `/etc/caddy/caddy.json`、`/etc/systemd/system/caddy.service`。证书保存在 `/var/lib/caddy`。 |
| `reader/reader.env`、`reader/docker-compose.yaml` | `/etc/mihomo-next/reader/reader.env`、`/etc/mihomo-next/reader/docker-compose.yaml` |
| `webview/docker-compose.webview.yaml`、`webview/webview-seccomp.json` | 双服务模板替换 `/etc/mihomo-next/reader/docker-compose.yaml`，安全配置写入 `/etc/mihomo-next/webview/webview-seccomp.json`。 |
| `system/chrony-google.conf`、`system/apt-archive.list` | 前者写入 chrony 的托管配置段。后者仅在 Debian 10 或 11 需要切换归档源时写入 `/etc/apt/sources.list`。 |

状态目录 `/etc/mihomo-next` 的权限为 `700`。其中的 `deployment.conf`（`600`）保存部署设置和凭据。安装 WebView 后，`webview/verification.env`（`600`）保存共享令牌，`webview/version` 记录最近一次成功安装的 WebView 版本。

## 验证

独立脚本升级测试需要包含提交历史的 Git 仓库。先运行 `bash -n install.sh`，再用 Bash 运行 `tests/` 下的各个 `.sh` 测试脚本。连接测试需要上述 Python 依赖。`tests/connection-live.sh` 默认跳过，只在一次性 Linux 测试机的独立网络命名空间中以 `VERIFY_LOCAL_SERVICE=1` 启用，需要 systemd、Mihomo、Caddy、jq 和 OpenSSL。模拟安装和容器故障的测试使用临时目录。

运行 `VALIDATE_LIVE_TOOLS=1 bash tests/templates.sh` 可启用实际配置校验。请确保能从 PATH 调用 Mihomo、Caddy 和 Docker Compose。
