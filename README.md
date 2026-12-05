# mihomo-next

Mihomo + Reality + Caddy + Reader 一键安装脚本

## 使用

```bash
wget -N https://raw.githubusercontent.com/1432433gg/mihomo-next/main/install.sh && chmod +x install.sh && ./install.sh
```

如果提示 `wget: command not found`，先运行 `apt update && apt install -y wget`。

两种安装方式：

- 「1. 安装（Mihomo + Reality + Caddy + Reader）」：输入域名和端口（默认 443），UUID 和 Reality 密钥自动生成，short-id 为空。
- 「2. 安装（Mihomo + Shadowsocks 2022）」：只装 Mihomo，输入端口（默认是 10000-32767 之间的随机端口），加密方式 2022-blake3-aes-128-gcm，密码自动生成，开启 UDP，不需要域名。

两种只能选一种：装了其中一种后再选另一种，脚本会提示并停止；要换请重装系统。重复安装同一种可以，会沿用原来的 UUID、密钥或密码。

## v1.1.4

已有 v1.1.2 或 v1.1.3 用户可运行现有脚本，选择主菜单「3. 升级脚本」。脚本更新后会自动重新打开菜单，原有部署可继续使用。首次安装可使用上方命令下载 [install.sh](https://raw.githubusercontent.com/1432433gg/mihomo-next/main/install.sh)。在仓库检出目录里运行时，脚本使用本地模板。单独下载脚本时，模板从原仓库的组件目录获取。

- Reader 与 WebView 的同版本修复会保存两项服务对同一验证密钥的引用，复用符合当前配置的容器和已安装的镜像，并保留刻意停止的服务。保存版本记录失败时会恢复原配置，Reader 会继续使用原有数据卷。
- 菜单「8 → 3」分别报告 Reader 本机 HTTP、Caddy 本机 HTTPS 与 Reader 路由、WebView HTTP 和 Chromium 渲染的结果。Docker 查询设有时限，超时时指出对应阶段，输出中省略验证密钥。
- Caddy 只对配置的域名做 HTTP 跳转，并保留所选的外部 HTTPS 端口。安装状态与本机 TLS 就绪状态分别显示。本机 HTTPS 验证覆盖 Caddy 到 Reader 的访问。公网入口、证书签发与自动续期取决于服务器的实际部署环境。

## 要求

- Debian 10+ 或 Ubuntu 20.04+，amd64 / arm64，root 用户
- 域名已解析到服务器，80 端口能从外网访问（申请证书用；只装 Shadowsocks 2022 时不需要）

## 菜单

```
—————— 安装 ——————
1.  安装（Mihomo + Reality + Caddy + Reader）
2.  安装（Mihomo + Shadowsocks 2022）
3.  升级 脚本
—————— 配置变更 ——————
4.  修改 UUID / 密码
5.  修改端口
—————— 查看信息 ——————
6.  查看连接信息
7.  查看服务运行状态
—————— 其他 ——————
8.  Reader 管理
9.  更新 / 指定版本 Mihomo
10. 更新 / 指定版本 Caddy
11. 更新 / 指定版本 Docker
12. 重新申请 SSL 证书
13. 更新 Linux 内核
14. 安装 BBR 加速
0.  退出
```

Reader 管理（8）

```
1. 更新 / 指定版本 Reader
2. 安装 / 更新 / 指定版本 WebView
3. 部署诊断（本机）
0. 返回主菜单
```

## 组成

| 组件 | 说明 |
| --- | --- |
| Mihomo | VLESS + Reality 服务端，默认 443 端口；只装 Shadowsocks 2022 时是 Shadowsocks 服务端，默认随机端口（10000-32767）；所有流量直连出站 |
| Caddy | 监听 80 端口（申请证书、跳转 HTTPS）和本机 8443（Reality 的回落目标），自动申请和续期证书，反代 Reader |
| Reader | Docker 运行，只在本机 8080 监听，由 Caddy 反代 |
| WebView | 为兼容的 Reader 版本提供可选的浏览器渲染，通过 Compose 私有网络访问 |
| Docker | 用 Docker 官方源安装（连不上时用系统自带的 docker.io） |
| chrony | 使用谷歌时间服务器，时区 Asia/Shanghai |

Mihomo、Caddy 和 Reader 默认关闭服务日志输出。

## Reader

Reader Next 1.2.4 与 WebView Next 1.1.0 起支持书源工作区的「验证调试」。通过「8. Reader 管理」→「2. 安装 / 更新 / 指定版本 WebView」安装或更新受支持的 WebView 后，脚本自动为两个容器设置同一份验证密钥。已有 WebView 可在此菜单重选当前版本补齐配置。重装 Reader 或更新 WebView 时会继续使用已保存的密钥。WebView 通过 Compose 私有网络访问。

- 安装完成后打开 `https://你的域名`（端口不是 443 时要带上端口），点「注册」创建账号
- 第一个注册的账号就是管理员
- 默认只能注册 1 个账号，注册之后别人就无法再注册
- 用户名至少 5 位，只能用小写字母和数字；密码至少 8 位
- 必须登录才能使用

### 部署恢复与诊断

- 菜单 8 → 3 检查 Reader 本机 HTTP、Caddy 证书与本机 HTTPS、WebView 服务 HTTP 和 Chromium 渲染。渲染检查只在 WebView 容器内访问临时本机页面，输出只含各阶段状态。诊断不改变日志设置，也不显示密钥、容器环境或配置内容。
- 菜单 8 → 2 可输入当前已安装的 WebView 版本，同步已有服务的运行配置。脚本复用同版本已安装镜像和有效的托管密钥，匹配的容器无需重建，已停止且保持原镜像的容器会保留停止状态。
- 如果提示托管密钥缺失或无效，先恢复原 `/etc/mihomo-next/webview-verification.env`，设为 root 所有且权限 `600`。文件只包含一行 `WEBVIEW_INTERACTIVE_TOKEN`，值为 64 位小写十六进制。核对 Compose 中的环境覆盖项，再通过菜单 8 → 2 重跑。请勿把密钥、完整 `docker inspect` 或 `docker compose config` 输出贴到问题报告。
- Reader 继续使用原有数据卷，WebView 停止时仍能使用 Reader 和无需 WebView 的书源。如果 TLS 尚未就绪，检查域名是否指向服务器、外网能否访问 80 端口，以及选择的 HTTPS 外部端口是否正确。HTTP 只为已配置域名跳转，证书申请和续期仍由 Caddy 管理。
- WebView 的 `RENDER_TIMEOUT_MS` 和 Reader 的 `REQUEST_TIMEOUT_SECS` 默认分别为 15000 毫秒和 15 秒。自行调整两者时，应让 Reader 的请求时限覆盖 WebView 的渲染时限以及请求传输时间。新设置需要重新创建对应容器后才会生效。

Reader 的更多用法和设置见 [reader-next](https://github.com/1432433gg/reader-next)。

## 目录

| 路径 | 说明 |
| --- | --- |
| `install.sh` | 安装脚本 |
| `mihomo/vless-reality.yaml` | Mihomo 配置（VLESS + Reality） |
| `mihomo/shadowsocks-2022.yaml` | Mihomo 配置（Shadowsocks 2022） |
| `caddy/caddy.json` | Caddy 配置 |
| `reader/reader.env` | Reader 设置 |
| `docker/docker-compose.yaml` | Reader 单容器配置 |
| `docker/docker-compose.webview.yaml` | Reader 和 WebView 配置 |
| `docker/webview-seccomp.json` | Chromium 沙盒配置 |
| `systemd/mihomo.service` | Mihomo 服务 |
| `systemd/caddy.service` | Caddy 服务 |
| `chrony/google.conf` | 谷歌时间服务器 |
| `apt/archive.list` | Debian 10 / 11 的归档软件源 |
| `LICENSE` | MIT 许可证 |

配置文件里的 `{{DOMAIN}}`、`{{PORT}}` 等在安装时自动填入。只下载 `install.sh` 运行时，脚本会从本仓库下载这些文件。

## 文件位置

| 路径 | 内容 |
| --- | --- |
| `/etc/mihomo/config.yaml` | Mihomo 配置 |
| `/etc/caddy/caddy.json` | Caddy 配置 |
| `/var/lib/caddy` | 证书 |
| `/etc/mihomo-next/info.conf` | 安装方式、域名、端口、UUID、密钥、Shadowsocks 密码 |
| `/etc/mihomo-next/docker-compose.yaml` | Reader 的 Docker 配置 |
| `/etc/mihomo-next/reader.env` | Reader 设置 |
| `/etc/mihomo-next/webview-verification.env` | Reader 和 WebView 共用的工作区验证密钥，仅 root 可读写 |
| `/etc/mihomo-next/webview-version` | WebView 安装或更新成功后记录的版本号 |
