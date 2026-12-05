#!/usr/bin/env bash
# Exercise both install modes with local files and mocked host commands.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
source "$repo/install.sh"
root=$(mktemp -d)
trap '[[ -n $root ]] && rm -rf -- "$root"' EXIT
STATE_DIR=$root/state
MIHOMO_CONF_DIR=$root/mihomo
CADDY_CONF_DIR=$root/caddy
CADDY_XDG=$root/data
CADDY_DATA=$CADDY_XDG/caddy
MIHOMO_CONF=$MIHOMO_CONF_DIR/config.yaml
CADDY_CONF=$CADDY_CONF_DIR/caddy.json
MIHOMO_SERVICE=$STATE_DIR/mihomo.service
CADDY_SERVICE=$STATE_DIR/caddy.service
MIHOMO_BIN=$root/mihomo-validator
CADDY_BIN=$root/caddy-validator
export FIXTURE_CALLS="$STATE_DIR/calls"
mkdir -p "$STATE_DIR" "$MIHOMO_CONF_DIR" "$CADDY_CONF_DIR"
DOMAIN=reader.example.invalid
PORT=9443
UUID=123e4567-e89b-12d3-a456-426614174000
PRIVATE_KEY=fixture-private-key
PUBLIC_KEY=fixture-public-key
SS_PASSWORD=AAAAAAAAAAAAAAAAAAAAAA==
export FAIL_MIHOMO=0 FAIL_CADDY=0
cat >"$MIHOMO_BIN" <<'VALIDATOR'
#!/usr/bin/env bash
[[ $1 == -t && $2 == -d && $4 == -f ]] || exit 2
printf 'validated mihomo\n' >>"$FIXTURE_CALLS"
[[ $FAIL_MIHOMO == 0 ]] || { echo fixture-private-diagnostic; exit 1; }
grep -Eq 'type: (vless|shadowsocks)' "$5"
VALIDATOR
cat >"$CADDY_BIN" <<'VALIDATOR'
#!/usr/bin/env bash
[[ $1 == validate && $2 == --config ]] || exit 2
printf 'validated caddy\n' >>"$FIXTURE_CALLS"
[[ $FAIL_CADDY == 0 ]] || { echo fixture-private-diagnostic; exit 1; }
grep -Fq '"dial": "127.0.0.1:8080"' "$3"
VALIDATOR
chmod +x "$MIHOMO_BIN" "$CADDY_BIN"

new_uuid() { printf '%s\n' "$UUID"; }
generate_keys() { :; }
install_mihomo() { :; }
install_caddy() { :; }
configure_chrony() { :; }
sleep() { :; }
save_info() { printf '%s:%s\n' "$MODE" "$PORT" >"$STATE_DIR/saved"; }
systemctl() {
  printf 'systemctl %s\n' "$*" >>"$FIXTURE_CALLS"
  case "$1" in
    is-active) [[ -f $STATE_DIR/${!#}.active ]] ;;
    is-enabled) echo enabled ;;
    start|restart) touch "$STATE_DIR/$2.active" ;;
    stop) rm -f -- "$STATE_DIR/$2.active" ;;
    *) : ;;
  esac
}
lsof() { printf 'lsof %s\n' "$*" >>"$FIXTURE_CALLS"; return 1; }
reader_owned() { return 1; }
cert_exists() { [[ -f $STATE_DIR/cert-issued ]]; }
curl() {
  [[ $* == *'--max-time 3'* &&
     $* == *"--resolve $DOMAIN:$CADDY_TLS_PORT:127.0.0.1"* ]] || return 1
  printf '%s' "${FIXTURE_ROUTE_STATUS:-502}"
}

MODE=reality
prepare_reality_ports >"$STATE_DIR/output"
disable_firewall >>"$STATE_DIR/output"
finish_reality_install >>"$STATE_DIR/output"
grep -Fq 'flow: xtls-rprx-vision' "$MIHOMO_CONF"
grep -Fq "https://$DOMAIN:9443{http.request.uri}" "$CADDY_CONF"
grep -Fq "\"host\": [\"$DOMAIN\"]" "$CADDY_CONF"
grep -Fq '"status_code": 404' "$CADDY_CONF"
for port in 80 9443 8443 8080; do grep -Fq -- "-iTCP:$port -sTCP:LISTEN" "$FIXTURE_CALLS"; done
for service in nftables ufw; do grep -Fq "systemctl disable $service" "$FIXTURE_CALLS"; done

caddy_certificate_status >"$STATE_DIR/pending"
grep -Fq '正在等待有效证书' "$STATE_DIR/pending"
touch "$STATE_DIR/cert-issued"
caddy_certificate_status >"$STATE_DIR/not-ready"
grep -Fq 'HTTPS 握手或 Reader 路由尚未就绪' "$STATE_DIR/not-ready"
FIXTURE_ROUTE_STATUS=200 caddy_certificate_status >"$STATE_DIR/ready"
grep -Fq '本机 HTTPS 和 Reader 路由已就绪' "$STATE_DIR/ready"

cp "$MIHOMO_CONF" "$root/original-mihomo"
cp "$CADDY_CONF" "$root/original-caddy"
PORT=443
CONFIG_STATE=default
if FAIL_CADDY=1 with_ingress_rollback configure_ingress_port >"$STATE_DIR/failure" 2>&1; then exit 1; fi
cmp -s "$MIHOMO_CONF" "$root/original-mihomo"
cmp -s "$CADDY_CONF" "$root/original-caddy"
grep -Fxq 'reality:9443' "$STATE_DIR/saved"
test -f "$STATE_DIR/mihomo.active"
test -f "$STATE_DIR/caddy.active"
! grep -Fq fixture-private-diagnostic "$STATE_DIR/failure"
write_caddy_config
grep -Fq "https://$DOMAIN{http.request.uri}" "$CADDY_CONF"
echo 'PASS Reality ports and firewall calls, configured-host redirect, TLS phases, Caddy validation rollback'

MODE=ss
PORT=23456
with_ingress_rollback configure_ss_ingress >"$STATE_DIR/ss"
grep -Fq 'cipher: 2022-blake3-aes-128-gcm' "$MIHOMO_CONF"
grep -Fq 'udp: true' "$MIHOMO_CONF"
grep -Fq -- '-iTCP:23456 -sTCP:LISTEN' "$FIXTURE_CALLS"
cp "$MIHOMO_CONF" "$root/original-ss"
PORT=23457
if FAIL_MIHOMO=1 with_ingress_rollback configure_ss_ingress >"$STATE_DIR/ss-failure" 2>&1; then exit 1; fi
cmp -s "$root/original-ss" "$MIHOMO_CONF"
grep -Fxq 'ss:23456' "$STATE_DIR/saved"
test -f "$STATE_DIR/mihomo.active"
! grep -Eq 'fixture-private-diagnostic|AAAAAAAAAAAAAAAAAAAAAA==' "$STATE_DIR/ss-failure"
echo 'PASS Shadowsocks 2022 transport, selected port, invalid Mihomo recovery and redacted diagnostics'
