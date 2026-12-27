# Mihomo Next 1.3.0

支持 Debian 10 及以上、Ubuntu 20.04 及以上，架构为 amd64 或 arm64。支持 Docker Compose v1 和 v2。请用 root 运行。

## 运行脚本

**首次安装（含单独安装 WebView）会关闭并禁用 ufw 和 nftables。** 请提前设置访问控制。

```bash
wget -N https://raw.githubusercontent.com/1432433gg/mihomo-next/main/install.sh && chmod +x install.sh && ./install.sh
```

缺少 wget 时，先运行 `apt update && apt install -y wget`。单独下载的脚本按需从 `main` 获取模板。在仓库目录运行 `bash install.sh` 可使用本地模板。

<a name="deployment-compatibility-and-backups"></a>

### 旧版部署

仅支持管理用 1.3.0 及以上版本脚本创建的部署。更新脚本不会迁移旧版部署。

1. 备份配置、证书、凭据和 Reader 数据卷，保留隐藏文件及未同步的修改。确认备份可恢复。
2. 在干净环境中重新安装所需服务，无需重装 Linux。
3. 停止相关服务后恢复兼容的数据，保留新部署记录。重新配置并确认服务正常后，再停用旧部署。

## 选择部署

| 主菜单 | 安装内容 | 端口和域名 |
| --- | --- | --- |
| 1 | Mihomo + VLESS Reality + Caddy + Reader | VLESS 与 Reader 共用公网端口，默认 443。 |
| 2 | Mihomo + Shadowsocks 2022 | 随机推荐 10000 至 32767 的空闲端口，放行 TCP 和 UDP，无需域名或 Docker。 |
| 3 | Caddy + Reader | 使用域名和 HTTPS 端口，默认 443。 |

选项 1 单独使用。选项 2 和 3 可按任意顺序组合，须使用不同端口。以上部署均可加装 WebView。

安装 Reader 前，将域名解析到服务器 IPv4，放行 TCP 80 和所选公网端口。80、8080、8443 为保留端口。首次访问 `https://你的域名` 时请及时注册管理员账号，非默认端口需写在域名后。详见 [Reader 使用说明](https://github.com/1432433gg/reader-next)。

## 日常管理

| 主菜单 | 操作 |
| --- | --- |
| 4. 管理 Deployment | 修改 UUID、SS 密码或端口，重新申请 SSL 证书，更新组件，管理 WebView。 |
| 5. 查看 Deployment | 查看本机部署、服务状态和版本、证书、时间同步、内核及拥塞控制。 |
| 6. 查看 Connection | 查看或同步连接信息。页面含密码或 UUID，请勿公开截图。 |
| 7. 更新 Linux 内核 | 仅支持 Debian，可选 Generic 或 Cloud。 |
| 8. 安装 BBR | 运行 BBR 安装脚本。 |
| 9. 更新脚本 | 从 `main` 更新独立脚本。克隆的仓库请用 `git pull` 更新。 |
| 0. 退出脚本 | 子菜单中的 `0` 返回主菜单。 |

### 选择组件版本

菜单 4 中，Mihomo、Caddy、Docker、Reader 和 WebView 均可**直接回车检查最新版，或输入版本号升级、降级或重装同一版本**。Docker 使用当前软件源。

编辑 `reader.env` 后，选择「更新 Reader」并回车。更新可能中断服务，重启 Docker 会影响其他容器。降级前请备份数据。

### 同步连接信息

修改 `/etc/mihomo/config.yaml` 后，选择 **6 → 1** 校验配置、重载 Mihomo 并保存连接信息。请保留监听器名称、类型和监听地址。

- SS 支持端口、加密方式、密码和 UDP 开关。使用与算法匹配的 Base64 密钥。
- VLESS 仅支持单用户。共用端口请用菜单 4 修改，保持 Caddy 跳转一致。

## WebView 2.0

选择 **4 → 管理 WebView**。未安装任何服务时，选 **4 → 1 → 1** 安装 Lite，选 **4 → 1 → 2** 安装 Full。

| 子菜单 | 操作 |
| --- | --- |
| 1. 安装 WebView Lite | 加载动态网页。 |
| 2. 安装 WebView Full | 加载动态网页，支持手动完成站点验证。 |
| 3. 对接 WebView | 查看或同步 Reader 使用的地址和密钥。 |
| 4. 查看 WebView | 查看本机版本、类型和状态，同步监听地址、端口和密钥。 |

Lite 和 Full 二选一。回车安装最新版，或输入 `2.0.0` 等版本号。切换 Lite 和 Full 时保留密钥。对接需 Reader 1.3.0 及以上，不支持 WebView 1.x。

| 部署方式 | 设置 |
| --- | --- |
| 单独安装 | 默认监听 `127.0.0.1:8050`。跨主机使用时绑定私网地址，仅允许可信的 Reader 主机访问，勿暴露到公网。 |
| 本机对接 | 安装顺序不限。未指定远端时自动对接，共用一个密钥。加装 Reader 后自动取消 WebView 端口映射。 |
| 远程对接 | 对接成功后停止本机 WebView。远端离线时不会自动切回本机。 |

### 同步 WebView 设置

以下路径均相对于 `/etc/mihomo-next/`。修改后进入对应子菜单，选择 **1. 同步最新信息**。

| 子菜单 | 配置文件 | 设置 |
| --- | --- | --- |
| 3. 对接 WebView | `reader/webview.env` | 同时填写远端 HTTP(S) 地址 `REMOTE_WEBVIEW_URL` 和密钥 `WEBVIEW_INTERACTIVE_TOKEN`。 |
| 4. 查看 WebView | `webview/webview.env` | 单独部署时的监听地址 `WEBVIEW_BIND` 和端口 `WEBVIEW_PORT`。 |
| 4. 查看 WebView | `webview/verification.env` | 本机密钥 `WEBVIEW_INTERACTIVE_TOKEN`，可用 `openssl rand -hex 32` 生成。 |

每行填写一项，值不加引号。清空远端地址和密钥后同步，切回本机 WebView。未安装本机 WebView 时解除对接。

**两个页面均显示当前生效的密钥，请勿公开截图。** 同步前显示上次保存的值。若提示自动恢复未完成，请保留备份并检查服务状态。

## 配置与数据

| 位置 | 用途 |
| --- | --- |
| `/etc/mihomo/config.yaml` | Mihomo 监听和路由 |
| `/etc/caddy/caddy.json`、`/var/lib/caddy` | Caddy 配置和证书 |
| `/etc/mihomo-next/deployment.conf` | 部署记录和凭据，仅限 root 读取 |
| `/etc/mihomo-next/reader/reader.env` | Reader 设置 |
| `/etc/mihomo-next/webview/` | WebView 配置、密钥、版本记录和 seccomp 配置 |

Reader 数据保存在 Docker 数据卷 `reader-next_reader-data` 中，请单独备份，勿删除。密钥文件权限设为 `0600`。
