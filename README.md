# Mihomo Next 1.2.0

Run as root on Debian 10+ or Ubuntu 20.04+ (amd64 or arm64). **1.2.0 requires a clean system.** It refuses installation, management and viewing if `/etc/mihomo-next/info.conf` from 1.1.x exists. Reinstall the OS before using 1.2.0 on those servers. There is no migration or uninstall action.

```bash
wget -N https://raw.githubusercontent.com/1432433gg/mihomo-next/main/install.sh && chmod +x install.sh && ./install.sh
```

The command follows the published main branch. To test a candidate, run `bash install.sh` from its complete checkout. A local template takes precedence. Missing templates are fetched individually from main, once per action. Install wget first with `apt update && apt install -y wget` if needed.

## Choose a deployment

| Menu | Deployment | Public entry point |
| --- | --- | --- |
| 1 | VLESS Reality with Mihomo, Caddy and Reader | The VLESS and Reader HTTPS port defaults to 443. Caddy receives fallback traffic on 127.0.0.1:8443. |
| 2 | Shadowsocks 2022 with Mihomo only | TCP and UDP on a suggested free port from 10000 to 32767. No domain or Docker required. |
| 3 | Reader with Caddy | Direct HTTPS on port 443 by default, or a port you choose. |

Option 1 is exclusive. Options 2 and 3 can coexist in either order on different ports. Repeating an install reuses its domain, ports, credentials, Reader settings and saved version. Use management for changes. The first install configures chrony with Google time servers, sets Asia/Shanghai time and disables ufw and nftables. Set the host's access rules accordingly.

For options 1 and 3, point the domain to the host's IPv4 address and allow inbound TCP on port 80 for ACME and redirects, plus the public port. Ports 80, 8080 and 8443 are reserved. Reader binds only to 127.0.0.1:8080. Open `https://your-domain` (include the port if different from 443). The first registered user becomes administrator. The default account limit is one. [Reader documentation](https://github.com/1432433gg/reader-next).

## Management and system menu

- **4 管理 Deployment** numbers only available actions. VLESS offers UUID and shared port changes. Shadowsocks offers password and SS port changes. Standalone Reader offers its own HTTPS port change. With both deployments, the SS controls come first. Reader deployments also offer certificate reissue. Installed components follow in order, Mihomo, Caddy, Docker, Reader and optional WebView. Enter a version or press Enter for the latest. Submenu 0 returns to the main menu.
- **5 查看 Deployment** shows connection details, component status and versions, time synchronization, certificate status where applicable, kernel and congestion control. The output includes credentials.
- **6** updates the Linux kernel on Debian only. **7** runs the BBR installer. **0** updates a standalone script from main. Use Git to update a checkout. Each action exits after it runs.

Install or update WebView through item 4 with a compatible Reader image. The full paired Compose file uses a private network, a health check and the Chromium seccomp profile. Both containers load the same verification token. Use Reader 1.2.4+ and WebView 1.1.0+ for interactive verification. Reader data stays in the project volume. Edit `reader.env` for Reader settings. Generated Compose files are replaced on updates.

## Files

| Repository templates | Installed files |
| --- | --- |
| `mihomo/vless-reality.yaml`, `mihomo/shadowsocks-2022.yaml`, `mihomo/mihomo.service` | `/etc/mihomo/config.yaml`, `/etc/systemd/system/mihomo.service` |
| `caddy/caddy.json`, `caddy/caddy.service` | `/etc/caddy/caddy.json`, `/etc/systemd/system/caddy.service`. Certificates stay in `/var/lib/caddy`. |
| `reader/reader.env`, `reader/docker-compose.yaml` | `/etc/mihomo-next/reader/reader.env`, `/etc/mihomo-next/reader/docker-compose.yaml` |
| `webview/docker-compose.webview.yaml`, `webview/webview-seccomp.json` | The paired file replaces `reader/docker-compose.yaml` under the state directory. The profile is `/etc/mihomo-next/webview/webview-seccomp.json`. |
| `system/chrony-google.conf`, `system/apt-archive.list` | Managed chrony block and, only when needed on Debian 10/11, `/etc/apt/sources.list`. |

The installer also writes `/etc/systemd/system/mihomo.service.d/10-mihomo-next-ipv4.conf` to restrict IPv6 sockets for Mihomo. This leaves the system-wide IPv6 setting unchanged.

The state directory `/etc/mihomo-next` has mode 700. Its `deployment.conf` (600) stores deployment settings and credentials. The optional `webview/verification.env` (600) stores the shared token and `webview/version` records the last successful WebView version.

## Verification

Use a Git clone with history for the standalone upgrade test. Run `bash -n install.sh` and each script in `tests/` with Bash. Set `VALIDATE_LIVE_TOOLS=1` for `tests/templates.sh` to require Mihomo, Caddy and Docker Compose on PATH. The fixture suite simulates host operations and container failures in temporary directories.
