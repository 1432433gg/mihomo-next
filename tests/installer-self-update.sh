#!/usr/bin/env bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
baseline_112=af4c03c4f0ae5393a3b3eb2aac56d5a9733e5b44
baseline_113=0e247e6277a6f76dc6798b2a59a7a5ec71dc28ef
target_version=1.1.4
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
export SELF_UPDATE_INSTALLER="$scratch/install.sh"
export SELF_UPDATE_DOWNLOAD="$repo/install.sh"
export SELF_UPDATE_TRACE="$scratch/trace"
export SELF_UPDATE_URL="https://raw.githubusercontent.com/1432433gg/mihomo-next/main/install.sh"

cat >"$scratch/host-fixture.sh" <<'FIXTURE'
if [[ $0 == "$SELF_UPDATE_INSTALLER" ]]; then
  # Substitute host checks once the standalone script has defined them.
  # This also runs on the real self-update exec of the replacement file.
  configure_fixture_host() {
    [[ $1 == 'menu "$@"' ]] || return 0
    trap - DEBUG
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
    cat "$output" >&2
    return 1
  fi
}

grep -Fx "SCRIPT_VERSION=\"${target_version}\"" "$SELF_UPDATE_DOWNLOAD"
[[ ! -e $scratch/.git ]]

check_upgrade() {
  local baseline=$1 from_version=$2 baseline_blob
  git -C "$repo" show "$baseline:install.sh" >"$SELF_UPDATE_INSTALLER"
  baseline_blob=$(git -C "$repo" rev-parse "$baseline:install.sh")
  [[ $(git -C "$repo" hash-object --no-filters "$SELF_UPDATE_INSTALLER") == "$baseline_blob" ]]
  printf 'Official baseline %s: %s (installer blob %s)\n' "$from_version" "$baseline" "$baseline_blob"
  grep -Fx "SCRIPT_VERSION=\"${from_version}\"" "$SELF_UPDATE_INSTALLER"

  : >"$SELF_UPDATE_TRACE"
  run_upgrade $'3\n0' upgrade.log
  cmp "$SELF_UPDATE_INSTALLER" "$SELF_UPDATE_DOWNLOAD"
  grep -F "已从 $from_version 升级到 $target_version" upgrade.log
  grep -F "[$target_version]" upgrade.log
  printf 'launch %s\ndownload %s\nreplace %s\nlaunch %s\n' \
    "$from_version" "$SELF_UPDATE_URL" "$SELF_UPDATE_INSTALLER" "$target_version" >expected
  diff -u expected "$SELF_UPDATE_TRACE"
  printf 'Upgrade-menu trace:\n'
  cat "$SELF_UPDATE_TRACE"

  : >"$SELF_UPDATE_TRACE"
  run_upgrade 3 current.log
  cmp "$SELF_UPDATE_INSTALLER" "$SELF_UPDATE_DOWNLOAD"
  grep -F "[$target_version]" current.log
  grep -F "已是最新版本 $target_version" current.log
  printf 'launch %s\ndownload %s\n' "$target_version" "$SELF_UPDATE_URL" >expected
  diff -u expected "$SELF_UPDATE_TRACE"
  printf 'Repeat-menu trace:\n'
  cat "$SELF_UPDATE_TRACE"
}

check_upgrade "$baseline_112" 1.1.2
check_upgrade "$baseline_113" 1.1.3
printf 'Requested URL: %s\n' "$SELF_UPDATE_URL"
sha256sum "$SELF_UPDATE_INSTALLER" "$SELF_UPDATE_DOWNLOAD"
printf 'PASS standalone upgrades, exact replacement bytes, relaunch, and same-version no replacement\n'
