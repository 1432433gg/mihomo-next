# Mihomo Next 1.2.0

适用于 Debian 10 及以上版本、Ubuntu 20.04 及以上版本，支持 amd64 和 arm64。请使用 root 用户运行。

**1.2.0 需要全新系统。** 如果服务器上已有 1.1.x 的 `/etc/mihomo-next/info.conf`，脚本会拒绝安装、管理和查看。请重装系统后再使用 1.2.0。脚本不提供旧版迁移或卸载功能。

## 运行脚本

```bash
wget -N https://raw.githubusercontent.com/1432433gg/mihomo-next/main/install.sh && chmod +x install.sh && ./install.sh
```

这条命令下载 `main` 分支上已发布的脚本。缺少 wget 时，先执行 `apt update && apt install -y wget`。测试候选版本时，请在对应版本的完整仓库目录中运行 `bash install.sh`。脚本优先使用本地模板，缺少时才从 `main` 按需下载，每次操作中每个模板最多下载一次。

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
- **5. 查看 Deployment** 显示连接信息、已安装组件的状态和版本、时间同步、适用时的证书状态、内核和拥塞控制。输出包含连接凭据，请妥善保管。
- **6. 更新 Linux 内核** 仅适用于 Debian。**7. 安装 BBR 加速** 会运行 BBR 安装脚本。
- **0. 升级脚本** 从 `main` 更新单独下载的脚本。克隆的仓库请用 Git 更新。每次执行完一项操作后脚本即退出。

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

独立脚本升级测试需要包含提交历史的 Git 仓库。先运行 `bash -n install.sh`，再用 Bash 运行 `tests/` 下的各个测试脚本。模拟安装和容器故障的测试使用临时目录。

运行 `VALIDATE_LIVE_TOOLS=1 bash tests/templates.sh` 可启用实际配置校验。请确保能从 PATH 调用 Mihomo、Caddy 和 Docker Compose。
