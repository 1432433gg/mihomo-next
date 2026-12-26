#!/usr/bin/env bash
# Set VALIDATE_LIVE_TOOLS=1 to require all three command-line validators.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
source "$repo/install.sh"
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
for dir in docker systemd chrony apt; do [[ ! -e $repo/$dir ]]; done
for path in mihomo/{vless-reality.yaml,shadowsocks-2022.yaml,mihomo.service} \
  caddy/{caddy.json,caddy.service} reader/{reader.env,webview.env,docker-compose.yaml} \
  webview/{docker-compose.yaml,webview.env,webview-seccomp.json} system/{chrony-google.conf,apt-archive.list}; do
  [[ -s $repo/$path ]] || { echo "Missing $path"; exit 1; }
done
for file in "$repo"/reader/*.yaml; do
  grep -Fxq '      - 127.0.0.1:{{READER_PORT}}:8080' "$file"
  if sed '/^      - 127\.0\.0\.1:{{READER_PORT}}:8080$/d' "$file" | grep -E '8443|8080|2022-blake3-aes-128-gcm'; then exit 1; fi
done
grep -Fxq 'SERVER_PORT=8080' "$repo/reader/reader.env"
if grep -E '8443|8080|2022-blake3-aes-128-gcm' "$repo"/mihomo/*.yaml "$repo/caddy/caddy.json"; then exit 1; fi
for file in "$repo"/mihomo/*.yaml; do
  grep -Fxq 'ipv6: false' "$file"
  grep -Fxq '    listen: 0.0.0.0' "$file"
done
if grep -Eq 'stage_webview|stage_compose_image|webview_attachment_network' "$repo/install.sh"; then exit 1; fi
STATE_DIR=$root/state
state_paths
mkdir -p "$STATE_DIR/reader" "$WEBVIEW_DIR"
cp "$repo/reader/reader.env" "$READER_ENV"
cp "$repo/webview/webview-seccomp.json" "$PROFILE_FILE"
cp "$READER_ENV" "$STATE_DIR/reader/.reader.env"
printf 'WEBVIEW_INTERACTIVE_TOKEN=%s\n' "$(openssl rand -hex 32)" >"$WEBVIEW_DIR/.token.env"
if [[ ${VALIDATE_LIVE_TOOLS:-0} == 1 ]]; then
  mihomo -v
  caddy version
  docker compose version
  MIHOMO_BIN=$(command -v mihomo)
  generate_keys
  CADDY_BIN=$(command -v caddy)
else
  echo 'SKIP external config validators (set VALIDATE_LIVE_TOOLS=1)'
  docker() { [[ $1 == compose ]]; }
  PRIVATE_KEY=fixture
fi
DOMAIN=example.invalid
UUID=11111111-1111-4111-8111-111111111111
SS_PASSWORD=AAAAAAAAAAAAAAAAAAAAAA==
MIHOMO_CONF_DIR=$root/mihomo
MIHOMO_CONF=$MIHOMO_CONF_DIR/config.yaml
CADDY_XDG=$root
CADDY_CONF=$root/caddy.json
# Standalone downloads use the candidate's bytes in place of published main.
for source in local standalone; do (
  if [[ $source == standalone ]]; then
    SCRIPT_DIR=$root/empty
    TEMPLATE_DIR=$root/cache
    mkdir "$SCRIPT_DIR"
    wget() {
      [[ $4 == -O && $6 == "$REPO_RAW"/mihomo/* ]]
      cp "$repo/${6#"$REPO_RAW/"}" "$5"
    }
  fi
  for PROXY in ss vless; do
    SS_PORT=15555 VLESS_PORT=443
    rm -f "$MIHOMO_CONF"
    write_mihomo_config
    [[ $(stat -c %a "$MIHOMO_CONF") == 600 ]]
    if grep -Eq 'external-controller|^[[:space:]]*proxy:|\{\{' "$MIHOMO_CONF"; then exit 1; fi
    grep -Fxq '  - MATCH,DIRECT' "$MIHOMO_CONF"
    if [[ $PROXY == vless ]]; then grep -Fq 'dest: 127.0.0.1:8443' "$MIHOMO_CONF"; fi
    if [[ ${VALIDATE_LIVE_TOOLS:-0} == 1 ]]; then check_mihomo_config; fi
    echo "PASS $source $PROXY mode 0600"
    sed -E 's/((private-key|password|uuid): ).*/\1[redacted]/' "$MIHOMO_CONF"
  done
); done
for PROXY in ss vless ''; do
  for port in 443 15443; do
    SS_PORT=$port VLESS_PORT=$port READER_PUBLIC_PORT=$port
    if [[ -n $PROXY ]]; then
      write_mihomo_config
      grep -Fq "port: $port" "$MIHOMO_CONF"
      if [[ ${VALIDATE_LIVE_TOOLS:-0} == 1 ]]; then check_mihomo_config; fi
    fi
    if [[ $PROXY != ss ]]; then
      write_caddy_config
      if [[ $PROXY == vless ]]; then listen=127.0.0.1:8443; else listen=:$port; fi
      grep -Fq '"listen": [":80"]' "$CADDY_CONF"
      grep -Fq "\"listen\": [\"$listen\"]" "$CADDY_CONF"
      grep -Fq '"module": "acme"' "$CADDY_CONF"
      grep -Fq 'max-age=31536000"' "$CADDY_CONF"
      grep -Fq '127.0.0.1:8080' "$CADDY_CONF"
      if [[ $port == 443 ]]; then grep -Fq 'host}{http.request.uri}' "$CADDY_CONF"
      else grep -Fq "host}:$port{http.request.uri}" "$CADDY_CONF"; fi
      if [[ ${VALIDATE_LIVE_TOOLS:-0} == 1 ]]; then check_caddy_config; fi
    fi
    echo "PASS ${PROXY:-reader} port $port"
  done
done
cd /
bind=127.0.0.1 listen_port=8050 remote_url="" WEBVIEW_TAG="" READER_PUBLIC_PORT=443 READER_VERSION=1.3.0
render_service "$STATE_DIR" reader
cp "$COMPOSE_FILE" "$root/plain"
WEBVIEW_TAG=2.0.0-lite
render_service "$STATE_DIR" reader
render_service "$STATE_DIR" webview
for file in "$COMPOSE_FILE" "$WEB_COMPOSE"; do
  grep -q 'restart: unless-stopped' "$file"
  grep -q 'driver: none' "$file"
  grep -q 'name: mihomo-next-render' "$file"
done
grep -Fq 'seccomp=./webview-seccomp.json' "$WEB_COMPOSE"
grep -Fq '127.0.0.1:8080:8080' "$COMPOSE_FILE"
grep -Fq 'reader-data:/app/storage' "$COMPOSE_FILE"
if grep -Eq 'reader-data|ports:' "$WEB_COMPOSE"; then exit 1; fi
sed '/\.token.env/d; /environment:/d; /REMOTE_WEBVIEW_URL/d; /^$/d' "$COMPOSE_FILE" >"$root/paired"
sed '/^$/d' "$root/plain" | diff -u - "$root/paired"
echo 'PASS independent projects, Reader invariants, shared DNS and local-only WebView'
