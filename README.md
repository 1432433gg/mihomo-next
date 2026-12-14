# Mihomo Next 1.2.2

支持 Debian 10 及以上、Ubuntu 20.04 及以上，架构为 amd64 或 arm64。请用 root 运行。

1.2.0 和 1.2.1 可直接升级脚本。若保留了 1.1.x 的 `/etc/mihomo-next/info.conf`，请备份数据并重装系统。脚本不迁移旧版安装，也不提供卸载功能。

## 运行脚本

```bash
wget -N https://raw.githubusercontent.com/1432433gg/mihomo-next/main/install.sh && chmod +x install.sh && ./install.sh
```

缺少 wget 时，先运行 `apt update && apt install -y wget`。单独下载的脚本会按需从 `main` 获取模板。

**首次安装会关闭 ufw 和 nftables。** 请提前设置访问控制。脚本会将时区设为 `Asia/Shanghai`，使用 chrony 和 Google 时间服务器校时。

## 选择部署

| 主菜单 | 安装内容 | 端口和域名 |
| --- | --- | --- |
| 1 | Mihomo + VLESS Reality + Caddy + Reader | VLESS 与 Reader 共用公网端口，默认 443。 |
| 2 | Mihomo + Shadowsocks 2022 | 随机推荐 10000 至 32767 的空闲端口，放行 TCP 和 UDP，无需域名或 Docker。 |
| 3 | Caddy + Reader | 使用域名和 HTTPS 端口，默认 443。 |

选项 1 单独使用。选项 2 和 3 可按任意顺序组合，须使用不同端口。重复安装会保留已有的域名、端口、凭据和 Reader 设置。

安装 Reader 前，将域名解析到服务器 IPv4，并放行 TCP 80 和所选公网端口。80、8080、8443 为保留端口。首次访问 `https://你的域名` 时请及时注册管理员账号，非默认端口需写在域名后。详见 [Reader 使用说明](https://github.com/1432433gg/reader-next)。

## 日常管理

| 主菜单 | 操作 |
| --- | --- |
| 4. 管理 Deployment | 按已安装组件修改 UUID、SS 密码或端口，重新申请证书，管理组件版本或安装 WebView。 |
| 5. 查看 Deployment | 查看部署、服务状态和版本、证书、时间同步、内核及拥塞控制。 |
| 6. 查看 Connection | 查看上次保存的连接信息，页面含密码或 UUID，请勿公开截图。 |
| 7. 更新 Linux 内核 | 仅支持 Debian。 |
| 8. 安装 BBR 加速 | 运行 BBR 安装脚本。 |
| 9. 升级脚本 | 从 `main` 更新独立脚本。 |
| 0. 退出脚本 | 子菜单中的 `0` 返回主菜单。 |

### 选择组件版本

菜单 4 中，Mihomo、Caddy、Docker、Reader 和 WebView 均可**直接回车检查最新版，或输入版本号升级、降级或重装同一版本**。Docker 使用当前软件源。编辑 `reader.env` 后，选择更新 Reader 并回车即可应用设置。

更新可能中断服务，Docker 重启还会影响其他容器。更新程序可能加载尚未同步的磁盘配置，连接记录不会随之更新。降级前请核对数据兼容性并备份。

### 同步连接信息

可自定义 Mihomo 的 DNS、代理、策略组、提供方和路由规则。仅修改路由不会触发连接变更提示。保留原监听器名称、类型和监听地址，VLESS 仅支持单用户。

手动编辑 `/etc/mihomo/config.yaml` 后，选择 **6 → 1** 校验并重载。仅查看不会写入文件或重载服务。若同步失败，页面仍显示上次保存的值，重载可能已生效。检查配置和服务后可重试。单独部署 Reader 时无需同步。

新安装通过本机 Unix 套接字核对生效的路由。旧配置仅改路由时，如无法确认重载，请在 YAML 顶层添加 `external-controller-unix: /etc/mihomo-next/mihomo.sock` 后重试。该接口可管理 Mihomo，请保持 `/etc/mihomo-next` 归 root 所有且权限为 `700`。

- SS 支持端口、加密方式、密码和 UDP 开关。使用与算法匹配的 Base64 密钥。
- VLESS 支持共用端口、UUID、流控、SNI、短 ID 和 Reality 私钥。公钥由私钥推导，私钥不会显示。
- 请用菜单 4 修改 VLESS 共用端口，以保持 Caddy 跳转一致。Reality 必须直连本机 `127.0.0.1:8443`。旧配置使用自定义路由时，可在 `reality-config` 中指定 `proxy: DIRECT`。

## 配置与数据

| 位置 | 用途 |
| --- | --- |
| `/etc/mihomo/config.yaml` | Mihomo 监听和路由 |
| `/etc/caddy/caddy.json`、`/var/lib/caddy` | Caddy 配置和证书 |
| `/etc/mihomo-next/deployment.conf` | 部署记录和凭据，仅限 root 读取 |
| `/etc/mihomo-next/reader/` | 在 `reader.env` 中调整设置，脚本会重新生成 `docker-compose.yaml` |
| `/etc/mihomo-next/webview/` | 共享令牌 `verification.env`、版本记录和 seccomp 配置 |

Reader 数据保存在 Docker 数据卷中，请单独备份，勿删除。WebView 交互验证需要 Reader 1.2.4 及以上和 WebView 1.1.0 及以上。请妥善保管共享令牌和连接凭据。
