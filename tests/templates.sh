#!/usr/bin/env bash
# Set VALIDATE_LIVE_TOOLS=1 to require all three command-line validators.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
source "$repo/install.sh"
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
for dir in docker systemd chrony apt; do [[ ! -e $repo/$dir ]]; done
for path in mihomo/{vless-reality.yaml,shadowsocks-2022.yaml,mihomo.service} \
  caddy/{caddy.json,caddy.service} reader/{reader.env,docker-compose.yaml} \
  webview/{docker-compose.webview.yaml,webview-seccomp.json} system/{chrony-google.conf,apt-archive.list}; do
  [[ -s $repo/$path ]] || { echo "Missing $path"; exit 1; }
done
for file in "$repo"/{reader,webview}/*.yaml; do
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
ensure_webview_workspace_token >/dev/null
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
render_compose "$COMPOSE_FILE" 1.2.6
render_compose "$STATE_DIR/reader/both.yaml" 1.2.6 1.1.2
sed -n '/^  reader:/,/^volumes:/{ /^volumes:/!p; }' "$COMPOSE_FILE" >"$root/plain"
sed -n '/^  reader:/,/^    environment:/{ /verification.env/d; /^    environment:/!p; }' "$STATE_DIR/reader/both.yaml" >"$root/paired"
diff -u "$root/plain" "$root/paired"
[[ $(grep -c 'restart: unless-stopped' "$STATE_DIR/reader/both.yaml") == 2 ]]
[[ $(grep -c 'driver: none' "$STATE_DIR/reader/both.yaml") == 2 ]]
grep -Fq 'seccomp=../webview/webview-seccomp.json' "$STATE_DIR/reader/both.yaml"
grep -Fq 'condition: service_healthy' "$STATE_DIR/reader/both.yaml"
grep -Fq '127.0.0.1:8080:8080' "$COMPOSE_FILE"
echo 'PASS template layout, identical Reader service and both Compose files'
