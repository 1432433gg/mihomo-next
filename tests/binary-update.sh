#!/usr/bin/env bash
# Temporary release archives and service manager, no host installations.
set -Eeuo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
source "$repo/install.sh"
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
trap 'echo "FAIL binary fixture line $LINENO" >&2; if [[ -f trace ]]; then tail -6 trace; fi' ERR
cd "$root"
export root
STATE_DIR=$root/state
state_paths
MIHOMO_CONF_DIR=$root/server
MIHOMO_CONF=$MIHOMO_CONF_DIR/config.yaml
MIHOMO_BIN=$root/mihomo
CADDY_CONF=$root/caddy.json
CADDY_BIN=$root/caddy
export CADDY_XDG=$root/certificates
mkdir -p "$STATE_DIR" "$MIHOMO_CONF_DIR" "$CADDY_XDG"
detect_system
binary_arch /bin/bash
if binary_arch "$repo/install.sh"; then exit 1; fi
echo "PASS $ARCH ELF architecture check"
load_info
PROXY=vless READER_PUBLIC_PORT=443 VLESS_PORT=443 DOMAIN=example.invalid READER_VERSION=latest
UUID=$(new_uuid)
PRIVATE_KEY=fixture PUBLIC_KEY=fixture
write_mihomo_config
write_caddy_config
save_info
sed -i 's/MATCH,DIRECT/MATCH,REJECT/' "$MIHOMO_CONF"
sed -i 's/"persist": false/"persist": false, "custom": true/' "$CADDY_CONF"
echo unchanged >"$CADDY_XDG/marker"
sha256sum "$INFO_FILE" "$CADDY_XDG/marker" >protected
if connection_data compare 2>/dev/null; then exit 1; fi
if sync_connection >view; then exit 1; fi
grep -q 同步失败 view
echo 'PASS pending unsupported connection cannot sync'

make_binary() {
  printf '#!/bin/bash\nversion=%s\n' "$2" >"$1"
  cat >>"$1" <<'EOF'
case "$1" in
  -v|version) echo "$version" ;;
  -t) [[ $2 == -d && $3 == "$root/server" ]] || exit 1 ;;
  validate) [[ $2 == --config && $3 == "$root/caddy.json" &&
              $XDG_DATA_HOME == "$CADDY_XDG" && $XDG_CONFIG_HOME == "$CADDY_XDG" ]] || exit 1 ;;
  *) exit 1 ;;
esac
if [[ $1 == -t || $1 == validate ]]; then
  echo "validate $0 $version $*" >>"$root/trace"
  [[ $0 == "$root"/.install.*/* && $fault != invalid ]] || exit 1
  if [[ $fault == race ]]; then echo '# concurrent' >>"$config"; fi
fi
EOF
  chmod +x "$1"
}
binary_arch() { [[ $fault != arch ]]; }
github_latest_tag() { echo latest >>trace; echo "$latest"; }
wget() {
  local file url=${!#} selected
  while [[ $1 != -O ]]; do shift; done
  file=$2
  selected=${url%/*}
  selected=${selected##*/}
  echo "fetch ${url##*/}" >>trace
  [[ $selected != v9.9.9 && $fault != download ]] || return 1
  if [[ $fault == mismatch ]]; then selected=v7.7.7; fi
  if [[ $url == *checksums.txt ]]; then
    sha512sum archive | sed "s/  archive$/  caddy_${selected#v}_linux_${ARCH}.tar.gz/" >"$file"
    if [[ $fault == checksum ]]; then echo bad >"$file"; fi
  elif [[ $url == *.tar.gz ]]; then
    make_binary release/caddy "$selected"
    tar -C release -czf archive caddy && cp archive "$file"
  else
    make_binary release/mihomo "$selected"
    gzip -c release/mihomo >"$file"
  fi
}
systemctl() {
  [[ ${!#} == "$component" ]] || return 1
  if [[ $1 == is-active ]]; then [[ -e active ]]; return; fi
  echo "$1 $component $(binary_version "$component" "$dest")" >>trace
  case $1 in
    restart)
      rm -f active
      if [[ $fault == broken || ( $fault == once && ! -e failed ) ]]; then touch failed; return 1; fi
      touch active ;;
    stop) rm -f active ;;
    *) return 1 ;;
  esac
}
service_binary_matches() { [[ -f active && $2 == "$dest" ]]; }
sleep() { :; }
mkdir release
touch active
export fault="" config
attempt() {
  local requested=$1 result=$2 before count
  : >trace
  cp "$config" original
  before=$(binary_version "$component" "$dest")
  if "update_$component" <<<"$requested" >output 2>&1; then
    [[ $result == ok ]]
  else
    [[ $result == fail ]]
  fi
  sha256sum -c --status protected
  if [[ $fault == race ]]; then echo '# concurrent' >>original; fi
  cmp -s original "$config"
  count=$(grep -c '^restart' trace || :)
  echo "$component request=${requested:-Enter} latest=$latest fault=${fault:-none} $before -> $(binary_version "$component" "$dest") result=$result config=$(sha256sum "$config" | cut -c1-12) restart=$count"
  cat trace
  if [[ $result == ok && ( -n $requested || $before != "$latest" ) ]]; then
    [[ $count == 1 && $(grep -c '^validate ' trace) == 1 ]]
    [[ $(tail -1 trace) == "restart $component "* ]]
    [[ $(binary_version "$component" "$dest") == "$expected" ]]
  else
    [[ $(binary_version "$component" "$dest") == "$before" ]]
    if [[ $fault != once && $fault != broken ]]; then [[ $count == 0 ]]; fi
  fi
}
for component in mihomo caddy; do
  dest=$root/$component
  config=$MIHOMO_CONF
  if [[ $component == caddy ]]; then config=$CADDY_CONF; fi
  make_binary "$dest" v1.0.0
  latest=v1.0.0 fault=""
  attempt "" ok
  [[ $(<trace) == latest ]]
  expected=v1.0.0
  attempt 1.0.0 ok
  latest=v1.1.0 expected=v1.1.0
  attempt "" ok
  expected=v1.2.0
  attempt v1.2.0 ok
  expected=v1.0.0
  attempt 1.0.0 ok
  attempt v9.9.9 fail
  attempt ../bad fail
  [[ ! -s trace ]]
  if [[ $component == caddy ]]; then
    PROXY=""
    expected=v1.0.0
    attempt v1.0.0 ok
    fault=checksum
    attempt 2.0.0 fail
  fi
  for fault in download invalid arch mismatch race; do attempt 2.0.0 fail; done
  sed -i '$d' "$config"
  mv "$config" absent
  if "update_$component" <<<2.0.0 >/dev/null 2>&1; then exit 1; fi
  mv absent "$config"
  fault=once
  rm -f failed
  attempt 2.0.0 fail
  [[ -e active ]]
  grep -q 已恢复 output
  rm -f active failed
  attempt 2.0.0 fail
  [[ ! -e active ]]
  touch active
  fault=broken
  attempt 2.0.0 fail
  grep -q 自动恢复失败 output
  touch active
  echo "PASS $component preflight and active/inactive/incomplete recovery"
done
