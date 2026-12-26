#!/usr/bin/env bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
baseline=8318bcc90e07ba72e7299e01d6a740377563dc6f
export scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
export SELF_UPDATE_INSTALLER="$scratch/install.sh"
export SELF_UPDATE_DOWNLOAD="$repo/install.sh"
export SELF_UPDATE_TRACE="$scratch/trace"
export SELF_UPDATE_URL="https://raw.githubusercontent.com/1432433gg/mihomo-next/main/install.sh"

git -C "$repo" show "$baseline:install.sh" >"$SELF_UPDATE_INSTALLER"
grep -Fx 'SCRIPT_VERSION="1.1.2"' "$SELF_UPDATE_INSTALLER"
grep -Fx 'SCRIPT_VERSION="1.3.0"' "$SELF_UPDATE_DOWNLOAD"
[[ ! -e $scratch/.git ]]

cat >"$scratch/host-fixture.sh" <<'FIXTURE'
if [[ $0 == "$SELF_UPDATE_INSTALLER" ]]; then
  # Substitute host checks once the standalone script has defined them.
  # This also runs on the real self-update exec of the replacement file.
  configure_fixture_host() {
    [[ $1 == 'menu "$@"' ]] || return 0
    trap - DEBUG
    STATE_DIR=$scratch/state
    if declare -F state_paths >/dev/null; then state_paths; fi
    flock() { :; }
    is_root() { :; }
    detect_system() { OS_ID=debian; }
    printf 'launch %s\n' "$SCRIPT_VERSION" >>"$SELF_UPDATE_TRACE"
  }
  trap 'configure_fixture_host "$BASH_COMMAND"' DEBUG

  wget() {
    [[ $# == 6 && $4 == -O && $6 == "$SELF_UPDATE_URL" ]] || return 1
    printf 'download %s\n' "$6" >>"$SELF_UPDATE_TRACE"
    command cp -- "$SELF_UPDATE_DOWNLOAD" "$5"
  }

  mv() {
    [[ $# == 3 && $1 == -f && $3 == "$SELF_UPDATE_INSTALLER" ]] || return 1
    printf 'replace %s\n' "$3" >>"$SELF_UPDATE_TRACE"
    command mv "$@"
  }
fi
FIXTURE

cd "$scratch"

run_upgrade() {
  local input=$1 output=$2
  if ! BASH_ENV="$scratch/host-fixture.sh" bash "$SELF_UPDATE_INSTALLER" <<<"$input" >"$output" 2>&1; then
    echo "Upgrade fixture failed" >&2
    return 1
  fi
}

mkdir state
printf 'PROXY=\nDOMAIN=example.invalid\nREADER_PUBLIC_PORT=443\nREADER_VERSION=latest\n' >state/deployment.conf
cp state/deployment.conf saved
for old in 1.1.2 1.2.0 1.2.1 1.2.3; do
  input=3
  if [[ $old == 1.2.0 ]]; then
    git -C "$repo" show 21eb278833060d29d422315c983fbc1b642f0694:install.sh >"$SELF_UPDATE_INSTALLER"
    input=0
  elif [[ $old == 1.2.3 ]]; then
    git -C "$repo" show 57aae599aff49467ef9c3bc33f64cecd61dd06b5:install.sh >"$SELF_UPDATE_INSTALLER"
    input=9
  elif [[ $old == 1.2.1 ]]; then
    git -C "$repo" show 7a8af7c5398e711ca4c05f4dc51fc7e1a53a30dd:install.sh >"$SELF_UPDATE_INSTALLER"
    input=9
  fi
  : >"$SELF_UPDATE_TRACE"
  run_upgrade "$input" upgrade.log
  cmp "$SELF_UPDATE_INSTALLER" "$SELF_UPDATE_DOWNLOAD"
  grep -F "已从 $old 升级到 1.3.0" upgrade.log
  printf 'launch %s\ndownload %s\nreplace %s\nlaunch 1.3.0\n' \
    "$old" "$SELF_UPDATE_URL" "$SELF_UPDATE_INSTALLER" >expected
  diff -u expected "$SELF_UPDATE_TRACE"
  grep -Fq "请先备份" upgrade.log
  cmp state/deployment.conf saved
  echo "PASS $old item $input replacement and single relaunch"
done

: >"$SELF_UPDATE_TRACE"
run_upgrade 9 current.log
cmp "$SELF_UPDATE_INSTALLER" "$SELF_UPDATE_DOWNLOAD"
grep -F '已是最新版本 1.3.0' current.log
printf 'launch 1.3.0\ndownload %s\n' "$SELF_UPDATE_URL" >expected
diff -u expected "$SELF_UPDATE_TRACE"
: >"$SELF_UPDATE_TRACE"
run_upgrade 0 exit.log
printf 'launch 1.3.0\n' >expected
diff -u expected "$SELF_UPDATE_TRACE"
cmp state/deployment.conf saved
echo "Requested URL $SELF_UPDATE_URL"
sha256sum "$SELF_UPDATE_INSTALLER" "$SELF_UPDATE_DOWNLOAD"
echo 'PASS 9 no replacement, 0 no download, saved state unchanged'
