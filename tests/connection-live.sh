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
source "$repo/tests/reader-state.sh"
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
set -E
trap 'echo "FAIL live line $LINENO" >&2' ERR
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
exec /usr/bin/systemctl "${@:1:$#-1}" "$unit"
EOF
chmod +x "$root/systemctl"
export PATH=$root:$PATH
/usr/bin/systemctl daemon-reload
get_public_ip() { echo 192.0.2.10; }
# Audit socket operations and child processes, even with a DIRECT final rule.
python3() {
  if [[ ${1:-} == -IB && ${3:-} == sync ]]; then
    scenario=live command python3 -IB "$repo/tests/connection-fixture.py" "${@:3}"
  else
    command python3 "$@"
  fi
}
assert_passive() {
  if [[ $(<"$root/calls") != validate || -e $root/leak ]]; then
    echo "FAIL unexpected sync activity $(sort "$root/calls" | uniq -c | xargs)"
    exit 1
  fi
  kill -0 "$watcher"
}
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
  : >"$root/calls"
  sync_connection >"$root/output" 2>"$root/errors"
  [[ ! -s $root/errors ]]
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
  [[ $(outbound_hash) == "$outbound" ]]
  assert_passive
  echo "PASS $label, one reload, same PID, no client or socket, YAML unchanged, saved 0600"
}
# Run 6 -> 1 -> 1 against systemd. Inject only the first record replacement
# failure. The retry uses the unmodified helper and the same running process.
retry_port() (
  local kind=$1 from=$2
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
  echo "PASS R1 live $kind $from -> 17777, first write failed, two reloads, same PID, verified retry, clean reopen"
)
# Watch the synthetic outbound for either TCP or UDP traffic throughout the run.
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
for i in {1..50}; do [[ ! -e $root/watching ]] || break; sleep .1; done
[[ -e $root/watching ]]
# Mihomo checks CN when opening the local GeoSiteList. Use inert domains throughout.
python3 - "$MIHOMO_CONF_DIR/GeoSite.dat" <<'PY'
import pathlib, sys
def field(n, data):
    return bytes([n * 8 + 2, len(data)]) + data
def category(name):
    domain = b"\x08\x02" + field(2, name + b".invalid")
    return field(1, field(1, name.upper()) + field(2, domain))
pathlib.Path(sys.argv[1]).write_bytes(b"".join(map(category, [b"cn", b"disney", b"twitch", b"netflix"])))
PY
outbound_hash() {
  python3 - "$MIHOMO_CONF" <<'PY'
import hashlib, json, pathlib, sys, yaml
nodes = yaml.safe_load(pathlib.Path(sys.argv[1]).read_bytes())["proxies"]
print(hashlib.sha256(json.dumps(nodes, sort_keys=True).encode()).hexdigest())
PY
}
custom() {
  sed -i '/^rules:/,$d' "$MIHOMO_CONF"
  cat >>"$MIHOMO_CONF" <<YAML
geo-auto-update: true
geo-update-interval: 168
sniffer:
  enable: true
  override-destination: true
  sniff:
    HTTP: {ports: [80]}
    TLS: {ports: [443]}
    QUIC: {ports: [443]}
proxies:
  - name: streamingMedia
    type: ss
    server: 127.0.0.1
    port: 19876
    cipher: 2022-blake3-aes-128-gcm
    password: "$(new_ss_password)"
    udp: true
rules:
  - GEOSITE,disney,streamingMedia
  - GEOSITE,twitch,streamingMedia
  - GEOSITE,netflix,streamingMedia
  - DOMAIN-SUFFIX,18comic.ink,streamingMedia
  - DOMAIN-SUFFIX,hanime1.me,streamingMedia
  - MATCH,DIRECT
YAML
  outbound=$(outbound_hash)
  echo "Validating $PROXY with offline geodata"
  "$MIHOMO_BIN" -t -d "$MIHOMO_CONF_DIR"
  start
}
paired() {
  local policy
  for policy in DIRECT streamingMedia; do
    if [[ $policy == streamingMedia ]]; then
      sed -i 's/MATCH,DIRECT/MATCH,streamingMedia/' "$MIHOMO_CONF"
    fi
    sha256sum "$INFO_FILE" "$MIHOMO_CONF" >"$root/hashes"
    stat -c '%i %y' "$INFO_FILE" "$MIHOMO_CONF" >"$root/metadata"
    : >"$root/trace"
    menu <<<$'6\n0\n0' >"$root/view" 2>"$root/errors"
    [[ ! -s $root/errors && ! -s $root/trace ]]
    if grep -q 配置已变更 "$root/view"; then exit 1; fi
    sha256sum -c --status "$root/hashes"
    stat -c '%i %y' "$INFO_FILE" "$MIHOMO_CONF" | cmp -s - "$root/metadata"
    if [[ $policy == DIRECT ]]; then cp "$root/view" "$root/original"; fi
    cmp -s "$root/view" "$root/original"
    echo "PASS $PROXY MATCH,$policy view identical, no warning, no writes or service calls"
    cat "$root/hashes"
    : >"$root/calls"
    menu <<<$'6\n1\n0\n0' >"$root/view" 2>"$root/errors"
    [[ ! -s $root/errors && $(grep -cx 'reload mihomo' "$root/trace") == 1 ]]
    if grep -Eq '^(start|stop|restart|enable|daemon-reload)' "$root/trace"; then exit 1; fi
    [[ $(systemctl show -p MainPID --value mihomo) == "$pid" ]]
    grep -Fxq "$(printf '%b同步成功%b' "$Green" "$Font")" "$root/view"
    [[ $(grep -cx 正在同步最新信息…… "$root/view") == 1 ]]
    if grep -q 配置已变更 "$root/view"; then exit 1; fi
    sed -n '/查看 Connection —/,$p' "$root/original" >"$root/expected"
    sed '1,/同步成功/d' "$root/view" | cmp -s - "$root/expected"
    sha256sum -c --status "$root/hashes"
    [[ $(stat -c %a "$INFO_FILE") == 600 && ! -e $root/leak ]]
    sed -n '/^正在同步最新信息……/,/返回主菜单/p' "$root/view" |
      sed -E 's/^(密码|UUID|公钥|Short ID)：.*/\1：[redacted]/'
    assert_passive
    echo "PASS $PROXY MATCH,$policy no client or socket, PID $pid, 0600, unchanged hashes, $(paste -sd ',' "$root/trace")"
  done
  sed -i 's/MATCH,streamingMedia/MATCH,DIRECT/' "$MIHOMO_CONF"
  sync_connection >"$root/output"
  grep -q 同步成功 "$root/output"
  sleep 1
}
load_info
PROXY=ss
SS_PORT=16666
SS_PASSWORD=$(new_ss_password)
write_mihomo_config
save_info
custom
paired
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
# Change a second credential and the final rule before the same menu action.
combined() {
  local old new
  grep -q 'MATCH,DIRECT$' "$MIHOMO_CONF"
  if [[ $PROXY == ss ]]; then
    old=$SS_PASSWORD
    rotate password
  else
    old=$UUID
    sed -i "s/uuid: .*/uuid: $(new_uuid)/" "$MIHOMO_CONF"
  fi
  sed -i 's/MATCH,DIRECT/MATCH,streamingMedia/' "$MIHOMO_CONF"
  grep -q 'MATCH,streamingMedia$' "$MIHOMO_CONF"
  cp "$MIHOMO_CONF" "$root/edited"
  : >"$root/calls"
  : >"$root/trace"
  menu <<<$'6\n1\n0\n0' >"$root/view" 2>"$root/errors"
  [[ ! -s $root/errors && $(grep -cx 'reload mihomo' "$root/trace") == 1 ]]
  [[ $(systemctl show -p MainPID --value mihomo) == "$pid" ]]
  [[ $(grep -c 配置已变更 "$root/view") == 1 ]]
  grep -Fxq "$(printf '%b同步成功%b' "$Green" "$Font")" "$root/view"
  load_info
  if [[ $PROXY == ss ]]; then
    new=$SS_PASSWORD
    [[ $SS_PORT == 16666 ]]
  else
    new=$UUID
    [[ $VLESS_PORT == 443 && $(<"$root/view") != *"$PRIVATE_KEY"* ]]
  fi
  [[ $new != "$old" && $(stat -c %a "$INFO_FILE") == 600 ]]
  sed '1,/同步成功/d' "$root/view" >"$root/refreshed"
  [[ $(<"$root/refreshed") == *"$new"* && $(<"$root/refreshed") != *"$old"* ]]
  connection_data compare
  cmp -s "$MIHOMO_CONF" "$root/edited"
  [[ $(outbound_hash) == "$outbound" ]]
  assert_passive
  echo "PASS $PROXY same-port rotation + MATCH,streamingMedia, refreshed 0600, YAML and outbound intact"
  echo "PID $pid, one reload, one validation, zero sockets or clients, TCP/UDP watcher idle"
  sha256sum "$MIHOMO_CONF" "$INFO_FILE"
}
rotate password
apply 'SS same-port password TCP and UDP'
combined
DOMAIN=example.invalid READER_PUBLIC_PORT=443 READER_VERSION=latest
fixture_reader_state
save_info
write_caddy_config
cp "$MIHOMO_CONF" "$root/valid"
cp "$INFO_FILE" "$root/before"
for edit in '0,/password:/s/password:.*/password: invalid/' 's/port: 16666/port: 443/'; do
  sed "$edit" "$root/valid" >"$MIHOMO_CONF"
  cp "$MIHOMO_CONF" "$root/edited"
  : >"$root/trace"
  if sync_connection >"$root/output"; then exit 1; fi
  grep -q 同步失败 "$root/output"
  [[ ! -s $root/trace ]]
  cmp -s "$INFO_FILE" "$root/before"
  cmp -s "$MIHOMO_CONF" "$root/edited"
done
echo 'PASS malformed SS key and Reader port conflict rejected before reload'
cp "$root/valid" "$MIHOMO_CONF"
sed -i 's/port: 16666/port: 17777/' "$MIHOMO_CONF"
retry_port ss 16666
load_info
rotate cipher
apply 'SS with Reader cipher and password TCP and UDP'
[[ $READER_PUBLIC_PORT == 443 && $SS_PORT == 17777 ]]
sed -i '0,/udp: true/s//udp: false/' "$MIHOMO_CONF"
apply 'SS UDP disabled'
[[ $SS_UDP == false ]]
SS_PORT=18888
write_mihomo_config
grep -q 'preserve me' "$MIHOMO_CONF"
grep -q 'udp: false' "$MIHOMO_CONF"
grep -q 'aes-256-gcm' "$MIHOMO_CONF"
[[ $(outbound_hash) == "$outbound" ]]
echo 'PASS SS management preserves cipher, UDP and comments'
/usr/bin/systemctl stop "$unit"
rm -f "$INFO_FILE" "$MIHOMO_CONF"
load_info
PROXY=vless
DOMAIN=example.invalid READER_PUBLIC_PORT=443 READER_VERSION=latest
VLESS_SNI=$DOMAIN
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
custom
paired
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
apply 'VLESS RFC 7748 key only after failed save'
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
echo "PASS RFC 7748 exact public key $expected, failed save, retry, reopen and invalid key, no private key displayed"
python3 - "$MIHOMO_CONF" <<'PY'
import pathlib, sys, uuid, yaml
p = pathlib.Path(sys.argv[1])
d = yaml.safe_load(p.read_bytes())
d["listeners"][0]["users"][0]["uuid"] = str(uuid.uuid4())
p.write_text(yaml.safe_dump(d))
PY
apply 'VLESS same-port UUID'
combined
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
sed -i 's/port: 443$/port: 17777/' "$MIHOMO_CONF"
cp "$INFO_FILE" old
: >trace
if sync_connection >output 2>&1; then exit 1; fi
grep -q '同步失败' output
cmp old "$INFO_FILE"
[[ ! -s trace ]]
echo 'PASS VLESS incompatible redirect refused before reload'
# Simulate an operator who has already aligned the redirect.
sed -i 's/host}{/host}:17777{/' "$CADDY_CONF"
cp "$CADDY_CONF" redirect
retry_port vless 443
load_info
cmp redirect "$CADDY_CONF"
[[ $VLESS_PORT == 17777 && $READER_PUBLIC_PORT == 17777 && $DOMAIN == example.invalid ]]
UUID=$(new_uuid)
write_mihomo_config
save_info
connection_data compare
systemctl is-active --quiet caddy
[[ $(outbound_hash) == "$outbound" ]]
echo 'PASS VLESS management preserves synced fields, Caddy unchanged'

[[ -e watching && ! -e leak ]]
kill -0 "$watcher"
echo 'PASS outbound watcher idle for TCP and UDP throughout both deployments'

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
