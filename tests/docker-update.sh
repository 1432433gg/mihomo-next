#!/usr/bin/env bash
# Package revision, compatibility and daemon-restart fixture.
set -Eeuo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
source "$repo/install.sh"
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
trap 'echo "FAIL Docker fixture line $LINENO" >&2' ERR
cd "$root"
STATE_DIR=$root
state_paths
OS_ID=debian
sleep() { :; }
apt_update() { echo refresh >>trace; }
systemctl() { echo "$*" >>trace; [[ $1 == is-active ]]; }
docker_current_version() { cat "$engine"; }
dpkg-query() {
  [[ -f $3 ]] || return 1
  if [[ $2 == *Status* ]]; then echo installed; else cat "$3"; fi
}
apt-cache() {
  if [[ $1 == policy ]]; then echo "Candidate: $candidate"; return; fi
  if [[ $2 == docker-ce-cli && $fault == cli ]]; then return 1; fi
  for v in 1 2 3; do echo "$2 | 5:$v.0.0-1 | existing"; done
}
apt-get() {
  echo "apt $*" >>trace
  [[ $* == *--only-upgrade*--no-remove* && $* == *--force-confold* ]] || return 1
  if [[ $1 == -s ]]; then [[ $fault != incompatible ]]; return; fi
  local arg
  for arg in "$@"; do
    if [[ $arg == docker*=* ]]; then
      echo "${arg#*=}" >"${arg%%=*}"
      if [[ $fault == partial ]]; then break; fi
    fi
  done
  # Simulate a daemon restart, including an always-restart container.
  echo false >read-id
  echo true >web-id
  echo false >other-id
  [[ $fault != partial ]]
}
docker() {
  case $1 in
    info) [[ $fault != offline || ! -e updated ]] ;;
    ps) printf '%s\n' read-id web-id other-id stopped-id ;;
    inspect) cat "$4" ;;
    start|stop)
      echo "docker $*" >>trace
      if [[ $fault == recovery && $2 == read-id ]]; then return 1; fi
      if [[ $1 == start ]]; then echo true; else echo false; fi >"$2" ;;
    *) return 1 ;;
  esac
}
echo data >volume
echo 'read-id unless-stopped web-id always other-id always stopped-id no' >policies
sha256sum volume policies >fixed
exercise() {
  local input=$1 result=$2 before
  : >trace
  before=$(cat "$engine")
  echo true >read-id
  echo false >web-id
  echo true >other-id
  echo false >stopped-id
  if update_docker <<<"$input" >output 2>&1; then [[ $result == ok ]]; else [[ $result == fail ]]; fi
  sha256sum -c --status fixed
  echo "$engine request=${input:-Enter} fault=${fault:-none} result=$result $before -> $(cat "$engine")"
  cat trace
  if grep -Eq 'purge|prune|compose up|enable|restart|^apt .* remove ' trace; then exit 1; fi
  if [[ $fault == recovery ]]; then
    grep -q 'read-id 未恢复' output
  else
    [[ $(<read-id) == true ]]
  fi
  [[ $(<web-id) == false && $(<other-id) == true && $(<stopped-id) == false ]]
  echo "read-id $(<read-id) web-id $(<web-id) other-id $(<other-id) stopped-id $(<stopped-id) data/policies identical"
  if [[ $result == ok ]]; then
    if [[ $engine == docker-ce ]]; then cmp docker-ce docker-ce-cli; fi
  elif [[ $fault == partial || $fault == recovery ]]; then
    grep -q '容器状态保存在' output
    grep -q '^web-id false' .docker-previous.*
  else
    if grep -q '^apt -o' trace; then exit 1; fi
  fi
}
for engine in docker.io docker-ce; do
  rm -f docker.io docker-ce docker-ce-cli
  echo 5:1.0.0-1 >"$engine"
  if [[ $engine == docker-ce ]]; then cp docker-ce docker-ce-cli; fi
  fault="" candidate=5:1.0.0-1
  exercise "" ok
  [[ $(<trace) == refresh ]]
  candidate=5:2.0.0-1
  exercise "" ok
  [[ $(<"$engine") == "$candidate" ]]
  exercise v2.0.0 ok
  grep -q -- '--reinstall' trace
  exercise 1.0.0 ok
  grep -q -- '--allow-downgrades' trace
  exercise 5:3.0.0-1 ok
  [[ $(<"$engine") == 5:3.0.0-1 ]]
  exercise 9.9.9 fail
  exercise invalid fail
  if [[ $engine == docker-ce ]]; then fault=cli; exercise 1.0.0 fail; fi
  fault=incompatible; exercise 1.0.0 fail
  fault=recovery; exercise 1.0.0 fail
  fault=partial; exercise 2.0.0 fail
  echo "PASS $engine current/upgrade/reinstall/downgrade, deliberate stops, unrelated workloads and incomplete recovery"
done
