#!/usr/bin/env bash
# Opt-in, only inside a disposable Linux runner with a private network namespace.
set -euo pipefail
if [[ ${VERIFY_LOCAL_SERVICE:-} != 1 ]]; then
  echo 'SKIP real service test (requires isolated systemd runner)'
  exit 0
fi
[[ $EUID == 0 && $(readlink /proc/1/ns/net) != "$(readlink /proc/self/ns/net)" ]]
repo=$(cd "$(dirname "$0")/.." && pwd)
source "$repo/install.sh"
umask 077
root=$(mktemp -d)
unit=connection-test-$$.service
unit_file=/run/systemd/system/$unit
[[ ! -e $unit_file ]]
caddy_unit=connection-caddy-$$.service
caddy_file=/run/systemd/system/$caddy_unit
[[ ! -e $caddy_file ]]
export unit caddy_unit root
cleanup() {
  /usr/bin/systemctl stop "$unit" "$caddy_unit" >/dev/null 2>&1 || :
  rm -f "$unit_file" "$caddy_file"
  /usr/bin/systemctl daemon-reload
  if [[ -n ${watcher:-} ]]; then kill "$watcher" 2>/dev/null || :; fi
  rm -rf "$root"
}
trap cleanup EXIT
ip link set lo up
detect_system
MIHOMO_BIN=$root/mihomo
CADDY_BIN=$root/caddy-bin
CADDY_XDG=$root
cp "$(command -v mihomo)" "$MIHOMO_BIN"
cp "$(command -v caddy)" "$CADDY_BIN"
MIHOMO_CONF_DIR=$root/server
MIHOMO_CONF=$MIHOMO_CONF_DIR/config.yaml
STATE_DIR=$root/state
mkdir "$STATE_DIR" "$MIHOMO_CONF_DIR"
state_paths
CADDY_CONF=$root/caddy.json
cat >"$unit_file" <<EOF
[Service]
NetworkNamespacePath=/proc/$$/ns/net
ExecStart=$MIHOMO_BIN -d $MIHOMO_CONF_DIR
ExecReload=/bin/kill -HUP \$MAINPID
StandardOutput=null
StandardError=null
EOF
cat >"$caddy_file" <<EOF
[Service]
NetworkNamespacePath=/proc/$$/ns/net
WorkingDirectory=$root
Environment=XDG_DATA_HOME=$root XDG_CONFIG_HOME=$root
ExecStart=$CADDY_BIN run --config $CADDY_CONF
StandardOutput=null
StandardError=null
EOF
# Map the production name to this run's isolated systemd unit.
cat >"$root/systemctl" <<'EOF'
#!/bin/bash
case ${!#} in
  mihomo) ;;
  caddy) unit=$caddy_unit ;;
  *) exit 1 ;;
esac
echo "$*" >>"$root/trace"
if [[ $1 == reload && -e $root/suppress ]]; then
  # Simulate a read followed by a dropped apply. A file event alone must fail.
  cat "$root/server/config.yaml" >/dev/null
  exit 0
fi
if [[ $1 == reload && -e $root/dropped ]]; then exit 0; fi
exec /usr/bin/systemctl "${@:1:$#-1}" "$unit"
EOF
chmod +x "$root/systemctl"
export PATH=$root:$PATH
/usr/bin/systemctl daemon-reload
get_public_ip() { echo 192.0.2.10; }
start() {
  /usr/bin/systemctl start "$unit"
  sleep 1
  pid=$(systemctl show -p MainPID --value mihomo)
  [[ $pid -gt 1 ]]
  connection_data compare
}
apply() {
  local label=$1
  echo "Testing $label"
  cp "$MIHOMO_CONF" "$root/edited"
  if connection_data compare >/dev/null 2>&1; then echo 'edit missed'; exit 1; fi
  : >"$root/trace"
  sync_connection >"$root/output" 2>&1
  if ! grep -q '同步成功' "$root/output"; then
    echo 'FAIL verification'
    sort "$root/trace" | uniq -c
    ss -Hlnptu
    exit 1
  fi
  [[ $(grep -cx 'reload mihomo' "$root/trace") == 1 ]]
  [[ $(systemctl show -p MainPID --value mihomo) == "$pid" ]]
  [[ $(stat -c %a "$INFO_FILE") == 600 ]]
  cmp -s "$MIHOMO_CONF" "$root/edited"
  connection_data compare
  echo "PASS $label, one reload, same PID, local nonce, YAML unchanged, saved 0600"
}
# Run 6 -> 1 -> 1 against systemd. Inject only the first record replacement
# failure. The retry uses the unmodified helper and the same running process.
retry_port() (
  local kind=$1
  export scenario=live-retry
  detect_system() { OS_ID=ubuntu; }
  python3() {
    if [[ $3 == sync && ! -e $root/injected ]]; then
      command python3 -IB "$repo/tests/connection-fixture.py" "${@:3}"
    else
      if [[ $3 == sync ]]; then
        cmp -s "$INFO_FILE" "$root/before" || return 1
        [[ $(systemctl show -p MainPID --value mihomo) == "$pid" ]] || return 1
        touch "$root/first-preserved"
      fi
      command python3 "$@"
    fi
  }
  rm -f "$root/injected" "$root/first-preserved"
  mkdir -p "$STATE_DIR/reader"
  echo fixture >"$READER_ENV"
  cp "$INFO_FILE" "$root/before"
  sha256sum "$MIHOMO_CONF" "$CADDY_CONF" "$READER_ENV" >"$root/untouched"
  : >"$root/trace"
  menu <<<$'6\n1\n1\n0\n0' >"$root/view" 2>"$root/errors"
  [[ ! -s $root/errors && -f $root/injected && -f $root/first-preserved ]]
  [[ $(grep -c '配置已变更' "$root/view") == 2 ]]
  [[ $(grep -c '同步失败' "$root/view") == 1 && $(grep -c '同步成功' "$root/view") == 1 ]]
  [[ $(grep -cx 'reload mihomo' "$root/trace") == 2 ]]
  if grep -Eq '^(start|stop|restart|enable|daemon-reload)' "$root/trace"; then exit 1; fi
  [[ $(systemctl show -p MainPID --value mihomo) == "$pid" ]]
  sha256sum -c --status "$root/untouched"
  load_info
  [[ $(stat -c %a "$INFO_FILE") == 600 && $DOMAIN == example.invalid && $READER_VERSION == latest ]]
  if [[ $kind == ss ]]; then
    [[ $SS_PORT == 17777 && $READER_PUBLIC_PORT == 443 ]]
  else
    [[ $VLESS_PORT == 17777 && $READER_PUBLIC_PORT == 17777 ]]
  fi
  menu <<<$'6\n0\n0' >"$root/view" 2>"$root/errors"
  if grep -q '配置已变更' "$root/view"; then exit 1; fi
  connection_data compare
  echo "PASS R1 live $kind 16666 -> 17777, first write failed, two reloads, same PID, verified retry, clean reopen"
)
# Fail if the authenticated control exchange enters the user's proxy.
python3 - "$root" <<'PY' &
import socket, pathlib, sys, select
root = pathlib.Path(sys.argv[1])
tcp, udp = socket.socket(), socket.socket(type=socket.SOCK_DGRAM)
for s in (tcp, udp):
    s.bind(("127.0.0.1", 19876))
tcp.listen()
(root / "watching").touch()
select.select([tcp, udp], [], [])
(root / "leak").touch()
PY
watcher=$!
custom() {
  sed -i '/^rules:/,$d' "$MIHOMO_CONF"
  cat >>"$MIHOMO_CONF" <<'YAML'
dns: {enable: false}
proxies:
  - {type: socks5, name: trap, server: 127.0.0.1, port: 19876, udp: true}
rules:
  - DOMAIN,example.invalid,REJECT
YAML
  echo "  - MATCH,$1" >>"$MIHOMO_CONF"
}
load_info
PROXY=ss
SS_PORT=16666
SS_PASSWORD=$(new_ss_password)
write_mihomo_config
save_info
# Exercise real application, with both the credentials and port held fixed.
# This extra SOCKS entry point is only for observing the test policy.
echo 'socks-port: 19775' >>"$MIHOMO_CONF"
grep -Fxq "external-controller-unix: $STATE_DIR/mihomo.sock" "$MIHOMO_CONF"
[[ $(stat -c %a "$STATE_DIR") == 700 ]]
start
policy() {
  python3 - "$1" <<'PY'
import os, socket, sys
# A fresh loopback connection must reach our sink only for DIRECT.
with socket.socket() as sink, socket.create_connection(("127.0.0.1", 19775), 2) as client:
    sink.bind(("127.0.0.1", 0))
    sink.listen(1)
    sink.settimeout(1)
    client.sendall(b"\x05\x01\x00")
    assert client.recv(2, socket.MSG_WAITALL) == b"\x05\x00"
    token = os.urandom(32)
    client.sendall(b"\x05\x01\x00\x01\x7f\x00\x00\x01" +
                   sink.getsockname()[1].to_bytes(2, "big") + token)
    try:
        peer, _ = sink.accept()
    except socket.timeout:
        result = "REJECT"
    else:
        with peer:
            peer.settimeout(1)
            assert peer.recv(len(token), socket.MSG_WAITALL) == token
        result = "DIRECT"
    print("observed loopback policy", result)
    assert result == sys.argv[1]
PY
  [[ $(curl --max-time 2 -fsS --unix-socket "$STATE_DIR/mihomo.sock" http://localhost/rules | jq -r '.rules[-1].proxy') == "$1" ]]
}
policy DIRECT
sed -i 's/MATCH,DIRECT/MATCH,REJECT/' "$MIHOMO_CONF"
cp "$INFO_FILE" "$root/prior"
cp "$MIHOMO_CONF" "$root/routing"
missed=0
for hook in dropped suppress genuine; do
  : >"$root/trace"
  touch "$root/$hook"
  menu <<<$'6\n1\n0\n0' >"$root/view" 2>"$root/errors"
  rm "$root/$hook"
  [[ ! -s $root/errors && $(grep -cx 'reload mihomo' "$root/trace") == 1 ]]
  [[ $(systemctl show -p MainPID --value mihomo) == "$pid" ]]
  if grep -Eq '^(start|stop|restart|enable|daemon-reload)' "$root/trace"; then exit 1; fi
  cmp -s "$MIHOMO_CONF" "$root/routing"
  if [[ $hook == genuine ]]; then policy REJECT; result=同步成功; else
    policy DIRECT
    cmp -s "$INFO_FILE" "$root/prior"
    result=同步失败
  fi
  echo "routing-only $hook, PID $pid, $(grep -oE '同步成功|同步失败' "$root/view")"
  if ! grep -q "$result" "$root/view"; then missed=1; fi
done
if (( missed )); then echo "FAIL routing-only read without apply"; exit 1; fi
echo "PASS routing-only dropped, unrelated read, genuine apply and retry"
# A legacy file can be reloaded but cannot prove a routing-only change
# without a new private endpoint. Preserve the edit and support opting in.
sed -i '/^external-controller-unix:/d;s/MATCH,REJECT/MATCH,DIRECT/' "$MIHOMO_CONF"
cp "$MIHOMO_CONF" "$root/legacy"
cp "$INFO_FILE" "$root/prior"
sync_connection >"$root/output"
grep -q 同步失败 "$root/output"
cmp -s "$INFO_FILE" "$root/prior"
cmp -s "$MIHOMO_CONF" "$root/legacy"
sleep 1
sed -i "1i external-controller-unix: $STATE_DIR/mihomo.sock" "$MIHOMO_CONF"
sync_connection >"$root/output"
grep -q 同步成功 "$root/output"
policy DIRECT
[[ $(systemctl show -p MainPID --value mihomo) == "$pid" ]]
echo 'PASS legacy unverified policy retained, private socket retry confirmed without restart'
custom trap
sync_connection >"$root/output"
grep -q 同步成功 "$root/output"
echo "PASS SS route-only sync MATCH,trap"
# No configuration values are passed in process arguments.
rotate() {
  python3 - "$MIHOMO_CONF" "$1" <<'PY'
import base64, os, pathlib, sys, yaml
path = pathlib.Path(sys.argv[1])
doc = yaml.safe_load(path.read_bytes())
item = doc["listeners"][0]
if sys.argv[2] == "cipher":
    item["cipher"] = "2022-blake3-aes-256-gcm"
item["password"] = base64.b64encode(os.urandom(16 if "128" in item["cipher"] else 32)).decode()
path.write_text("# preserve me\n" + yaml.safe_dump(doc))
PY
}
rotate password
cp "$INFO_FILE" "$root/before"
cp "$MIHOMO_CONF" "$root/edited"
touch "$root/suppress"
sync_connection >"$root/output" 2>&1
grep -q '同步失败' "$root/output"
cmp -s "$root/before" "$INFO_FILE"
cmp -s "$root/edited" "$MIHOMO_CONF"
[[ $(systemctl show -p MainPID --value mihomo) == "$pid" ]]
rm "$root/suppress"
echo 'PASS suppressed SIGHUP with live old listener and unchanged port cannot pass new password'
apply 'SS same-port password TCP and UDP'
DOMAIN=example.invalid READER_PUBLIC_PORT=443 READER_VERSION=latest
save_info
write_caddy_config
sed -i 's/port: 16666/port: 17777/' "$MIHOMO_CONF"
retry_port ss
load_info
rotate cipher
apply 'SS with Reader cipher and password TCP and UDP'
[[ $READER_PUBLIC_PORT == 443 && $SS_PORT == 17777 ]]
sed -i 's/udp: true/udp: false/' "$MIHOMO_CONF"
apply 'SS UDP disabled'
[[ $SS_UDP == false ]]
SS_PORT=18888
write_mihomo_config
grep -q 'preserve me' "$MIHOMO_CONF"
grep -q 'udp: false' "$MIHOMO_CONF"
grep -q 'aes-256-gcm' "$MIHOMO_CONF"
echo 'PASS SS management preserves cipher, UDP and comments'
/usr/bin/systemctl stop "$unit"
rm -f "$INFO_FILE" "$MIHOMO_CONF"
load_info
PROXY=vless
DOMAIN=example.invalid READER_PUBLIC_PORT=16666 READER_VERSION=latest
VLESS_PORT=$READER_PUBLIC_PORT
UUID=$(new_uuid)
generate_keys
write_mihomo_config
write_caddy_config
save_info
export XDG_DATA_HOME=$root XDG_CONFIG_HOME=$root
cd "$root"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -keyout key.pem -out cert.pem -days 1 -subj "/CN=$DOMAIN" -addext "subjectAltName=DNS:$DOMAIN,DNS:alt.example.invalid" 2>/dev/null
jq '.apps.tls = {"certificates":{"load_files":[{"certificate":"cert.pem","key":"key.pem"}]}} | .apps.http.servers.reader.automatic_https.disable_certificates=true' caddy.json >local.json
mv local.json caddy.json
systemctl start caddy
custom REJECT
start
# RFC 7748 Alice, independent expected public key.
expected=$(python3 - "$MIHOMO_CONF" <<'PY'
import base64, sys, pathlib, yaml
def encode(x):
    return base64.urlsafe_b64encode(bytes.fromhex(x)).decode().rstrip("=")
path = pathlib.Path(sys.argv[1])
doc = yaml.safe_load(path.read_bytes())
doc["listeners"][0]["reality-config"]["private-key"] = encode("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a")
path.write_text(yaml.safe_dump(doc))
print(encode("8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a"))
PY
)
cp "$INFO_FILE" before
touch suppress
sync_connection >output
grep -q 同步失败 output
cmp -s "$INFO_FILE" before
rm suppress
(
  export scenario=live-retry
  rm -f injected
  python3() { command python3 -IB "$repo/tests/connection-fixture.py" "${@:3}"; }
  connection_menu <<<$'1\n0' >view
  [[ -e injected && $(<view) == *"$PUBLIC_KEY"* && $(<view) != *"$PRIVATE_KEY"* ]]
  grep -q 上次保存 view
  grep -q 同步失败 view
  cmp -s "$INFO_FILE" before
)
apply 'VLESS RFC 7748 key only after dropped reload, MATCH,REJECT'
[[ $PUBLIC_KEY == "$expected" ]]
load_info
[[ $PUBLIC_KEY == "$expected" ]]
connection_menu <<<0 >view
[[ $(<view) == *"$expected"* && $(<view) != *"$PRIVATE_KEY"* ]]
cp "$INFO_FILE" vector
cp "$MIHOMO_CONF" valid
sed -i 's/private-key:.*/private-key: invalid/' "$MIHOMO_CONF"
connection_menu <<<$'1\n0' >view
grep -q 同步失败 view
grep -q 上次保存 view
[[ $(<view) == *"$expected"* && $(<view) != *"$PRIVATE_KEY"* ]]
cmp -s "$INFO_FILE" vector
cp valid "$MIHOMO_CONF"
echo "PASS RFC 7748 exact public key, failed save, retry, reopen and invalid key, no private key displayed"
python3 - "$MIHOMO_CONF" <<'PY'
import pathlib, sys, uuid, yaml
p = pathlib.Path(sys.argv[1])
d = yaml.safe_load(p.read_bytes())
d["listeners"][0]["users"][0]["uuid"] = str(uuid.uuid4())
p.write_text(yaml.safe_dump(d))
PY
apply 'VLESS same-port UUID'
old_public=$PUBLIC_KEY
python3 - "$MIHOMO_CONF" <<'PY'
import base64, os, pathlib, sys, yaml
p = pathlib.Path(sys.argv[1])
d = yaml.safe_load(p.read_bytes())
r = d["listeners"][0]["reality-config"]
r["private-key"] = base64.urlsafe_b64encode(os.urandom(32)).decode().rstrip("=")
r["short-id"] = ["0abc1234"]
r["server-names"] = ["alt.example.invalid"]
p.write_text(yaml.safe_dump(d))
PY
apply 'VLESS key pair, short ID and SNI'
[[ $PUBLIC_KEY != "$old_public" && $DOMAIN == example.invalid && $VLESS_SNI == alt.example.invalid ]]
sed -i 's/flow: xtls-rprx-vision/flow: ""/' "$MIHOMO_CONF"
apply 'VLESS empty flow'
sed -i 's/port: 16666/port: 17777/' "$MIHOMO_CONF"
cp "$INFO_FILE" old
: >trace
sync_connection >output 2>&1
grep -q '同步失败' output
cmp old "$INFO_FILE"
[[ ! -s trace ]]
echo 'PASS VLESS incompatible redirect refused before reload'
# Simulate an operator who has already aligned the redirect.
sed -i 's/:16666{/:17777{/' "$CADDY_CONF"
cp "$CADDY_CONF" redirect
retry_port vless
load_info
cmp redirect "$CADDY_CONF"
[[ $VLESS_PORT == 17777 && $READER_PUBLIC_PORT == 17777 && $DOMAIN == example.invalid ]]
UUID=$(new_uuid)
write_mihomo_config
save_info
connection_data compare
systemctl is-active --quiet caddy
echo 'PASS VLESS management preserves synced fields, Caddy unchanged'

[[ -e watching && ! -e leak ]]
kill -0 "$watcher"
echo 'PASS loopback only, no TCP or UDP at the configured proxy, SS UDP owner + isolated payload'

# Optional local release cache for an actual in-place systemd repair.
if [[ -n ${RELEASE_CACHE:-} ]]; then
  wget() {
    local url=${!#}
    while [[ $1 != -O ]]; do shift; done
    cp "$RELEASE_CACHE/${url##*/}" "$2"
  }
  # A pending edit may load on restart, but must not update the record.
  sed -i "s/uuid: .*/uuid: $(new_uuid)/" "$MIHOMO_CONF"
  if connection_data compare 2>/dev/null; then exit 1; fi
  sha256sum "$MIHOMO_CONF" "$CADDY_CONF" "$INFO_FILE" key.pem cert.pem >protected
  for component in mihomo caddy; do
    before=$(systemctl show -p MainPID --value "$component")
    version=$("${component}_current_version")
    [[ -n $version ]]
    "update_$component" <<<"$version"
    after=$(systemctl show -p MainPID --value "$component")
    [[ $before != "$after" && $after -gt 1 ]]
    sha256sum -c --status protected
    if connection_data compare 2>/dev/null; then exit 1; fi
    echo "PASS real $component $version same-version repair PID $before -> $after, unchanged config, cert and pending record"
  done
fi
