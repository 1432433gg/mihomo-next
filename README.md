# Mihomo Next 1.3.0

Run as root on Debian 10+ or Ubuntu 20.04+, amd64 or arm64. Docker deployments support Compose v1 and v2.

**The first installation, including standalone WebView, stops and disables ufw and nftables.** Set access controls outside the host first. Keep WebView on loopback or an encrypted private network. Restrict inbound traffic to trusted Reader hosts. Docker port publishing can bypass host firewall rules. The installer sets Asia/Shanghai time and configures chrony with Google time servers.

## Deployment compatibility and backups

Installer **1.3.0 is the first supported deployment baseline**. Only deployments created with this format support in-place management. Updating the script, installing a newer Reader image or editing a WebView override does not migrate a 1.2.x or earlier installation. The installer refuses legacy, incomplete and ambiguous records before setup. This includes proxy-only deployments and installations without WebView. Never add a format marker by hand.

1. Back up the existing configuration, certificates, credentials, pending edits and Reader storage before changing services. Keep a private copy of the paths listed below, including hidden files. Use a consistent snapshot or stop writes while backing up the Reader volume. Verify that the backup can be restored.
2. Use a clean host or an isolated clean service environment with no conflicting ports, service units, project names, volumes or installer files. Reinstalling Linux is unnecessary. The script never removes the previous installation for you.
3. Run the current installer there and select the desired services. Restore compatible application data from the verified backup with the application stopped. Reapply settings through the supported files and menus. Keep the fresh deployment record and applied files. Verify access and data before retiring the previous installation.

## Run the installer

```bash
wget -N https://raw.githubusercontent.com/1432433gg/mihomo-next/main/install.sh && chmod +x install.sh && ./install.sh
```

Install wget first if needed with `apt update && apt install -y wget`. A downloaded script fetches templates from the same repository's `main` branch on demand. In a checkout, run `bash install.sh` to use the adjacent templates.

| Menu | Action |
| --- | --- |
| 1 | Install Mihomo + VLESS Reality + Caddy + Reader. VLESS and Reader share the public port, default 443. |
| 2 | Install Mihomo + Shadowsocks 2022. Allow TCP and UDP on the chosen port. The installer suggests a free port from 10000 to 32767. No domain or Docker required. |
| 3 | Install Caddy + Reader with a domain and HTTPS port, default 443. |
| 4. 管理 Deployment | Change ports, UUID or password, reissue SSL certificates, update components and manage WebView. Available before installation. |
| 5. 查看 Deployment | Check local services, versions, Docker source, certificate, clock, kernel and congestion control. |
| 6. 查看 Connection | View saved connection details or synchronize proxy settings. Protect screenshots and terminal history. |
| 7. 更新 Linux 内核 | Install the Generic or Cloud kernel on Debian. Follow the restart prompt. |
| 8. 安装 BBR | Run the BBR installation script. |
| 9. 更新脚本 | Update the standalone script from main. Use git pull in a checkout. |
| 0 | Return to the main menu from a submenu or exit at the main menu. |

Choose 1 exclusively or combine 2 and 3 in either order with different ports. You can add WebView to any of these installations. Reinstallation preserves domains, ports, credentials and Reader settings.

Before installing Reader, point the domain at the server's IPv4 address. Allow TCP 80 and the public port. Reserve 80, 8080 and 8443 for Caddy and Reader. Register the first administrator promptly at `https://your-domain`, adding the port if it differs from 443. See [Reader Next](https://github.com/1432433gg/reader-next).

## WebView 2.0

Use Reader 1.3.0 or later for pairing. Existing WebView 1.x installations are unsupported. This installer leaves them intact. Back up the installation before changing versions.

From **4 → 管理 WebView** (the last numbered action), select one edition. On an empty host this is **4 → 1 → 1** for Lite or **4 → 1 → 2** for Full. Lite renders dynamic pages. Full supports interactive verification as well. Press Enter for the latest stable release or specify a numeric version such as `2.0.0`. The installer appends the edition once, for example `2.0.0-lite`. Selecting the other edition replaces the current one while keeping its key.

- **Standalone** works without a domain, proxy or Reader. The default binding is `127.0.0.1:8050`. To serve another host, bind to the server's private interface, for example `10.20.0.2` on a VPN, and limit network access before synchronizing. Never expose this service through a public reverse proxy.
- **Local pairing** is automatic in either installation order. Adding Reader removes the standalone port mapping. Reader uses `http://webview:8050` on the shared Docker network. Installing Reader alone leaves it unpaired. It never installs a renderer automatically.
- **Remote pairing** uses a single explicit override. Once verified, Reader keeps this choice through outages and updates. A locally installed renderer stays stopped, including after Docker restarts. There is no automatic fallback. Manage the remote host separately.

### Edit and synchronize

Both WebView pages display copyable **live secrets** to root. Keep terminal recordings private. Edit only the indicated files under `/etc/mihomo-next/`. Use literal, unquoted values, one assignment per line. Generate a new key with `openssl rand -hex 32`. Keep secret files at mode 0600 inside root-only directories. Never share Docker inspection output, expanded Compose configuration or private backups.

| WebView menu | Editable files | Apply with 1. 同步最新信息 |
| --- | --- | --- |
| 3. 对接 WebView | `reader/webview.env` | Set both `REMOTE_WEBVIEW_URL` and `WEBVIEW_INTERACTIVE_TOKEN` to the private HTTP(S) service address and its key. Reader checks authenticated capabilities. Clear **both** values and synchronize to use local WebView again, or to disconnect if none is installed. |
| 4. 查看 WebView | `webview/webview.env` and `webview/verification.env` | Set `WEBVIEW_BIND` and `WEBVIEW_PORT` for standalone use. Change the local `WEBVIEW_INTERACTIVE_TOKEN` here only. A local pair shares that key. With remote pairing, the new local key is saved for later. |

Use an IP literal for the binding and a free port from 1 to 65535, excluding reserved ports. Use a remote base URL without credentials, query or fragment. Keys must have at least 32 bytes. Hex or base64 works. Do not put pairing variables into `reader/reader.env`.

Comments, blank lines, line endings and assignment order alone do not trigger synchronization. Invalid edits remain pending until corrected. A pending change shows the previous applied values until you synchronize that page. Viewing a page never applies edits. On failure, check the address, key, port, image and network, then correct the pending file and retry. If automatic recovery is incomplete, keep the reported private backup and inspect service state before retrying.

## Component versions and proxy details

In menu 4, press Enter to check for updates or enter a version to upgrade, downgrade or reinstall Mihomo, Caddy, Docker or Reader. Docker follows its installed package source. To apply `reader/reader.env`, choose 更新 Reader and press Enter. Updates can interrupt services. Docker restarts can affect other containers. Back up data and check compatibility before downgrading. A service restart may read proxy changes before the saved connection record has been synchronized.

After editing `/etc/mihomo/config.yaml`, choose **6 → 1** for SS or VLESS. This validates the full configuration, reloads Mihomo, checks listeners and saves connection fields. It does not initiate a client connection or test routing. Merely viewing is read-only. Routing, DNS, sniffing and outbound changes alone will not trigger a warning. If synchronization fails, the previous fields remain visible. Check the running service because reload may have succeeded. Reader alone needs no connection sync.

Keep the managed listener name, type and bind address. SS supports port, cipher, matching base64 password and UDP. Single-user VLESS supports the shared port, UUID, flow, SNI, Short ID and Reality private key. Only the derived public key is shown. Change shared ports through menu 4 to keep Caddy redirects aligned.

## Managed files and storage

- `/etc/mihomo/config.yaml` holds proxy listeners and routing. Caddy uses `/etc/caddy/caddy.json` and `/var/lib/caddy`.
- `/etc/mihomo-next/deployment.conf` records installed components and credentials. The installer manages hidden applied settings, both projects' `docker-compose.yaml` files, `webview/version` and `webview/webview-seccomp.json`.
- The `reader-next` project keeps the `reader-data` volume and maps Reader to `127.0.0.1:8080`. Back up this volume separately. The independent `webview-next` project shares the `mihomo-next-render` network and has no access to the Reader volume. Keep the Chromium sandbox enabled.
