#!/usr/bin/env bash
#
# Mihomo Next 一键安装脚本
# https://github.com/1432433gg/mihomo-next
#
# 用法：
#   wget -N https://raw.githubusercontent.com/1432433gg/mihomo-next/main/install.sh && chmod +x install.sh && ./install.sh
#

SCRIPT_VERSION="1.2.2"

# ─── 路径 ───
STATE_DIR=/etc/mihomo-next
state_paths() {
  INFO_FILE=$STATE_DIR/deployment.conf
  COMPOSE_FILE=$STATE_DIR/reader/docker-compose.yaml
  READER_ENV=$STATE_DIR/reader/reader.env
  WEBVIEW_DIR=$STATE_DIR/webview
  TOKEN_FILE=$WEBVIEW_DIR/verification.env
  PROFILE_FILE=$WEBVIEW_DIR/webview-seccomp.json
  VERSION_FILE=$WEBVIEW_DIR/version
}
state_paths
COMPOSE_PROJECT=reader-next

MIHOMO_REPO=MetaCubeX/mihomo
MIHOMO_BIN_DIR=/usr/local/bin/mihomo
MIHOMO_BIN=$MIHOMO_BIN_DIR/mihomo
MIHOMO_CONF_DIR=/etc/mihomo
MIHOMO_CONF=$MIHOMO_CONF_DIR/config.yaml
MIHOMO_SERVICE=/etc/systemd/system/mihomo.service

CADDY_REPO=caddyserver/caddy
CADDY_BIN=/usr/bin/caddy
CADDY_CONF_DIR=/etc/caddy
CADDY_CONF=$CADDY_CONF_DIR/caddy.json
CADDY_SERVICE=/etc/systemd/system/caddy.service
# Caddy 的证书等数据放在 $XDG_DATA_HOME/caddy
CADDY_XDG=/var/lib
CADDY_DATA=$CADDY_XDG/caddy

READER_IMAGE=ghcr.io/1432433gg/reader-next
WEBVIEW_REPO=1432433gg/webview-next
WEBVIEW_IMAGE=ghcr.io/1432433gg/webview-next
BBR_SCRIPT_URL=https://raw.githubusercontent.com/ylx2016/Linux-NetSpeed/master/tcp.sh
# Docker 官方源（download.docker.com）
DOCKER_REPO=https://download.docker.com/linux
DOCKER_KEYRING=/usr/share/keyrings/docker-archive-keyring.gpg
DOCKER_APT_LIST=/etc/apt/sources.list.d/docker.list
# Docker 签名密钥的指纹（见 https://docs.docker.com/engine/install/debian/），下载的密钥必须是这个
DOCKER_KEY_FINGERPRINT=9DC858229FC7DD38854AE2D88D81803C0EBFCD88
# Docker 官方源已经不再给这些系统出新版本（Debian 10 停在 26.1.4，Ubuntu 20.04 停在 28.1.1）
DOCKER_FROZEN_CODENAMES="buster focal"
OS_RELEASE_FILE=/etc/os-release
APT_SOURCES_LIST=/etc/apt/sources.list
APT_SOURCES_DIR=/etc/apt/sources.list.d
APT_CONF_DIR=/etc/apt/apt.conf.d
# 已停止维护、软件源移到 archive.debian.org 的 Debian 版本
EOL_CODENAMES="buster bullseye"

# Fixed loopback ports for Reality fallback and Reader.
CADDY_TLS_PORT=8443
READER_PORT=8080
# Shadowsocks 2022 默认用这个范围里的随机端口：避开 10000 以下常见服务的端口，
# 也避开 Linux 出站连接用的临时端口（默认从 32768 开始），免得重启时端口被占
SS_PORT_MIN=10000
SS_PORT_MAX=32767
DEFAULT_SS_CIPHER=2022-blake3-aes-128-gcm
SS_CIPHER=$DEFAULT_SS_CIPHER

# 配置文件模板放在仓库的各个目录里；只下载了 install.sh 时，运行时从 GitHub 下载
REPO_RAW=https://raw.githubusercontent.com/1432433gg/mihomo-next/main
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)
TEMPLATE_DIR=""

# ─── 输出 ───
Green="\033[32m"
Red="\033[31m"
Yellow="\033[33m"
Blue="\033[36m"
Font="\033[0m"
OK="${Green}[OK]${Font}"
ERROR="${Red}[错误]${Font}"
WARN="${Yellow}[注意]${Font}"

print_ok() { echo -e "${OK} ${Blue}$1${Font}"; }
print_error() { echo -e "${ERROR} ${Red}$1${Font}"; }
print_warn() { echo -e "${WARN} ${Yellow}$1${Font}"; }
print_info() { echo -e "${Green}==>${Font} $1"; }

# 检查上一条命令的结果，失败就退出
judge() {
  if [[ $? -eq 0 ]]; then
    print_ok "$1 完成"
    sleep 1
  else
    print_error "$1 失败"
    exit 1
  fi
}

# ─── 配置模板 ───
# A single private cache is shared by the action and its subshells.
template_file() {
  local name=$1 dest=$TEMPLATE_DIR/$1
  if [[ -f $SCRIPT_DIR/$name ]]; then
    TEMPLATE_FILE=$SCRIPT_DIR/$name
    return 0
  fi
  [[ -n $TEMPLATE_DIR ]] || return 1
  if [[ ! -s $dest ]]; then
    mkdir -p "${dest%/*}" || return 1
    if ! wget -q --timeout=15 --tries=2 -O "$dest.part" "$REPO_RAW/$name" ||
       [[ ! -s $dest.part ]] || ! mv "$dest.part" "$dest"; then
      print_error "下载配置模板失败：$REPO_RAW/$name"
      return 1
    fi
  fi
  TEMPLATE_FILE=$dest
}

# 用模板生成文件，把 {{名字}} 换成对应的值
# 用法：render_template 模板 目标文件 名字=值 ...
render_template() {
  local name=$1 dest=$2 content pair key
  template_file "$name" || return 1
  content=$(<"$TEMPLATE_FILE") || return 1
  shift 2
  for pair in "$@"; do
    key="{{${pair%%=*}}}"
    content=${content//"$key"/"${pair#*=}"}
  done
  if [[ $content == *"{{"*"}}"* ]]; then
    print_error "模板 $name 里还有没填的内容"
    return 1
  fi
  mkdir -p "$(dirname "$dest")" || return 1
  printf '%s\n' "$content" >"$dest"
}

# ─── 系统检查 ───
is_root() {
  if [[ $EUID -ne 0 ]]; then
    print_error "请用 root 运行"
    exit 1
  fi
}

detect_system() {
  if [[ ! -f $OS_RELEASE_FILE ]]; then
    print_error "无法识别系统"
    exit 1
  fi
  # shellcheck disable=SC1090
  OS_ID=$(. "$OS_RELEASE_FILE" && echo "$ID")
  # shellcheck disable=SC1090
  OS_VERSION=$(. "$OS_RELEASE_FILE" && echo "${VERSION_ID:-0}")
  # shellcheck disable=SC1090
  OS_CODENAME=$(. "$OS_RELEASE_FILE" && echo "${VERSION_CODENAME:-}")
  case "$OS_ID" in
    debian)
      if [[ ${OS_VERSION%%.*} -lt 10 ]]; then
        print_error "仅支持 Debian 10 及以上"
        exit 1
      fi
      ;;
    ubuntu)
      if [[ ${OS_VERSION%%.*} -lt 20 ]]; then
        print_error "仅支持 Ubuntu 20.04 及以上"
        exit 1
      fi
      ;;
    *)
      print_error "仅支持 Debian / Ubuntu"
      exit 1
      ;;
  esac

  case "$(uname -m)" in
    x86_64 | amd64)
      ARCH=amd64
      MIHOMO_ARCH=amd64-compatible
      ;;
    aarch64 | arm64)
      ARCH=arm64
      MIHOMO_ARCH=arm64
      ;;
    *)
      print_error "不支持的架构：$(uname -m)"
      exit 1
      ;;
  esac
}

apt_install() {
  DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=300 -y -qq install "$@" >/dev/null
}

# 新开的机器上系统可能正在自动更新，占着 apt，等它结束
wait_for_apt() {
  local i
  for i in $(seq 1 60); do
    pgrep -x 'apt|apt-get|dpkg|unattended-upgr' >/dev/null 2>&1 || return 0
    [[ $i -eq 1 ]] && print_info "系统正在自动更新，等待完成（最多 5 分钟）"
    sleep 5
  done
  print_warn "等待超时，继续执行"
}

is_eol_debian() {
  [[ $OS_ID == debian && " $EOL_CODENAMES " == *" $OS_CODENAME "* ]]
}

# Debian 10 / 11 已停止维护，软件源已从 deb.debian.org 移到 archive.debian.org
use_archive_sources() {
  local security f
  is_eol_debian || return 0
  if grep -qs "archive.debian.org" "$APT_SOURCES_LIST"; then
    return 0
  fi
  if [[ $OS_CODENAME == buster ]]; then
    security="buster/updates"
  else
    security="${OS_CODENAME}-security"
  fi
  if [[ -f $APT_SOURCES_LIST && ! -f $APT_SOURCES_LIST.mihomo-next.bak ]]; then
    cp "$APT_SOURCES_LIST" "$APT_SOURCES_LIST.mihomo-next.bak"
  fi
  render_template system/apt-archive.list "$APT_SOURCES_LIST" CODENAME="$OS_CODENAME" SECURITY="$security" || return 1
  # 其他源文件里还指向旧地址的，先停用（改名加 .disabled）
  for f in "$APT_SOURCES_DIR"/*.list "$APT_SOURCES_DIR"/*.sources; do
    [[ -f $f ]] || continue
    if grep -qE "(deb|security|ftp)[.]debian[.]org" "$f"; then
      mv "$f" "$f.disabled"
    fi
  done
  # 归档源的签名有效期已过，不检查
  mkdir -p "$APT_CONF_DIR"
  echo 'Acquire::Check-Valid-Until "false";' >"$APT_CONF_DIR/99mihomo-next-archive"
  print_warn "Debian $OS_CODENAME 已停止维护，软件源已切换到 archive.debian.org"
}

apt_update() {
  wait_for_apt
  use_archive_sources || return 1
  if ! apt-get -qq update; then
    print_error "apt update 失败，请检查软件源"
    return 1
  fi
}

install_deps() {
  print_info "安装依赖"
  apt_update || exit 1
  apt_install wget curl lsof tar gzip ca-certificates openssl dnsutils chrony python3-yaml python3-cryptography iproute2
  judge "安装依赖"
}

disable_firewall() {
  local svc
  for svc in nftables ufw; do
    systemctl stop "$svc" >/dev/null 2>&1
    systemctl disable "$svc" >/dev/null 2>&1
  done
  print_ok "已关闭防火墙（nftables / ufw）"
}

# ─── 输入 ───
read_domain() {
  local input
  while true; do
    read -rp "请输入域名：" input || return 1
    input=$(echo "$input" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')
    if [[ -z $input ]]; then
      print_error "域名不能为空"
    elif [[ ! $input =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$ ]]; then
      print_error "域名格式不正确"
    else
      DOMAIN=$input
      return 0
    fi
  done
}

read_port() {
  local default=${1:-443} input
  while true; do
    read -rp "端口 [$default]：" input || return 1
    input=${input:-$default}
    if [[ ! $input =~ ^[0-9]{1,5}$ ]]; then
      print_error "请输入 1-65535 之间的数字"
      continue
    fi
    input=$((10#$input))
    if ((input < 1 || input > 65535)); then
      print_error "请输入 1-65535 之间的数字"
    elif ((input == 80 || input == CADDY_TLS_PORT || input == READER_PORT)); then
      print_error "端口 $input 已留给 Caddy / Reader 使用，请换一个"
    else
      PORT=$input
      return 0
    fi
  done
}

# ─── 域名解析检查 ───
get_public_ip() {
  local family=$1 url ip
  for url in https://api64.ipify.org https://ip.sb; do
    ip=$(curl -"$family" -fsS --max-time 8 "$url" 2>/dev/null | tr -d '[:space:]')
    if [[ -n $ip ]]; then
      echo "$ip"
      return 0
    fi
  done
  return 1
}

resolve_domain() {
  local type=$1 domain=$2
  if command -v dig >/dev/null 2>&1; then
    dig +short "$type" "$domain" 2>/dev/null | grep -E '^[0-9a-fA-F:.]+$'
  elif [[ $type == A ]]; then
    getent ahostsv4 "$domain" 2>/dev/null | awk '{print $1}' | sort -u
  else
    getent ahostsv6 "$domain" 2>/dev/null | awk '{print $1}' | sort -u
  fi
}

domain_check() {
  local ip4 ip6 a4 a6 yn
  print_info "检查域名解析"
  ip4=$(get_public_ip 4)
  ip6=$(get_public_ip 6)
  a4=$(resolve_domain A "$DOMAIN")
  a6=$(resolve_domain AAAA "$DOMAIN")
  echo "域名解析：IPv4 ${a4:-无}  IPv6 ${a6:-无}" | tr '\n' ' '
  echo
  echo "本机公网：IPv4 ${ip4:-无}  IPv6 ${ip6:-无}"
  if [[ -n $ip4 ]] && grep -qxF "$ip4" <<<"$a4"; then
    print_ok "域名已解析到本机"
    return 0
  fi
  if [[ -n $ip6 ]] && grep -qxF "$ip6" <<<"$a6"; then
    print_ok "域名已解析到本机"
    return 0
  fi
  print_warn "域名没有解析到本机，Caddy 将无法申请证书"
  read -rp "是否继续？[y/N]：" yn
  [[ $yn == [Yy] ]] || exit 2
}

# ─── 时间同步 ───
# 注释掉原有的时间服务器，只用谷歌的；重复运行只保留一份
configure_chrony_file() {
  local conf=$1
  template_file system/chrony-google.conf || return 1
  sed -i '/^# BEGIN mihomo-next$/,/^# END mihomo-next$/d' "$conf"
  sed -i -E 's/^((pool|server|sourcedir)[[:space:]].*)$/# \1/' "$conf"
  if [[ -s $conf && -n $(tail -c1 "$conf") ]]; then
    echo >>"$conf"
  fi
  printf '%s\n' "# BEGIN mihomo-next" "$(<"$TEMPLATE_FILE")" "# END mihomo-next" >>"$conf"
}

configure_chrony() {
  local conf=/etc/chrony/chrony.conf
  [[ -f $conf ]] || conf=/etc/chrony.conf
  if [[ ! -f $conf ]]; then
    print_error "找不到 chrony 配置文件"
    return 1
  fi
  configure_chrony_file "$conf" || return 1
  timedatectl set-timezone Asia/Shanghai >/dev/null 2>&1
  systemctl enable chrony >/dev/null 2>&1
  systemctl restart chrony
  timedatectl set-ntp true >/dev/null 2>&1
  print_ok "时间同步已设置（谷歌时间服务器，时区 Asia/Shanghai）"
  wait_time_sync
}

now_time() {
  date '+%Y-%m-%d %H:%M:%S %Z'
}

# 等 chrony 连上时间服务器，立即校准一次，再显示同步后的时间
wait_time_sync() {
  local server
  print_info "等待时间同步（最多 30 秒）"
  if ! chronyc waitsync 15 0 0 2 >/dev/null 2>&1; then
    print_warn "30 秒内没有同步上，当前时间 $(now_time)，chrony 会在后台继续同步"
    return 0
  fi
  chronyc makestep >/dev/null 2>&1
  server=$(chronyc tracking 2>/dev/null | awk -F'[()]' '/^Reference ID/ {print $2; exit}')
  print_ok "时间已同步：$(now_time)（时间服务器 ${server:-未知}）"
}

time_sync_state() {
  if chronyc tracking 2>/dev/null | grep -qE '^Leap status +: Normal'; then
    echo -e "${Green}已同步${Font}"
  else
    echo -e "${Red}未同步${Font}"
  fi
}


# Read only known keys as data. Never execute a saved configuration.
STATE_KEYS=(PROXY DOMAIN VLESS_PORT UUID PRIVATE_KEY PUBLIC_KEY SS_PORT SS_PASSWORD READER_PUBLIC_PORT READER_VERSION
  SS_CIPHER SS_UDP VLESS_FLOW VLESS_SNI SHORT_ID)
load_info() {
  local key value line
  local -A seen=()
  for key in "${STATE_KEYS[@]}"; do printf -v "$key" '%s' ''; done
  SS_CIPHER=$DEFAULT_SS_CIPHER SS_UDP=true VLESS_FLOW=xtls-rprx-vision
  if [[ -e $STATE_DIR/info.conf ]]; then
    DEPLOYMENT=旧版本安装，请重装系统
    return 0
  fi
  DEPLOYMENT=未安装
  [[ -e $INFO_FILE ]] || return 0
  [[ -f $INFO_FILE && ! -L $INFO_FILE ]] || return 1
  while IFS= read -r line || [[ -n $line ]]; do
    [[ $line == *=* ]] || return 1
    key=${line%%=*}
    value=${line#*=}
    [[ $key =~ ^[A-Z_]+$ && " ${STATE_KEYS[*]} " == *" $key "* ]] || return 1
    [[ -z ${seen[$key]:-} ]] || return 1
    seen[$key]=1
    printf -v "$key" '%s' "$value"
  done <"$INFO_FILE"
  case $PROXY in
    vless)
      [[ -n $UUID && -n $PRIVATE_KEY && -n $PUBLIC_KEY && $VLESS_PORT == "$READER_PUBLIC_PORT" && -n $VLESS_PORT ]] || return 1
      DEPLOYMENT='VLESS Reality + Reader' ;;
    ss)
      [[ -n $SS_PASSWORD && -n $SS_PORT ]] || return 1
      DEPLOYMENT='Shadowsocks 2022'
      if has_reader; then DEPLOYMENT+=' + Reader'; fi ;;
    '') has_reader || return 1; DEPLOYMENT=Reader ;;
    *) return 1 ;;
  esac
  if has_reader; then
    [[ $DOMAIN =~ ^([a-z0-9-]+\.)+[a-z]{2,}$ ]] && valid_image_tag "$READER_VERSION" || return 1
  fi
}

has_reader() { [[ -n $READER_PUBLIC_PORT ]]; }

save_info() {
  local key tmp
  tmp=$(mktemp "$STATE_DIR/.deployment.XXXXXX") || return 1
  for key in "${STATE_KEYS[@]}"; do
    printf '%s=%s\n' "$key" "${!key}" >>"$tmp" || { rm -f "$tmp"; return 1; }
  done
  chmod 600 "$tmp" && mv -fT "$tmp" "$INFO_FILE"
}

deployment_line() {
  echo -e "${1:-}当前部署：${Green}${DEPLOYMENT}${Font}"
}

show_info() {
  local ip suffix="" label=Reader udp=开启
  if [[ ${1:-} == sections ]]; then
    case $PROXY in
      ss) echo "—————— Shadowsocks 2022 ——————" ;;
      vless) echo "—————— VLESS Reality ——————" ;;
    esac
  fi
  if [[ $PROXY == ss ]]; then
    if [[ ${1:-} == sections ]]; then ip=$connection_ip
    else ip=$(get_public_ip 4 || get_public_ip 6 || :); fi
    [[ $SS_UDP != false ]] || udp=关闭
    echo -e "地址（IP）：${Blue}${ip:-获取失败，请填服务器的 IP}${Font}"
    echo -e "端口：${Blue}${SS_PORT}${Font}"
    echo -e "加密：${Blue}${SS_CIPHER}${Font}"
    echo -e "密码：${Blue}${SS_PASSWORD}${Font}"
    echo -e "UDP：${Blue}${udp}${Font}"
  elif [[ $PROXY == vless ]]; then
    echo -e "地址（域名）：${Blue}${DOMAIN}${Font}"
    echo -e "端口：${Blue}${VLESS_PORT}${Font}"
    echo -e "UUID：${Blue}${UUID}${Font}"
    echo -e "流控：${Blue}${VLESS_FLOW:-（空）}${Font}"
    echo -e "SNI：${Blue}${VLESS_SNI:-$DOMAIN}${Font}"
    echo -e "公钥（public-key）：${Blue}${PUBLIC_KEY}${Font}"
    echo -e "short-id：${Blue}${SHORT_ID:-（空）}${Font}"
  fi
  if has_reader; then
    [[ $READER_PUBLIC_PORT == 443 ]] || suffix=":$READER_PUBLIC_PORT"
    if [[ ${1:-} == sections ]]; then
      if [[ -n $PROXY ]]; then echo; fi
      echo "—————— Reader ——————"
      label=访问地址
    fi
    echo -e "${label}：${Blue}https://${DOMAIN}${suffix}${Font}"
  fi
}

new_uuid() {
  cat /proc/sys/kernel/random/uuid
}

new_ss_password() {
  local bytes=16
  [[ $SS_CIPHER == "$DEFAULT_SS_CIPHER" ]] || bytes=32
  head -c "$bytes" /dev/urandom | base64
}

# 端口的 TCP 或 UDP 有没有被占用。第一次安装时选端口还在装依赖之前，系统可能还没有 lsof，
# 就用系统自带的 ss
port_in_use() {
  local port=$1
  if command -v lsof >/dev/null 2>&1; then
    lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1 || lsof -nP -iUDP:"$port" >/dev/null 2>&1
  elif command -v ss >/dev/null 2>&1; then
    ss -Hlntu "sport = :$port" 2>/dev/null | grep -q .
  else
    return 1
  fi
}

# TCP 和 UDP 都没被占用的随机端口
random_ss_port() {
  local port
  while true; do
    port=$(shuf -i "$SS_PORT_MIN-$SS_PORT_MAX" -n 1)
    if [[ $port != "$READER_PUBLIC_PORT" ]] && ! port_in_use "$port"; then
      echo "$port"
      return 0
    fi
  done
}

generate_keys() {
  local out
  out=$("$MIHOMO_BIN" generate reality-keypair 2>/dev/null) || return 1
  PRIVATE_KEY=$(awk -F': *' '/^PrivateKey/ {print $2}' <<<"$out")
  PUBLIC_KEY=$(awk -F': *' '/^PublicKey/ {print $2}' <<<"$out")
  [[ -n $PRIVATE_KEY && -n $PUBLIC_KEY ]]
}

# ─── GitHub 版本 ───
github_latest_tag() {
  local api
  api=$(wget -qO- --timeout=15 --tries=2 "https://api.github.com/repos/$1/releases/latest") || return 1
  if [[ $api =~ \"tag_name\":[[:space:]]*\"([^\"]+)\" ]]; then
    echo "${BASH_REMATCH[1]}"
  else
    return 1
  fi
}

# ─── Mihomo ───
mihomo_current_version() {
  [[ -x $MIHOMO_BIN ]] || return 0
  "$MIHOMO_BIN" -v 2>/dev/null | grep -oE 'v[0-9]+\.[0-9]+\.[0-9]+' | head -n1
}

binary_version() {
  if [[ $1 == mihomo ]]; then
    "$2" -v 2>/dev/null | grep -oE 'v[0-9]+\.[0-9]+\.[0-9]+' | head -n1
  else
    "$2" version 2>/dev/null | grep -oE '^v[0-9]+\.[0-9]+\.[0-9]+'
  fi
}

binary_arch() {
  local header
  header=$(od -An -v -tx1 -N20 "$1" | tr -d '[:space:]') || return 1
  case "$ARCH:$header" in
    amd64:7f454c460201????????????????????????3e00|arm64:7f454c460201????????????????????????b700) return 0 ;;
    *) return 1 ;;
  esac
}

download_binary() {
  local name=$1 version=$2 tmp=$3 url file digest
  if [[ $name == mihomo ]]; then
    file="mihomo-linux-${MIHOMO_ARCH}-${version}.gz"
    url="https://github.com/$MIHOMO_REPO/releases/download/$version"
    wget -q --show-progress --timeout=30 --tries=2 -O "$tmp/archive" "$url/$file" &&
      gzip -dc "$tmp/archive" >"$tmp/mihomo" || return 1
  else
    file="caddy_${version#v}_linux_${ARCH}.tar.gz"
    url="https://github.com/$CADDY_REPO/releases/download/$version"
    wget -q --show-progress --timeout=30 --tries=2 -O "$tmp/archive" "$url/$file" &&
      wget -q --timeout=30 --tries=2 -O "$tmp/sums" "$url/caddy_${version#v}_checksums.txt" || return 1
    digest=$(awk -v f="$file" '$2 == f {print $1}' "$tmp/sums")
    [[ -n $digest && $digest == "$(sha512sum "$tmp/archive" | awk '{print $1}')" ]] ||
      { print_error "Caddy 文件校验失败"; return 1; }
    tar -xOzf "$tmp/archive" caddy >"$tmp/caddy" || return 1
  fi
  binary_arch "$tmp/$name" && chmod 755 "$tmp/$name" &&
    [[ $(binary_version "$name" "$tmp/$name") == "$version" ]]
}

# Stage on the destination filesystem. A failed preflight cannot enter recovery.
install_binary() (
  local name=$1 version=${2:-} operation=${3:-install} current repo dest config tmp active=0
  if [[ $name == mihomo ]]; then
    repo=$MIHOMO_REPO dest=$MIHOMO_BIN config=$MIHOMO_CONF
    current=$(mihomo_current_version) || current=""
  else
    repo=$CADDY_REPO dest=$CADDY_BIN config=$CADDY_CONF
    current=$(caddy_current_version) || current=""
  fi
  if [[ -z $version ]]; then
    version=$(github_latest_tag "$repo") || {
      print_error "无法访问 GitHub API，可以手动指定版本号"
      return 1
    }
    if [[ -n $current && $current == "v${version#v}" ]]; then
      print_ok "$name 已是 $current"
      return 0
    fi
  fi
  [[ $version =~ ^v?[0-9]+\.[0-9]+\.[0-9]+$ ]] || { print_error "版本号无效"; return 1; }
  version="v${version#v}"
  if [[ $operation == update ]]; then
    [[ -f $dest && ! -L $dest && -s $config && ! -L $config ]] ||
      { print_error "请检查已安装的程序和配置文件"; return 1; }
  elif [[ $name == mihomo && -f $MIHOMO_BIN_DIR ]]; then
    [[ ! -e $MIHOMO_BIN_DIR.bak ]] && mv "$MIHOMO_BIN_DIR" "$MIHOMO_BIN_DIR.bak" || return 1
    print_warn "原程序已保存到 $MIHOMO_BIN_DIR.bak"
  fi
  mkdir -p "$(dirname "$dest")" || return 1
  tmp=$(mktemp -d "$(dirname "$dest")/.install.XXXXXX") || return 1
  trap '[[ -z $tmp ]] || rm -rf "$tmp"' EXIT
  if [[ $operation == update ]]; then
    cp -p "$config" "$tmp/config" && cp -p "$dest" "$tmp/old" || return 1
  fi
  print_info "安装 $name $version（当前：${current:-未安装}）"
  download_binary "$name" "$version" "$tmp" ||
    { print_error "下载或验证 $name $version 失败"; return 1; }
  if [[ $operation != update ]]; then
    mv -fT "$tmp/$name" "$dest"
    return $?
  fi
  if [[ $name == mihomo ]]; then
    MIHOMO_BIN="$tmp/mihomo" check_mihomo_config || return 1
  else
    CADDY_BIN="$tmp/caddy" check_caddy_config || return 1
  fi
  if systemctl is-active --quiet "$name"; then active=1; fi
  cmp -s "$config" "$tmp/config" && cmp -s "$dest" "$tmp/old" ||
    { print_error "安装文件或配置已变更，请重试"; return 1; }
  mv -fT "$tmp/$name" "$dest" || return 1
  if [[ $(binary_version "$name" "$dest") == "$version" ]] &&
     systemctl restart "$name" && sleep 2 && systemctl is-active --quiet "$name" &&
     service_binary_matches "$name" "$dest"; then
    print_ok "$name $version 运行中"
    return 0
  fi
  print_error "$name 更新失败"
  if mv -fT "$tmp/old" "$dest" &&
     { if (( active )); then
         systemctl restart "$name" && sleep 2 && systemctl is-active --quiet "$name" &&
           service_binary_matches "$name" "$dest"
       else
         systemctl stop "$name" && ! systemctl is-active --quiet "$name"
       fi; }; then
    print_ok "已恢复原程序和服务状态"
  else
    print_error "自动恢复失败，请检查 $name 服务，恢复文件保存在 $tmp"
    tmp=""
  fi
  return 1
)

service_binary_matches() {
  local pid
  pid=$(systemctl show -p MainPID --value "$1") &&
    [[ $pid =~ ^[1-9][0-9]+$ && /proc/$pid/exe -ef $2 ]]
}

install_mihomo() { install_binary mihomo "${1:-}" "${2:-install}"; }
install_caddy() { install_binary caddy "${1:-}" "${2:-install}"; }

write_mihomo_service() {
  render_template mihomo/mihomo.service "$MIHOMO_SERVICE" || return 1
  systemctl daemon-reload
}

# Management must not apply or discard pending edits, even on a 1.2.0 record.
has_saved_proxy() {
  [[ -f $INFO_FILE ]] && grep -Eq '^PROXY=(ss|vless)$' "$INFO_FILE"
}

check_saved_proxy() {
  if has_saved_proxy && ! connection_data compare >/dev/null 2>&1; then
    print_error "请先检查配置和依赖，并在 Connection 中同步"
    return 1
  fi
}

write_mihomo_config() {
  if has_saved_proxy; then
    local port=$SS_PORT value=$SS_PASSWORD
    if [[ $PROXY == vless ]]; then port=$VLESS_PORT; value=$UUID; fi
    connection_data patch 3<<<"$port"$'\n'"$value" >/dev/null 2>&1 || { print_error "请检查配置并在 Connection 中同步"; return 1; }
    return 0
  fi
  if [[ $PROXY == ss ]]; then
    render_template mihomo/shadowsocks-2022.yaml "$MIHOMO_CONF" \
      PORT="$SS_PORT" SS_PASSWORD="$SS_PASSWORD" SS_CIPHER="$SS_CIPHER" || return 1
  else
    render_template mihomo/vless-reality.yaml "$MIHOMO_CONF" \
      DOMAIN="$DOMAIN" PORT="$VLESS_PORT" UUID="$UUID" PRIVATE_KEY="$PRIVATE_KEY" \
      CADDY_TLS_PORT="$CADDY_TLS_PORT" || return 1
  fi
  # Mihomo creates its Unix socket with permissive mode. Keep it inside
  # the root-only deployment directory. Never add a TCP control listener.
  sed -i "1i external-controller-unix: $STATE_DIR/mihomo.sock" "$MIHOMO_CONF" &&
    chmod 600 "$MIHOMO_CONF"
}

check_mihomo_config() {
  local -a extra=()
  if [[ -n ${1:-} ]]; then extra=(-f "$1"); fi
  if ! "$MIHOMO_BIN" -t -d "$MIHOMO_CONF_DIR" "${extra[@]}" >/dev/null 2>&1; then
    print_error "Mihomo 配置检查未通过"
    return 1
  fi
}

restart_mihomo() {
  check_mihomo_config || return 1
  systemctl enable mihomo >/dev/null 2>&1
  systemctl restart mihomo || { print_error "Mihomo 重启失败"; return 1; }
  sleep 2
  if systemctl is-active --quiet mihomo; then
    print_ok "Mihomo 运行中"
  else
    print_error "Mihomo 启动失败，可以运行 $MIHOMO_BIN -d $MIHOMO_CONF_DIR 查看原因"
    return 1
  fi
}

# ─── Caddy ───
caddy_current_version() {
  [[ -x $CADDY_BIN ]] || return 0
  "$CADDY_BIN" version 2>/dev/null | grep -oE '^v[0-9]+\.[0-9]+\.[0-9]+'
}

# Docker 版本号，比如 26.1.5（去掉 Debian 包的 +dfsg1 这类后缀）
docker_current_version() {
  command -v docker >/dev/null 2>&1 || return 0
  docker --version 2>/dev/null | sed -nE 's/^Docker version ([0-9]+(\.[0-9]+)*).*/\1/p'
}

docker_package() {
  local package
  for package in docker-ce docker.io; do
    if [[ $(dpkg-query -W -f='${db:Status-Status}' "$package" 2>/dev/null) == installed ]]; then
      echo "$package"
      return 0
    fi
  done
  return 1
}

docker_system_name() {
  if [[ $OS_ID == ubuntu ]]; then
    echo Ubuntu
  else
    echo Debian
  fi
}

# Only the private proposal is edited. Locate the two managed JSON leaves
# by path, preserving formatting and equal strings at unrelated paths.
edit_caddy_port() {
  python3 -IB - "$CADDY_CONF" "$INFO_FILE" "$READER_PUBLIC_PORT" "$CADDY_TLS_PORT" "$1" <<'PY'
import json, stat, sys
from pathlib import Path

path, record = map(Path, sys.argv[1:3])
port, fallback, action = sys.argv[3:]
def unique(pairs):
    obj = dict(pairs)
    if len(obj) != len(pairs):
        raise ValueError()
    return obj

def location(p):
    return "https://{http.request.host}" + ("" if p == "443" else ":" + p) + "{http.request.uri}"

def span(text, path):
    # The whole document is already validated, with duplicate keys rejected.
    # Walk only the requested path, skipping siblings with the JSON decoder.
    decode = json.JSONDecoder().raw_decode
    def skip(i):
        while text[i] in " \t\r\n":
            i += 1
        return i

    pos = skip(0)
    for part in path:
        obj = text[pos] == "{"
        pos = skip(pos + 1)
        index = 0
        while True:
            if obj:
                key, end = decode(text, pos)
                pos = skip(skip(end) + 1)  # colon
            else:
                key = index
            if key == part:
                break
            pos = skip(skip(decode(text, pos)[1]) + 1)  # comma
            index += 1
    return pos, decode(text, pos)[1]


def edit():
    info = record.read_bytes()
    saved = dict(line.split("=", 1) for line in info.decode().splitlines())
    old = saved["READER_PUBLIC_PORT"]
    vless = saved["PROXY"] == "vless"
    original = path.read_bytes()
    text = original.decode()
    expected = json.loads(text, object_pairs_hook=unique)
    servers = expected["apps"]["http"]["servers"]
    reader = servers["reader"]
    listen = reader["listen"]
    if listen != ["127.0.0.1:" + fallback if vless else ":" + old]:
        raise ValueError()
    if reader["routes"][0]["match"][0]["host"] != [saved["DOMAIN"]]:
        raise ValueError()
    target = servers["redirect"]["routes"][0]["handle"][0]["headers"]["Location"]
    if target != [location(old)]:
        raise ValueError()
    if not stat.S_ISREG(path.lstat().st_mode):
        raise ValueError()
    if action == "check":
        if port != old:
            raise ValueError()
        return
    prefix = ("apps", "http", "servers")
    redirect_path = prefix + ("redirect", "routes", 0, "handle", 0, "headers", "Location", 0)
    target[0] = location(port)
    edits = [(span(text, redirect_path), target[0])]
    if not vless:
        listen[0] = ":" + port
        edits.append((span(text, prefix + ("reader", "listen", 0)), listen[0]))
    edited = text
    for (start, end), value in sorted(edits, reverse=True):
        edited = edited[:start] + json.dumps(value) + edited[end:]
    if json.loads(edited, object_pairs_hook=unique) != expected:
        raise ValueError()
    path.write_bytes(edited.encode())

try:
    edit()
except Exception:
    sys.exit("请检查 Caddy 监听和跳转配置")
PY
}

write_caddy_service() {
  render_template caddy/caddy.service "$CADDY_SERVICE" || return 1
  systemctl daemon-reload
}

write_caddy_config() {
  local suffix="" listen=":$READER_PUBLIC_PORT"
  [[ $PROXY != vless ]] || listen="127.0.0.1:$CADDY_TLS_PORT"
  [[ $READER_PUBLIC_PORT == 443 ]] || suffix=":$READER_PUBLIC_PORT"
  render_template caddy/caddy.json "$CADDY_CONF" DOMAIN="$DOMAIN" \
    LISTEN="$listen" PORT_SUFFIX="$suffix" READER_PORT="$READER_PORT"
}

check_caddy_config() {
  local out
  if ! out=$(XDG_DATA_HOME=$CADDY_XDG XDG_CONFIG_HOME=$CADDY_XDG "$CADDY_BIN" validate --config "$CADDY_CONF" 2>&1); then
    print_error "Caddy 配置检查未通过"
    return 1
  fi
}

restart_caddy() {
  check_caddy_config || return 1
  systemctl enable caddy >/dev/null 2>&1
  systemctl restart caddy || { print_error "Caddy 重启失败"; return 1; }
  sleep 2
  if systemctl is-active --quiet caddy; then
    print_ok "Caddy 运行中"
  else
    print_error "Caddy 启动失败，可以运行 $CADDY_BIN run --config $CADDY_CONF 查看原因"
    return 1
  fi
}

cert_exists() {
  compgen -G "$CADDY_DATA/certificates/*/$DOMAIN/$DOMAIN.crt" >/dev/null
}

wait_for_cert() {
  print_info "等待 Caddy 申请证书（最多 90 秒）"
  for _ in $(seq 1 45); do
    if cert_exists; then
      print_ok "证书已就绪"
      return 0
    fi
    sleep 2
  done
  print_warn "暂时还没拿到证书。请确认域名已解析到本机、80 端口能从外网访问，Caddy 会自动重试"
  return 1
}

# ─── Reader（Docker） ───
compose() {
  compose_file "$COMPOSE_FILE" "$@"
}

compose_file() {
  local file=$1
  shift
  if docker compose version >/dev/null 2>&1; then
    docker compose -p "$COMPOSE_PROJECT" -f "$file" "$@"
  else
    # Compose 1.x reads relative seccomp paths from its working directory.
    (cd "$(dirname "$file")" && docker-compose -p "$COMPOSE_PROJECT" -f "$(basename "$file")" "$@")
  fi
}

webview_container() {
  local rows id
  [[ -f $COMPOSE_FILE ]] || return 1
  rows=$(docker ps -a \
    --filter "label=com.docker.compose.project=$COMPOSE_PROJECT" \
    --filter 'label=com.docker.compose.service=webview' \
    --format '{{.ID}} {{.Label "com.docker.compose.oneoff"}}' 2>/dev/null) || return 2
  id=$(awk 'NF && tolower($2) != "true" { print $1 }' <<<"$rows")
  [[ -n $id ]] || return 1
  [[ $id != *$'\n'* ]] || return 2
  echo "$id"
}

valid_image_tag() {
  [[ $1 =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,127}$ ]]
}

# 添加 Docker 官方源：下载签名密钥并核对指纹
add_docker_source() {
  local tmp fps
  print_info "添加 Docker 官方源"
  apt_install gnupg || return 1
  tmp=$(mktemp)
  if ! curl -fsSL --max-time 30 -o "$tmp" "$DOCKER_REPO/$OS_ID/gpg"; then
    rm -f "$tmp"
    print_warn "下载 Docker 签名密钥失败：$DOCKER_REPO/$OS_ID/gpg"
    return 1
  fi
  if ! gpg --batch --yes --dearmor -o "$DOCKER_KEYRING" "$tmp" 2>/dev/null; then
    rm -f "$tmp" "$DOCKER_KEYRING"
    print_warn "Docker 签名密钥格式不对"
    return 1
  fi
  rm -f "$tmp"
  fps=$(gpg --dry-run --quiet --no-keyring --import --import-options import-show "$DOCKER_KEYRING" 2>/dev/null | grep -oE '[0-9A-F]{40}')
  if ! grep -qx "$DOCKER_KEY_FINGERPRINT" <<<"$fps"; then
    rm -f "$DOCKER_KEYRING"
    print_warn "Docker 签名密钥的指纹对不上，已删掉，没有添加软件源（下载到的指纹：${fps:-无}）"
    return 1
  fi
  echo "deb [arch=$(dpkg --print-architecture) signed-by=$DOCKER_KEYRING] $DOCKER_REPO/$OS_ID $OS_CODENAME stable" >"$DOCKER_APT_LIST"
  if ! apt_update; then
    rm -f "$DOCKER_APT_LIST"
    apt_update
    return 1
  fi
  print_ok "已添加 Docker 官方源（$OS_ID $OS_CODENAME）"
}

# 第一次安装用 Docker 官方源（docker-ce）；官方源加不上或装不上时，退回系统软件源里的 docker.io
# 已经装了 Docker 的不动
install_docker() {
  if ! command -v docker >/dev/null 2>&1; then
    if add_docker_source; then
      print_info "安装 Docker（官方源）"
      if apt_install docker-ce docker-ce-cli containerd.io docker-compose-plugin; then
        if [[ " $DOCKER_FROZEN_CODENAMES " == *" $OS_CODENAME "* ]]; then
          print_warn "Docker 官方已不再给 $OS_ID $OS_CODENAME 出新版本：装的是它的最后一个版本，以后不会再有更新；Reader 照常能用"
        fi
      else
        print_warn "从官方源安装 Docker 失败，改用系统软件源里的 docker.io"
        rm -f "$DOCKER_APT_LIST"
        apt_update || return 1
      fi
    else
      print_warn "改用系统软件源里的 docker.io"
    fi
    if ! command -v docker >/dev/null 2>&1; then
      print_info "安装 Docker（系统软件源）"
      apt_install docker.io || {
        print_error "Docker 安装失败"
        return 1
      }
    fi
  fi
  systemctl enable --now docker >/dev/null 2>&1
  if ! docker compose version >/dev/null 2>&1 && ! command -v docker-compose >/dev/null 2>&1; then
    apt_install docker-compose-v2 2>/dev/null || apt_install docker-compose || {
      print_error "docker compose 安装失败"
      return 1
    }
  fi
  print_ok "Docker 就绪：$(docker_current_version)"
}

reader_owned() {
  [[ $(docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' reader-next 2>/dev/null) == "$COMPOSE_PROJECT" ]]
}

reader_service_ready() {
  local name=$1 image=$2 expected_id=$3 status id
  id=$(compose ps -q "$name") || return 1
  [[ -n $id ]] || return 1
  if [[ $(docker inspect -f '{{.Config.Image}} {{.Image}}' "$id" 2>/dev/null) != "$image $expected_id" ]]; then
    return 1
  fi
  local attempt
  for ((attempt=0; attempt<45; attempt++)); do
    status=$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$id" 2>/dev/null)
    case "$status" in
      healthy) return 0 ;;
      running) [[ $name != webview ]] && return 0; return 1 ;;
      starting|created|restarting) sleep 2 ;;
      *) return 1 ;;
    esac
  done
  return 1
}

restore_compose_service() {
  local service=$1 ref=$2 image_id=$3 running=$4 container
  docker image tag "$image_id" "$ref" || return 1
  if [[ $running == true ]]; then
    compose up -d --no-deps "$service" && reader_service_ready "$service" "$ref" "$image_id"
  else
    compose up --no-start --no-deps "$service" && compose stop "$service" || return 1
    if [[ $service == reader ]]; then
      container=reader-next
    else
      container=$(webview_container) || return 1
    fi
    [[ $(docker inspect -f '{{.Config.Image}} {{.Image}} {{.State.Running}}' "$container") == "$ref $image_id false" ]]
  fi
}

ensure_webview_workspace_token() (
  local file=$TOKEN_FILE token temporary
  if [[ -e $file || -L $file ]]; then
    [[ -f $file && ! -L $file ]] || return 1
    LC_ALL=C grep -Eq '^WEBVIEW_INTERACTIVE_TOKEN=[0-9a-f]{64}$' "$file" &&
      [[ $(wc -c <"$file") == 91 ]] && chmod 600 "$file" || return 1
    echo existing
    return
  fi
  token=$(openssl rand -hex 32) || return 1
  [[ $token =~ ^[0-9a-f]{64}$ ]] || return 1
  temporary=$(mktemp "$STATE_DIR/.webview-token.XXXXXX") || return 1
  trap 'rm -f -- "$temporary"' EXIT
  printf 'WEBVIEW_INTERACTIVE_TOKEN=%s\n' "$token" >"$temporary" &&
    mv -fT "$temporary" "$file" || return 1
  echo created
)


render_compose() {
  local next=$1 reader=$2 webview=${3:-}
  valid_image_tag "$reader" || return 1
  if [[ -n $webview ]]; then
    valid_image_tag "$webview" || return 1
    render_template webview/docker-compose.webview.yaml "$next" READER_VERSION="$reader" \
      WEBVIEW_VERSION="$webview" READER_PORT="$READER_PORT" || return 1
  else
    render_template reader/docker-compose.yaml "$next" READER_VERSION="$reader" \
      READER_PORT="$READER_PORT" || return 1
  fi
  if ! docker compose version >/dev/null 2>&1; then
    sed -i '1i version: "2.3"' "$next" || return 1
  fi
  compose_file "$next" config -q || { print_error "Docker Compose 配置校验失败"; return 1; }
}

deploy_reader() (
  local target=$1 completion=${2:-} reader_ref image_id next previous=""
  local old_ref="" old_id="" old_running details had_reader=0 out failure=""
  local explicit=${3:-0} env_digest stamp=$STATE_DIR/reader/.applied-env
  local -a force=()
  if [[ $explicit == 1 ]]; then force+=(--force-recreate); fi
  valid_image_tag "$target" || { print_error "Reader 版本无效：$target"; return 1; }
  reader_ref="$READER_IMAGE:$target"
  mkdir -p "$STATE_DIR/reader" || return 1
  if docker inspect reader-next >/dev/null 2>&1; then
    if ! reader_owned || [[ ! -f $COMPOSE_FILE ]]; then
      print_error "已有同名 Reader 容器，且无法使用本脚本的配置恢复。请检查后再试。"
      return 1
    fi
    had_reader=1
    details=$(docker inspect -f '{{.Config.Image}} {{.Image}} {{.State.Running}}' reader-next) || return 1
    read -r old_ref old_id old_running <<<"$details"
    [[ $old_ref == "$READER_IMAGE:"* && -n $old_id ]] || return 1
  fi

  next=$(mktemp "$STATE_DIR/reader/.compose.XXXXXX") || return 1
  trap 'rm -f "$next" ${previous:+"$previous"}' EXIT
  if [[ ! -f $READER_ENV ]]; then
    render_template reader/reader.env "$READER_ENV" || return 1
  fi
  local webview=""
  if [[ -f $VERSION_FILE ]]; then
    webview=$(<"$VERSION_FILE")
    [[ -n $webview && -s $PROFILE_FILE && -s $TOKEN_FILE ]] &&
      ensure_webview_workspace_token >/dev/null || return 1
  fi
  render_compose "$next" "$target" "$webview" || return 1

  if [[ -f $COMPOSE_FILE ]]; then
    previous=$(mktemp "$STATE_DIR/.reader-previous.XXXXXX") || return 1
    cp -p "$COMPOSE_FILE" "$previous" && chmod --reference="$COMPOSE_FILE" "$next" || return 1
  fi
  env_digest=$(sha256sum "$READER_ENV") || return 1
  print_info "下载 Reader 镜像 $reader_ref"
  if ! docker pull "$reader_ref" ||
     ! image_id=$(docker image inspect -f '{{.Id}}' "$reader_ref") || [[ -z $image_id ]]; then
    if [[ $reader_ref == "$old_ref" ]]; then
      docker image tag "$old_id" "$old_ref" || print_error "Reader 镜像标签恢复失败"
    fi
    print_error "Reader 镜像拉取或检查失败：$reader_ref"
    return 1
  fi
  if [[ $completion == save-info && $explicit == 0 && $image_id == "$old_id" ]]; then
    # Avoid changing a pinned reference just because latest is an alias.
    if [[ $reader_ref != "$old_ref" ]]; then
      reader_ref=$old_ref READER_VERSION=${old_ref##*:}
      render_compose "$next" "$READER_VERSION" "$webview" || return 1
    fi
    if [[ -f $stamp && $(<"$stamp") == "$image_id $env_digest" ]] &&
       cmp -s "$next" "$COMPOSE_FILE" && reader_service_ready reader "$reader_ref" "$image_id"; then
      print_ok "Reader 镜像和设置没有变化"
      return 0
    fi
  fi
  if ! mv -fT "$next" "$COMPOSE_FILE"; then
    if [[ $reader_ref == "$old_ref" ]]; then
      docker image tag "$old_id" "$old_ref" || print_error "Reader 镜像标签恢复失败"
    fi
    print_error "无法替换 Compose 配置"
    return 1
  fi

  if ! out=$(compose up -d --no-deps "${force[@]}" reader 2>&1); then
    printf '%s\n' "$out" | tail -n 8 >&2
    failure="Docker Compose 启动失败"
  elif ! reader_service_ready reader "$reader_ref" "$image_id"; then
    failure="Reader $target 未通过健康检查"
  elif [[ $completion == save-info ]] && ! save_info; then
    failure="安装目录的版本记录保存失败"
  elif [[ $completion != save-info ]] && ! apply_ingress "$completion" install; then
    failure="入口重新配置失败，正在恢复原 Reader 部署"
  fi
  if [[ -n $failure ]]; then
    print_error "$failure"
    if [[ $had_reader == 0 ]] && ! compose rm -f -s reader; then
      print_error "请检查失败部署的容器，数据卷已保留"
    fi
    if [[ -n $previous ]]; then
      if ! mv -fT "$previous" "$COMPOSE_FILE"; then
        print_error "无法恢复 Compose 文件，原配置保存在 $previous"
        previous=""
        return 1
      fi
    else
      rm -f "$COMPOSE_FILE"
    fi
    if [[ $had_reader == 1 ]]; then
      if restore_compose_service reader "$old_ref" "$old_id" "$old_running"; then
        print_ok "已恢复原 Reader 部署和数据卷"
      else
        print_error "原配置和数据卷已保留，自动恢复未通过。请检查 Docker 日志后重试。"
      fi
    fi
    return 1
  fi
  # The digest is only a cache. With no trusted digest, let Compose
  # reconcile effective settings without forcing a replacement.
  if ! printf '%s\n' "$image_id $env_digest" >"$next" || ! mv -fT "$next" "$stamp"; then
    rm -f "$stamp"
  fi
  print_ok "Reader $target 运行中"
)

# Snapshot only the units this action owns. A second deployment must not
# restart or replace the service belonging to the first deployment.
configure_ingress() {
  local component=$1 operation=$2
  if [[ $component != reader ]]; then
    if [[ $operation == install ]]; then
      install_mihomo && write_mihomo_service || return 1
      if [[ $component == vless && -z $PRIVATE_KEY ]]; then
        generate_keys || { print_error "生成 Reality 密钥失败"; return 1; }
      fi
      write_mihomo_config || return 1
    fi
    restart_mihomo || return 1
  fi
  if [[ $component == reader || $component == vless ]]; then
    if [[ $operation == install ]]; then
      install_caddy && write_caddy_service || return 1
      if ! saved_reader; then write_caddy_config || return 1; fi
    fi
    restart_caddy || return 1
  fi
  if [[ $operation == config ]]; then
    cmp -s "$INFO_FILE" "$snapshot/record" || return 1
  fi
  save_info
}

saved_reader() {
  [[ -f $INFO_FILE ]] && grep -Eq '^READER_PUBLIC_PORT=[0-9]+$' "$INFO_FILE"
}

# Use a same-directory rename even if the snapshot lives on another mount.
install_proposal() (
  local proposal=$1 target=$2 prior=$3 record=$4 tmp
  tmp=$(mktemp "${target%/*}/.ingress.XXXXXX") || return 1
  trap 'rm -f "$tmp"' EXIT
  cp -p "$proposal" "$tmp" && [[ -f $target && ! -L $target ]] &&
    cmp -s "$target" "$prior" && cmp -s "$INFO_FILE" "$record" &&
    mv -fT "$tmp" "$target"
)

apply_ingress() (
  local component=$1 operation=$2 version=${3:-} snapshot file service i restored=1
  if [[ $operation == update ]]; then
    case $component in
      mihomo) install_mihomo "$version" update ;;
      caddy) install_caddy "$version" update ;;
      *) return 1 ;;
    esac
    return $?
  fi
  if [[ $operation == install && ( $component == reader || $component == vless ) ]] && saved_reader; then
    edit_caddy_port check || return 1
  fi
  local -a files=() services=() proposals=()
  local committed=0
  if [[ $component != reader && $component != caddy ]]; then
    check_saved_proxy || return 1
    services+=(mihomo)
    files+=("$MIHOMO_CONF")
    [[ $operation == config ]] || files+=("$MIHOMO_BIN" "$MIHOMO_SERVICE")
  fi
  if [[ $component != ss && $component != mihomo ]]; then
    services+=(caddy)
    files+=("$CADDY_CONF")
    [[ $operation == config ]] || files+=("$CADDY_BIN" "$CADDY_SERVICE")
  fi
  local -A active enabled
  snapshot=$(mktemp -d "$STATE_DIR/.ingress-previous.XXXXXX") || return 1
  trap '[[ -z $snapshot ]] || rm -rf "$snapshot"' EXIT
  for i in "${!files[@]}"; do
    file=${files[$i]}
    if [[ -e $file || -L $file ]]; then
      cp -a "$file" "$snapshot/$i" || return 1
    fi
  done
  if [[ $operation == config ]]; then
    # Validate both halves of a shared-port edit before installing either.
    cp -p "$INFO_FILE" "$snapshot/record" || return 1
    for i in "${!files[@]}"; do
      file=${files[$i]}
      [[ -f $file && ! -L $file ]] || return 1
      proposals[$i]="$snapshot/next-$i.${file##*.}"
      cp -p "$snapshot/$i" "${proposals[$i]}" || return 1
      if [[ $file == "$CADDY_CONF" ]]; then
        saved_reader && CADDY_CONF="${proposals[$i]}" edit_caddy_port propose &&
          CADDY_CONF="${proposals[$i]}" check_caddy_config || return 1
      else
        has_saved_proxy && MIHOMO_CONF="${proposals[$i]}" write_mihomo_config &&
          check_mihomo_config "${proposals[$i]}" || return 1
      fi
    done
  fi
  for service in "${services[@]}"; do
    if systemctl is-active --quiet "$service"; then active[$service]=1; fi
    enabled[$service]=$(systemctl is-enabled "$service" 2>/dev/null) || :
  done

  if [[ $operation == config ]]; then
    for i in "${!files[@]}"; do
      cmp -s "$snapshot/$i" "${files[$i]}" || { print_error "配置已变更，请重试"; return 1; }
    done
    for i in "${!files[@]}"; do
      if ! install_proposal "${proposals[$i]}" "${files[$i]}" "$snapshot/$i" "$snapshot/record"; then
        print_error "无法应用配置，请检查文件后重试"
        (( committed )) || return 1
        break
      fi
      ((committed+=1))
    done
  fi
  if [[ $operation != config || $committed == "${#files[@]}" ]] &&
     configure_ingress "$component" "$operation"; then
    return 0
  fi

  # Stop partially configured services before restoring their units, binaries and config.
  for service in "${services[@]}"; do
    systemctl stop "$service" >/dev/null 2>&1 || :
  done
  for i in "${!files[@]}"; do
    file=${files[$i]}
    if [[ $operation == config ]]; then
      (( i < committed )) || continue
      if ! cmp -s "$file" "${proposals[$i]}"; then restored=0; continue; fi
    fi
    if [[ -e $snapshot/$i || -L $snapshot/$i ]]; then
      cp -a --remove-destination "$snapshot/$i" "$file" || restored=0
    else
      rm -f "$file" || restored=0
    fi
  done
  systemctl daemon-reload || restored=0
  for service in "${services[@]}"; do
    case "${enabled[$service]}" in
      enabled) systemctl enable "$service" >/dev/null 2>&1 || restored=0 ;;
      enabled-runtime)
        systemctl disable "$service" >/dev/null 2>&1 &&
          systemctl enable --runtime "$service" >/dev/null 2>&1 || restored=0 ;;
      disabled|not-found|'') systemctl disable "$service" >/dev/null 2>&1 || : ;;
    esac
    if [[ ${active[$service]:-0} == 1 ]]; then
      systemctl start "$service" && systemctl is-active --quiet "$service" || restored=0
    elif systemctl is-active --quiet "$service"; then
      restored=0
    fi
  done
  if [[ $restored == 1 ]]; then
    print_ok "已恢复原服务配置与运行状态"
  else
    print_error "入口自动恢复失败，原文件备份保存在 $snapshot"
    snapshot=""
  fi
  return 1
)


# Test the saved ports as well, even if the other service is stopped.
require_free_port() {
  local port=$1 owner=${2:-} pid listeners
  if [[ $port != "$SS_PORT" && $port != "$READER_PUBLIC_PORT" ]] && ! port_in_use "$port"; then
    return 0
  fi
  if [[ -n $owner ]] && ! port_in_use "$port"; then return 0; fi
  if [[ $owner == reader ]]; then
    if reader_owned && [[ $(docker inspect -f '{{.State.Running}}' reader-next) == true ]] &&
       [[ $(docker port reader-next "$READER_PORT/tcp") == "127.0.0.1:$READER_PORT" ]]; then
      return 0
    fi
  elif [[ -n $owner ]]; then
    pid=$(systemctl show -p MainPID --value "$owner") || return 1
    listeners=$( { lsof -nP -t -iTCP:"$port" -sTCP:LISTEN; lsof -nP -t -iUDP:"$port"; } 2>/dev/null | sort -u)
    if [[ $pid =~ ^[1-9][0-9]*$ && $listeners == "$pid" ]]; then return 0; fi
  fi
  print_error "端口 $port 已被占用，请换一个"
  return 1
}

install_deployment() {
  local requested=$1 reinstall=0 initial=0
  [[ -f $INFO_FILE ]] || initial=1
  if [[ $requested == vless && $initial == 0 && $PROXY != vless ]] ||
     [[ $requested != vless && $PROXY == vless ]]; then
    print_error "VLESS Reality 不能与 Shadowsocks 2022 或独立 Reader 同时安装"
    return 1
  fi
  if [[ $requested == ss ]]; then
    if [[ $PROXY == ss ]]; then
      reinstall=1
      require_free_port "$SS_PORT" mihomo || return 1
    else
      read_port "$(random_ss_port)" && require_free_port "$PORT" || return 1
      SS_PORT=$PORT
      SS_PASSWORD=$(new_ss_password) || return 1
      PROXY=ss
    fi
  else
    if has_reader; then
      reinstall=1
      require_free_port 80 caddy && require_free_port "$READER_PORT" reader || return 1
      if [[ $requested == vless ]]; then
        require_free_port "$VLESS_PORT" mihomo && require_free_port "$CADDY_TLS_PORT" caddy || return 1
      else
        require_free_port "$READER_PUBLIC_PORT" caddy || return 1
      fi
    else
      read_domain && read_port || return 1
      require_free_port "$PORT" && require_free_port 80 && require_free_port "$READER_PORT" || return 1
      READER_PUBLIC_PORT=$PORT
      READER_VERSION=${READER_INSTALL_VERSION:-latest}
      READER_VERSION=${READER_VERSION#v}
      if [[ $requested == vless ]]; then
        require_free_port "$CADDY_TLS_PORT" || return 1
        PROXY=vless
        VLESS_PORT=$PORT
        UUID=$(new_uuid) || return 1
      fi
    fi
  fi

  mkdir -p "$STATE_DIR" && [[ -O $STATE_DIR && ! -L $STATE_DIR ]] &&
    chmod 700 "$STATE_DIR" || return 1
  if (( initial || reinstall )); then install_deps || return 1; fi
  if (( reinstall )); then
    if [[ $requested != reader ]]; then check_saved_proxy || return 1; fi
    if [[ $requested != ss ]]; then edit_caddy_port check || return 1; fi
  fi
  if [[ $requested != ss ]]; then domain_check || return 1; fi
  if (( initial )); then disable_firewall; fi
  if (( initial || reinstall )); then configure_chrony || return 1; fi
  if [[ $requested == ss ]]; then
    apply_ingress ss install || return 1
  else
    # SS alone needs no Docker. Reuse a ready engine on a combined host.
    if ! docker info >/dev/null 2>&1 ||
       { ! docker compose version >/dev/null 2>&1 && ! command -v docker-compose >/dev/null; }; then
      install_docker || return 1
    fi
    deploy_reader "$READER_VERSION" "$requested" || return 1
    wait_for_cert || :
  fi
  print_ok "安装完成"
  load_info && show_info || return 1
  if [[ $requested != ss ]]; then
    echo "第一次打开点「注册」创建账号，第一个注册的账号就是管理员"
  fi
}

modify_credential() {
  local input
  if [[ $PROXY == ss ]]; then
    read -rp "请输入密码 [回车=随机生成]：" input || return 1
    input=$(echo "$input" | tr -d '[:space:]')
    if [[ -z $input ]]; then
      SS_PASSWORD=$(new_ss_password)
    elif [[ $SS_CIPHER == "$DEFAULT_SS_CIPHER" && $input =~ ^[A-Za-z0-9+/]{22}==$ ]] ||
         [[ $SS_CIPHER != "$DEFAULT_SS_CIPHER" && $input =~ ^[A-Za-z0-9+/]{43}=$ ]]; then
      SS_PASSWORD=$input
    else
      print_error "密码格式不正确，请使用与当前加密方式匹配的 base64 密钥"
      return 1
    fi
  else
    read -rp "请输入 UUID [回车=随机生成]：" input || return 1
    input=$(echo "$input" | tr -d '[:space:]')
    if [[ -z $input ]]; then
      UUID=$(new_uuid)
    elif [[ $input =~ ^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$ ]]; then
      UUID=$(echo "$input" | tr '[:upper:]' '[:lower:]')
    else
      print_error "UUID 格式不正确"
      return 1
    fi
  fi
  apply_ingress mihomo config && show_info
}

modify_port() {
  local component=$1 old_port default=443
  if [[ $component == ss ]]; then
    old_port=$SS_PORT
    default=$(random_ss_port) || return 1
  else
    old_port=$READER_PUBLIC_PORT
  fi
  read_port "$default" || return 1
  if [[ $PORT == "$old_port" ]]; then
    print_ok "端口没有变化"
    return 0
  fi
  require_free_port "$PORT" || return 1
  case $component in
    ss) SS_PORT=$PORT ;;
    vless) VLESS_PORT=$PORT; READER_PUBLIC_PORT=$PORT ;;
    reader) READER_PUBLIC_PORT=$PORT ;;
  esac
  apply_ingress "$component" config && show_info
}

service_state() {
  if systemctl is-active --quiet "$1"; then
    echo -e "${Green}运行中${Font}"
  elif systemctl list-unit-files "$1.service" >/dev/null 2>&1 && [[ -f /etc/systemd/system/$1.service || -f /lib/systemd/system/$1.service ]]; then
    echo -e "${Red}未运行${Font}"
  else
    echo -e "${Yellow}未安装${Font}"
  fi
}

container_state() {
  local state
  state=$(docker inspect -f '{{.State.Status}}' "$1" 2>/dev/null)
  case "$state" in
    running) echo -e "${Green}运行中${Font}" ;;
    "") echo -e "${Yellow}未安装${Font}" ;;
    *) echo -e "${Red}${state}${Font}" ;;
  esac
}

# 优先显示镜像版本标签，其次显示容器镜像引用里的标签。
container_image_version() {
  local image version
  image=$(docker inspect -f '{{.Config.Image}}' "$1" 2>/dev/null) || return 0
  version=$(docker inspect -f '{{index .Config.Labels "org.opencontainers.image.version"}}' "$1" 2>/dev/null)
  [[ $version == "<no value>" ]] && version=""
  echo "${version:-${image##*:}}"
}

reader_image_version() {
  container_image_version reader-next
}

# 不是本脚本装的镜像，把镜像名也显示出来
reader_version() {
  local image version
  image=$(docker inspect -f '{{.Config.Image}}' reader-next 2>/dev/null) || return 0
  version=$(reader_image_version)
  if [[ $image == "$READER_IMAGE:"* ]]; then
    echo "$version"
  else
    echo -e "$version  ${Yellow}（镜像是 $image，不是本脚本安装的）${Font}"
  fi
}

# 当前的 TCP 拥塞控制算法，并说明 BBR 有没有开
congestion_state() {
  local cc
  cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)
  case "$cc" in
    "") echo -e "${Yellow}未知${Font}" ;;
    bbr*) echo -e "${cc}  ${Green}已开启${Font}" ;;
    *) echo -e "${cc}  ${Yellow}未开启${Font}" ;;
  esac
}

show_status() {
  local webview docker_version docker_type
  if [[ -n $PROXY ]]; then
    echo -e "Mihomo：$(service_state mihomo) $(mihomo_current_version)"
  fi
  if has_reader; then
    echo -e "Caddy：$(service_state caddy) $(caddy_current_version)"
    docker_version=$(docker_current_version)
    if command -v docker >/dev/null 2>&1; then
      case "$(docker_package)" in
        docker-ce) docker_type="Docker 官方版" ;;
        docker.io) docker_type="$(docker_system_name) 系统版" ;;
        *) docker_type="安装来源未知" ;;
      esac
    fi
    echo -e "Docker：$(service_state docker) $docker_version${docker_type:+（$docker_type）}"
    echo -e "Reader：$(container_state reader-next) $(reader_version)"
    if webview=$(webview_container); then
      echo -e "WebView：$(container_state "$webview") $(container_image_version "$webview")"
    fi
  fi
  echo -e "时间同步：$(service_state chrony) $(time_sync_state)"
  echo -e "当前时间：$(now_time)"
  if has_reader; then
    if cert_exists; then
      echo -e "SSL 证书：${Green}已申请${Font} $DOMAIN"
    else
      echo -e "SSL 证书：${Red}未申请${Font} $DOMAIN"
    fi
  fi
  echo -e "Linux 内核：$(uname -r)"
  echo -e "拥塞控制：$(congestion_state)"
  echo
}

update_mihomo() {
  local version
  read -rp "请输入 Mihomo 版本号 [回车=最新版]：" version || return 1
  apply_ingress mihomo update "${version//[[:space:]]/}"
}

update_caddy() {
  local version
  read -rp "请输入 Caddy 版本号 [回车=最新版]：" version || return 1
  apply_ingress caddy update "${version//[[:space:]]/}"
}

update_reader() {
  local version old_image old_version new_version explicit=0
  read -rp "请输入 Reader 版本号 [回车=最新版]：" version || return 1
  version=$(echo "$version" | tr -d '[:space:]')
  if [[ -z $version ]]; then
    READER_VERSION=latest
  else
    explicit=1
    READER_VERSION=${version#v}
  fi
  old_image=$(docker inspect -f '{{.Image}}' reader-next 2>/dev/null)
  old_version=$(reader_image_version)
  deploy_reader "$READER_VERSION" save-info "$explicit" || return 1
  new_version=$(reader_image_version)
  if [[ -n $old_image && $(docker inspect -f '{{.Image}}' reader-next 2>/dev/null) == "$old_image" ]]; then
    if [[ $READER_VERSION == latest ]]; then
      print_ok "Reader 已是最新版 $new_version"
    else
      print_ok "Reader 已是 $new_version"
    fi
  elif [[ -n $old_version ]]; then
    print_ok "Reader 已从 $old_version 更新到 $new_version"
  else
    print_ok "Reader 已更新到 $new_version"
  fi
}

update_webview() (
  local webview lookup details old_ref="" old_id old_running old_version target ref image_id
  local reader_ref reader_id reader_running label first=0 reader_attempted=0
  local -a force=()
  local out failure="" restored=1 snapshot next workspace_token="" profile_changed=0
  if [[ ! -f $COMPOSE_FILE ]] || ! reader_owned; then
    print_error "未找到本项目的 Reader，请先通过菜单 1 或 3 安装"
    return 1
  fi
  details=$(docker inspect -f '{{.Config.Image}} {{.Image}} {{.State.Running}}' reader-next) || return 1
  read -r reader_ref reader_id reader_running <<<"$details"
  [[ $reader_ref == "$READER_IMAGE:$READER_VERSION" && -n $reader_id ]] || return 1
  label=$(docker image inspect -f '{{index .Config.Labels "io.reader-next.bundled-webview"}}' "$reader_id") || return 1
  if [[ $label != 1 ]]; then
    print_error "当前 Reader 镜像不支持 WebView，请先更新 Reader"
    return 1
  fi
  if ! docker info --format '{{json .SecurityOptions}}' | grep -q 'name=seccomp'; then
    print_error "当前 Docker 缺少 Chromium 所需的 seccomp 支持"
    return 1
  fi
  if webview=$(webview_container); then
    details=$(docker inspect -f '{{.Config.Image}} {{.Image}} {{.State.Running}}' "$webview") || return 1
    read -r old_ref old_id old_running <<<"$details"
    if [[ $old_ref != "$WEBVIEW_IMAGE:"* || -z $old_id ]]; then
      print_error "WebView 容器与本脚本的镜像不匹配"
      return 1
    fi
    old_version=$(container_image_version "$webview")
  else
    lookup=$?
    if [[ $lookup != 1 ]]; then
      print_error "无法唯一识别项目的 WebView 容器"
      return 1
    fi
    first=1
  fi

  read -rp "请输入 WebView 版本号 [回车=最新版]：" target || return 1
  target=${target//[[:space:]]/}
  if [[ -z $target ]]; then
    print_info "获取 WebView 最新版本"
    target=$(github_latest_tag "$WEBVIEW_REPO") || {
      print_error "无法访问 GitHub API，可以手动指定版本号"
      return 1
    }
  elif [[ $first == 0 ]]; then
    force+=(--force-recreate)
  fi
  target=${target#v}
  valid_image_tag "$target" || { print_error "WebView 版本无效：$target"; return 1; }
  ref="$WEBVIEW_IMAGE:$target"

  mkdir -p "$WEBVIEW_DIR" || return 1
  snapshot=$(mktemp -d "$STATE_DIR/.webview.XXXXXX") || return 1
  next=$(mktemp "$STATE_DIR/reader/.compose.XXXXXX") || { rmdir "$snapshot"; return 1; }
  restore_profile() {
    if [[ $profile_changed == 1 ]]; then
      if [[ -f $snapshot/profile ]]; then
        mv -fT "$snapshot/profile" "$PROFILE_FILE" || return 1
      else
        rm -f "$PROFILE_FILE" || return 1
      fi
      profile_changed=0
    fi
  }
  trap '
    rm -f "$next"
    if [[ -n $snapshot ]]; then
      restore_profile && rm -rf "$snapshot"
      if [[ $workspace_token == created ]]; then rm -f "$TOKEN_FILE"; fi
    fi
  ' EXIT
  cp -p "$COMPOSE_FILE" "$snapshot/compose" || return 1
  printf '%s\n' "$target" >"$snapshot/version" || return 1
  if [[ ! -f $PROFILE_FILE ]]; then
    template_file webview/webview-seccomp.json || return 1
    cp "$TEMPLATE_FILE" "$snapshot/new-profile" &&
      mv -fT "$snapshot/new-profile" "$PROFILE_FILE" || return 1
    profile_changed=1
  fi
  workspace_token=$(ensure_webview_workspace_token) || {
    print_error "无法生成或读取 WebView 工作区验证密钥"
    return 1
  }
  render_compose "$next" "$READER_VERSION" "$target" || return 1
  print_info "下载 WebView 镜像 $ref"
  if ! docker pull "$ref" ||
     ! image_id=$(docker image inspect -f '{{.Id}}' "$ref") || [[ -z $image_id ]]; then
    if [[ $ref == "$old_ref" ]]; then
      docker image tag "$old_id" "$old_ref" || print_error "WebView 镜像标签恢复失败"
    fi
    print_error "WebView 镜像拉取或检查失败：$ref"
    return 1
  fi
  if [[ $first == 0 && ${#force[@]} == 0 && $image_id == "$old_id" &&
        $profile_changed == 0 && $workspace_token == existing && -s $VERSION_FILE ]] &&
     reader_service_ready webview "$old_ref" "$image_id"; then
    print_ok "WebView 镜像没有变化"
    return 0
  fi
  if ! mv -fT "$next" "$COMPOSE_FILE"; then
    if [[ $ref == "$old_ref" ]]; then
      docker image tag "$old_id" "$old_ref" || print_error "WebView 镜像标签恢复失败"
    fi
    print_error "无法替换 WebView Compose 配置"
    return 1
  fi
  if ! out=$(compose up -d --no-deps "${force[@]}" webview 2>&1); then
    printf '%s\n' "$out" | tail -n 8 >&2
    failure="WebView 启动失败"
  elif ! reader_service_ready webview "$ref" "$image_id"; then
    failure="WebView $target 未通过健康检查"
  elif [[ $first == 1 || ( ${workspace_token} == created && -n ${reader_id:-} ) ]]; then
    # Reuse the actual installed Reader image even if its tag moved.
    if [[ $(docker image inspect -f '{{.Id}}' "$reader_ref" 2>/dev/null) != "$reader_id" ]] &&
       ! docker image tag "$reader_id" "$reader_ref"; then
      failure="无法保留当前 Reader 镜像"
    else
      reader_attempted=1
      if [[ $reader_running == false ]]; then
        restore_compose_service reader "$reader_ref" "$reader_id" "$reader_running" ||
          failure="Reader 验证配置无法同步"
      elif ! compose up -d --no-deps reader || ! reader_service_ready reader "$reader_ref" "$reader_id"; then
        failure="Reader 连接 WebView 后未能启动"
      fi
    fi
  fi
  if [[ -z $failure ]] && ! mv -fT "$snapshot/version" "$VERSION_FILE"; then
    failure="保存 WebView 版本失败"
  fi
  if [[ -n $failure ]]; then
    print_error "$failure"
    if [[ $first == 1 ]] && ! compose rm -f -s webview; then
      print_error "未能清理本次创建的 WebView 容器"
      restored=0
    fi
    if ! mv -fT "$snapshot/compose" "$COMPOSE_FILE"; then
      print_error "无法恢复 Compose 文件，原配置保存在 $snapshot/compose"
      snapshot=""
      workspace_token=""
      return 1
    fi
    restore_profile || restored=0
    if [[ $reader_attempted == 1 ]] && ! restore_compose_service reader "$reader_ref" "$reader_id" "$reader_running"; then
      restored=0
    fi
    if [[ $first == 0 ]] && ! restore_compose_service webview "$old_ref" "$old_id" "$old_running"; then
      restored=0
    fi
    if [[ $restored == 1 ]]; then
      print_ok "已恢复原部署"
    else
      print_error "原 Compose 配置已恢复，容器自动恢复未通过"
    fi
    return 1
  fi
  profile_changed=0
  workspace_token=""
  if [[ $first == 1 ]]; then
    print_ok "WebView $target 已安装"
  else
    print_ok "WebView 已从 $old_version 更新到 $target"
  fi
)

# 匹配完整 APT 版本或简写的引擎版本，并保留 APT 的 epoch 和发行版后缀。
docker_package_version() {
  local package=$1 requested=$2 source unused version upstream best=""
  source=$(apt-cache madison "$package") || return 1
  while IFS='|' read -r unused version unused; do
    version=${version//[[:space:]]/}
    [[ -n $version ]] || continue
    if [[ $version == "$requested" ]]; then
      echo "$version"
      return 0
    fi
    upstream=${version#*:}
    upstream=${upstream%%[-+~]*}
    if [[ $upstream == "$requested" ]] && { [[ -z $best ]] || dpkg --compare-versions "$version" gt "$best"; }; then
      best=$version
    fi
  done <<<"$source"
  [[ -n $best ]] && echo "$best"
}

docker_ready() {
  local i
  for ((i=0; i<30; i++)); do
    docker info >/dev/null 2>&1 && return 0
    sleep 1
  done
  return 1
}

snapshot_containers() {
  local ids id status
  ids=$(docker ps -aq --no-trunc) || return 1
  for id in $ids; do
    status=$(docker inspect -f '{{.State.Running}}' "$id") || return 1
    [[ $status == true || $status == false ]] || return 1
    printf '%s %s\n' "$id" "$status"
  done
}

restore_containers() {
  local manifest=$1 id prior current action failed=0
  docker_ready || { print_error "Docker 未就绪"; return 1; }
  while read -r id prior; do
    current=$(docker inspect -f '{{.State.Running}}' "$id") || current=""
    [[ $current != "$prior" ]] || continue
    if [[ $prior == true ]]; then action=start; else action=stop; fi
    if [[ -z $current ]] || ! docker "$action" "$id" >/dev/null ||
       [[ $(docker inspect -f '{{.State.Running}}' "$id") != "$prior" ]]; then
      print_error "容器 $id 未恢复到更新前的状态"
      failed=1
    fi
  done <"$manifest"
  return "$failed"
}

# ─── 更新 / 指定版本 Docker ───
update_docker() {
  local pkgs=() apt_options=(--only-upgrade --no-remove) p old new package source requested version installed
  if ! command -v docker >/dev/null 2>&1; then
    print_error "没有安装 Docker"
    return 1
  fi
  if ! package=$(docker_package); then
    print_error "Docker 不是用 apt 装的，脚本没法更新它"
    return 1
  fi
  case "$package" in
    docker-ce) source="Docker 官方源" ;;
    docker.io) source="$(docker_system_name) 软件源" ;;
  esac
  read -rp "请输入 Docker 版本号 [回车=${source}最新版]：" requested || return 1
  requested=${requested//[[:space:]]/}
  if [[ -n $requested ]]; then
    requested=${requested#v}
    if [[ ! $requested =~ ^[0-9][0-9A-Za-z.+:~-]*$ ]]; then
      print_error "Docker 版本无效：$requested"
      return 1
    fi
  fi

  apt_update || return 1
  if [[ -n $requested ]]; then
    if ! version=$(docker_package_version "$package" "$requested"); then
      print_error "${source}找不到 Docker 版本 $requested"
      return 1
    fi
    pkgs=("$package=$version")
    if [[ $package == docker-ce ]]; then
      if [[ $(dpkg-query -W -f='${db:Status-Status}' docker-ce-cli 2>/dev/null) != installed ]] ||
         [[ $(docker_package_version docker-ce-cli "$version") != "$version" ]]; then
        print_error "找不到已安装的 Docker CLI 或与 Docker $requested 匹配的软件包"
        return 1
      fi
      pkgs+=("docker-ce-cli=$version")
    fi
    local downgrade=0 reinstall=0
    for p in "${pkgs[@]}"; do
      installed=$(dpkg-query -W -f='${Version}' "${p%%=*}") || return 1
      if dpkg --compare-versions "$version" lt "$installed"; then downgrade=1; fi
      if [[ $version == "$installed" ]]; then reinstall=1; fi
    done
    if (( downgrade )); then apt_options+=(--allow-downgrades); fi
    if (( reinstall )); then apt_options+=(--reinstall); fi
  else
    for p in docker.io docker-compose-v2 docker-compose docker-ce docker-ce-cli containerd.io docker-compose-plugin; do
      [[ $(dpkg-query -W -f='${db:Status-Status}' "$p" 2>/dev/null) == installed ]] || continue
      installed=$(dpkg-query -W -f='${Version}' "$p") || return 1
      version=$(LC_ALL=C apt-cache policy "$p" | awk '$1=="Candidate:" {print $2}') || return 1
      [[ -n $version && $version != "(none)" ]] || { print_error "无法确定 $p 的候选版本"; return 1; }
      if dpkg --compare-versions "$version" gt "$installed"; then pkgs+=("$p=$version"); fi
    done
    if (( ! ${#pkgs[@]} )); then
      print_ok "Docker 已是${source}里的最新版 $(docker_current_version)"
      return 0
    fi
  fi

  old=$(docker_current_version)
  local manifest failed=0
  local args=(-o DPkg::Lock::Timeout=300 -o Dpkg::Options::=--force-confold
    -y -qq install "${apt_options[@]}" "${pkgs[@]}")
  DEBIAN_FRONTEND=noninteractive apt-get -s "${args[@]}" >/dev/null ||
    { print_error "Docker 软件包不可用或依赖不兼容"; return 1; }
  manifest=$(mktemp "$STATE_DIR/.docker-previous.XXXXXX") || return 1
  if ! systemctl is-active --quiet docker || ! docker info >/dev/null 2>&1 ||
     ! snapshot_containers >"$manifest"; then
    rm -f "$manifest"
    print_error "无法确认 Docker 和容器状态，未更新"
    return 1
  fi
  print_info "更新 Docker（${pkgs[*]}）"
  if ! DEBIAN_FRONTEND=noninteractive apt-get "${args[@]}" >/dev/null; then
    print_error "Docker 更新失败"
    failed=1
  fi
  for p in "${pkgs[@]}"; do
    if [[ $(dpkg-query -W -f='${Version}' "${p%%=*}") != "${p#*=}" ||
          $(dpkg-query -W -f='${db:Status-Status}' "${p%%=*}") != installed ]]; then
      print_error "未安装预期的软件包 $p"
      failed=1
    fi
  done
  if ! systemctl is-active --quiet docker; then systemctl start docker || failed=1; fi
  restore_containers "$manifest" || failed=1
  if (( failed )); then
    print_error "请检查软件包和服务，更新前的容器状态保存在 $manifest"
    return 1
  fi
  rm -f "$manifest"
  new=$(docker_current_version)
  print_ok "Docker $new 运行中（更新前 $old）"
}

# ─── 重新申请证书 ───
reissue_cert() {
  systemctl stop caddy
  rm -rf "$CADDY_DATA"/certificates/*/"$DOMAIN"
  systemctl start caddy
  wait_for_cert
}

# ─── 7. 更新 Linux 内核 ───
# 已安装的具体版本内核包里，除了新内核和正在运行的内核，其余都删掉
kernel_packages_to_remove() {
  local new_ver=$1 running=$2 pkg ver
  dpkg-query -W -f='${binary:Package} ${db:Status-Abbrev}\n' 'linux-image-[0-9]*' 2>/dev/null |
    awk '$2 ~ /^ii/ {print $1}' |
    while read -r pkg; do
      ver=${pkg#linux-image-}
      [[ $ver == "$new_ver" || $ver == "$running" ]] && continue
      echo "$pkg"
      if dpkg-query -W -f='${db:Status-Abbrev}' "linux-headers-$ver" 2>/dev/null | grep -q '^ii'; then
        echo "linux-headers-$ver"
      fi
    done
}

backports_enabled() {
  grep -rhs -- "${OS_CODENAME}-backports" "$APT_SOURCES_LIST" "$APT_SOURCES_DIR" |
    grep -qv '^[[:space:]]*#'
}

update_kernel() {
  local choice flavor meta other_meta new_pkg new_ver running yn
  local -a remove
  if [[ $OS_ID != debian ]]; then
    print_error "更新 Linux 内核仅支持 Debian"
    return 1
  fi
  echo "1. 安装最新完整内核"
  echo "2. 安装最新云内核"
  read -rp "请选择 [1]：" choice
  case "${choice:-1}" in
    1)
      flavor=$ARCH
      other_meta=linux-image-cloud-$ARCH
      ;;
    2)
      flavor=cloud-$ARCH
      other_meta=linux-image-$ARCH
      ;;
    *)
      print_error "请输入正确的数字"
      return 1
      ;;
  esac
  meta=linux-image-$flavor

  use_archive_sources || return 1
  if ! backports_enabled; then
    echo "deb https://deb.debian.org/debian ${OS_CODENAME}-backports main" >"$APT_SOURCES_DIR/backports.list"
    print_ok "已添加 ${OS_CODENAME}-backports 源"
  fi
  print_info "安装 $meta（${OS_CODENAME}-backports）"
  apt_update || return 1
  DEBIAN_FRONTEND=noninteractive apt-get -y -t "${OS_CODENAME}-backports" install "$meta"
  judge "安装内核"

  # 先确认新内核真的装好了，才删旧内核
  new_pkg=$(dpkg-query -W -f='${Depends}' "$meta" 2>/dev/null | grep -oE 'linux-image-[0-9][^ ,|]*' | head -n1)
  new_ver=${new_pkg#linux-image-}
  if [[ -z $new_ver || ! -f /boot/vmlinuz-$new_ver || ! -f /boot/initrd.img-$new_ver ]]; then
    print_error "没有找到新内核文件，已停止，不会删除任何内核"
    return 1
  fi

  running=$(uname -r)
  mapfile -t remove < <(kernel_packages_to_remove "$new_ver" "$running")
  if dpkg-query -W -f='${db:Status-Abbrev}' "$other_meta" 2>/dev/null | grep -q '^ii'; then
    remove+=("$other_meta")
  fi
  if [[ ${#remove[@]} -gt 0 ]]; then
    print_info "卸载旧内核：${remove[*]}"
    DEBIAN_FRONTEND=noninteractive apt-get -y purge "${remove[@]}"
  fi
  if [[ ! -f /boot/vmlinuz-$new_ver ]]; then
    print_error "新内核文件不见了，千万别重启！"
    return 1
  fi
  command -v update-grub >/dev/null 2>&1 && update-grub >/dev/null 2>&1

  print_ok "新内核：$new_ver（当前运行：$running）"
  if [[ $running == "$new_ver" ]]; then
    print_ok "已经在使用最新内核"
    return 0
  fi
  print_warn "重启后才会使用新内核；重启后再运行一次「更新 Linux 内核」会清理现在这个旧内核"
  read -rp "是否现在重启？[Y/n]：" yn
  if [[ -z $yn || $yn == [Yy] ]]; then
    print_info "正在重启"
    reboot
  fi
}

# ─── 8. BBR ───
install_bbr() {
  local dir
  dir=$(mktemp -d)
  if ! wget -q --connect-timeout=5 --timeout=30 -O "$dir/tcp.sh" "$BBR_SCRIPT_URL"; then
    rm -rf "$dir"
    print_error "BBR 脚本下载失败：$BBR_SCRIPT_URL"
    return 1
  fi
  chmod +x "$dir/tcp.sh"
  (cd "$dir" && bash ./tcp.sh)
  rm -rf "$dir"
}

# ─── 9. 升级脚本 ───
# $1 比 $2 新时返回成功
version_gt() {
  [[ $1 != "$2" && $(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n1) == "$1" ]]
}

update_script() {
  local self tmp latest
  if [[ -e $SCRIPT_DIR/.git ]]; then
    print_warn "这是克隆下来的仓库，请在 $SCRIPT_DIR 里用 git pull 更新"
    return 0
  fi
  self=$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")
  if [[ ! -f $self ]]; then
    print_error "找不到脚本文件，请重新下载：wget -N $REPO_RAW/install.sh"
    return 1
  fi
  print_info "检查最新版本"
  # 下载到同一目录再改名替换，正在运行的脚本不受影响
  tmp=$(mktemp "$SCRIPT_DIR/.install.sh.XXXXXX") || return 1
  if ! wget -q --timeout=15 --tries=2 -O "$tmp" "$REPO_RAW/install.sh"; then
    rm -f "$tmp"
    print_error "下载失败，请检查网络"
    return 1
  fi
  latest=$(sed -n 's/^SCRIPT_VERSION="\([^"]*\)".*/\1/p' "$tmp" | head -n1)
  if [[ -z $latest ]] || ! bash -n "$tmp" 2>/dev/null; then
    rm -f "$tmp"
    print_error "下载的脚本不完整，请稍后再试"
    return 1
  fi
  if ! version_gt "$latest" "$SCRIPT_VERSION"; then
    rm -f "$tmp"
    print_ok "已是最新版本 $SCRIPT_VERSION"
    return 0
  fi
  chmod 755 "$tmp"
  mv -f "$tmp" "$self"
  print_ok "已从 $SCRIPT_VERSION 升级到 $latest"
  sleep 1
  exec bash "$self"
}

# Keep the parser and local verifier in the downloadable script. Only file paths
# and the operation cross argv. The YAML and the record are never shell input.
connection_data() {
  python3 -IB - "$1" "$INFO_FILE" "$MIHOMO_CONF" "$CADDY_CONF" "$MIHOMO_BIN" \
    "$CADDY_TLS_PORT" "$READER_PORT" "$DEFAULT_SS_CIPHER" <<'PYTHON'
import base64
import http.client
import struct
import json
import os
import re
import socket
import stat
import subprocess as sp
import sys
import tempfile
import time
from contextlib import ExitStack
from pathlib import Path

import yaml
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat

_, action, record, config, caddy, binary, fallback, reader, default_cipher = sys.argv
record, config, caddy = map(Path, (record, config, caddy))


def require(ok):
    if not ok:
        raise ValueError("unverified settings")


def read(path):
    fd = os.open(str(path), os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as f:
        require(stat.S_ISREG(os.fstat(fd).st_mode))
        data = f.read(1024 * 1024 + 1)
        require(0 < len(data) <= 1024 * 1024)
        return data


def fields(raw):
    result = {}
    for line in raw.decode().splitlines():
        key, value = line.split("=", 1)
        require(re.fullmatch("[A-Z_]+", key) and key not in result)
        result[key] = value
    return result


# Only descend into the managed listener. Do not expand a routing alias graph.
def mapping(node):
    require(isinstance(node, yaml.MappingNode))
    result = {}
    for key, value in node.value:
        require(isinstance(key, yaml.ScalarNode) and key.value not in result and key.value != "<<")
        result[key.value] = value
    return result


def parse(text, saved):
    tree = yaml.compose(text, Loader=yaml.SafeLoader)
    listeners = mapping(tree)["listeners"]
    require(isinstance(listeners, yaml.SequenceNode))
    for event in yaml.parse(text, Loader=yaml.SafeLoader):
        require(not getattr(event, "tag", None))
        if getattr(event, "anchor", None):
            # Reject aliases in either direction across the edit boundary.
            require(not listeners.start_mark.index <= event.start_mark.index < listeners.end_mark.index)

    def unpack(node):
        if isinstance(node, yaml.ScalarNode):
            return node.value
        if isinstance(node, yaml.SequenceNode):
            return [unpack(child) for child in node.value]
        return {k: unpack(v) for k, v in mapping(node).items()}

    name = "ss-in" if saved["PROXY"] == "ss" else "vless-reality-in"
    matches = []
    for node in listeners.value:
        entry = mapping(node)
        require(isinstance(entry["name"], yaml.ScalarNode) and "port" in entry)
        if entry["name"].value == name:
            matches.append(node)
    item = one(matches)
    return item, unpack(item)


def one(items):
    require(isinstance(items, list) and len(items) == 1)
    return items[0]


def public_key(private):
    require(re.fullmatch(r"[\w-]{43}", private, re.ASCII))
    secret = base64.urlsafe_b64decode(private + "=")
    require(base64.urlsafe_b64encode(secret).decode().rstrip("=") == private)
    key = X25519PrivateKey.from_private_bytes(secret).public_key()
    return base64.urlsafe_b64encode(key.public_bytes(Encoding.Raw, PublicFormat.Raw)).decode().rstrip("=")


def connection(item, saved):
    port = item["port"]
    require(re.fullmatch("[1-9][0-9]{0,4}", port) and int(port) <= 65535)
    require(port not in ("80", reader, fallback) and item["listen"] == "0.0.0.0")
    common = {"name", "type", "listen", "port"}
    if saved["PROXY"] == "ss":
        require(set(item) == common | {"cipher", "password", "udp"})
        require(item["name"] == "ss-in" and item["type"] == "shadowsocks")
        require(port != saved.get("READER_PUBLIC_PORT"))
        cipher, password, udp = item["cipher"], item["password"], item["udp"].lower()
        require(udp in ("true", "false"))
        sizes = {default_cipher: 16, "2022-blake3-aes-256-gcm": 32,
                 "2022-blake3-chacha20-poly1305": 32}
        key = base64.b64decode(password, validate=True)
        require(len(key) == sizes[cipher] and base64.b64encode(key).decode() == password)
        return dict(SS_PORT=port, SS_CIPHER=cipher, SS_PASSWORD=password, SS_UDP=udp)

    require(saved["PROXY"] == "vless" and item["type"] == "vless")
    require(set(item) == common | {"users", "reality-config"})
    require(item["name"] == "vless-reality-in")
    user = one(item["users"])
    require(set(user) <= {"uuid", "flow"})
    uuid, flow = user["uuid"], user.get("flow", "")
    require(re.fullmatch("[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", uuid))
    require(flow in ("", "xtls-rprx-vision"))
    reality = item["reality-config"]
    require(set(reality) - {"proxy"} == {"dest", "private-key", "short-id", "server-names"})
    require(reality["dest"] == "127.0.0.1:" + fallback)
    sid, sni = one(reality["short-id"]), one(reality["server-names"])
    require(re.fullmatch("([0-9a-fA-F]{2}){0,8}", sid))
    require(len(sni) <= 253 and re.fullmatch(
        r"([A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}", sni))
    private = reality["private-key"]
    return dict(VLESS_PORT=port, READER_PUBLIC_PORT=port, UUID=uuid, PRIVATE_KEY=private,
                PUBLIC_KEY=public_key(private), VLESS_FLOW=flow, VLESS_SNI=sni, SHORT_ID=sid)


def local_fallback(text, item):
    # Reality dials the TLS fallback through Mihomo's inner tunnel before
    # accepting VLESS. Never probe if that connection may use a user proxy.
    proxy = item["reality-config"].get("proxy")
    if proxy:
        return proxy == "DIRECT"
    root = mapping(yaml.compose(text, Loader=yaml.SafeLoader))
    if "mode" in root and root["mode"].value != "rule":
        return root["mode"].value == "direct"
    rules = root["rules"].value
    if not rules:
        return False
    first = [x.strip() for x in rules[0].value.split(",")]
    return (first == ["MATCH", "DIRECT"] or
            (first[:1] == ["IP-CIDR"] and first[1] in ("127.0.0.0/8", "127.0.0.1/32")
             and first[2:] in (["DIRECT"], ["DIRECT", "no-resolve"])) or
            first == ["DST-PORT", fallback, "DIRECT"])


def redirect_matches(saved, port):
    data = read(caddy)
    servers = json.loads(data)["apps"]["http"]["servers"]
    require(servers["reader"]["listen"] == ["127.0.0.1:" + fallback])
    require(one(one(servers["reader"]["routes"][0]["match"])["host"]) == saved["DOMAIN"])
    redirect = one(one(servers["redirect"]["routes"])["handle"])
    suffix = "" if port == "443" else ":" + port
    require(redirect["headers"]["Location"] == ["https://{http.request.host}" + suffix + "{http.request.uri}"])
    return data

def run(*cmd, timeout=5):
    return sp.check_output(cmd, stderr=sp.DEVNULL, stdin=sp.DEVNULL, timeout=timeout)


def service_pid():
    run("systemctl", "is-active", "--quiet", "mihomo")
    pid = int(run("systemctl", "show", "-p", "MainPID", "--value", "mihomo"))
    require(pid > 1)
    return pid


def owns(pid, port, udp):
    for protocol, expected in (("-t", True), ("-u", udp)):
        rows = run("ss", "-Hlnp", protocol, "sport = :" + port, timeout=2).decode().splitlines()
        if bool(rows) != expected:
            return False
        for row in rows:
            if set(re.findall(r"pid=(\d+)", row)) != {str(pid)}:
                return False
            if row.split()[3] not in ("*:" + port, "0.0.0.0:" + port, "[::]:" + port):
                return False
    return True


def test_socket(stack, protocol):
    sock = stack.enter_context(socket.socket(socket.AF_INET, protocol))
    sock.bind(("127.0.0.1", 0))
    sock.settimeout(1.5)
    return sock


def endpoint(sock):
    return "127.0.0.1:" + str(sock.getsockname()[1])


def local_probe(settings):
    # A separate client must actually deliver a fresh nonce through the listener.
    proxy = dict(name="verify", server="127.0.0.1", udp=True)
    if "SS_PORT" in settings:
        proxy.update(type="ss", port=int(settings["SS_PORT"]), cipher=settings["SS_CIPHER"],
                     password=settings["SS_PASSWORD"])
    else:
        proxy.update(type="vless", port=int(settings["VLESS_PORT"]), uuid=settings["UUID"],
                     flow=settings["VLESS_FLOW"], tls=True, servername=settings["VLESS_SNI"])
        proxy["client-fingerprint"] = "chrome"
        proxy["reality-opts"] = {"public-key": settings["PUBLIC_KEY"], "short-id": settings["SHORT_ID"]}

    with tempfile.TemporaryDirectory(dir=str(record.parent)) as directory, ExitStack() as stack:
        # The sing inbound handles its reserved mux destination after
        # authentication and before routing. A Yamux PING opens no streams.
        local = test_socket(stack, socket.SOCK_STREAM)
        tunnels = [dict(network=["tcp"], address=endpoint(local),
                        target="sp.mux.sing-box.arpa:444", proxy="verify")]
        client_config = {"log-level": "silent", "mode": "rule", "proxies": [proxy], "tunnels": tunnels}
        udp = settings.get("SS_UDP") == "true"
        if udp:
            # The live SS listener shares one key across TCP/UDP. Check its
            # UDP owner separately. Exercise UDP payloads only on a private
            # loopback copy, since a live datagram would enter user routing.
            sink = test_socket(stack, socket.SOCK_DGRAM)
            relay = test_socket(stack, socket.SOCK_DGRAM)
            test = test_socket(stack, socket.SOCK_DGRAM)
            test_port = test.getsockname()[1]
            require(test_port != proxy["port"])
            client_config["listeners"] = [dict(type="shadowsocks", name="local-ss",
                listen="127.0.0.1", port=test_port, udp=True, cipher=proxy["cipher"],
                password=proxy["password"])]
            client_config["rules"] = ["MATCH,DIRECT"]
            client_config["proxies"].append(dict(proxy, name="private", port=test_port))
            tunnels.append(dict(network=["udp"], address=endpoint(relay), target=endpoint(sink), proxy="private"))
            test.close()
            relay.close()
        (Path(directory) / "config.yaml").write_text(json.dumps(client_config))
        address = local.getsockname()
        local.close()
        client = sp.Popen([binary, "-d", directory], stdin=sp.DEVNULL,
                          stdout=sp.DEVNULL, stderr=sp.DEVNULL)
        try:
            for _ in range(30):
                require(client.poll() is None)
                try:
                    stream = stack.enter_context(socket.create_connection(address, timeout=1.5))
                    break
                except ConnectionRefusedError:
                    time.sleep(0.05)
            else:
                return False
            nonce = os.urandom(4)
            # sing-mux version 0, protocol 1, Yamux v0 PING/SYN on stream 0.
            stream.sendall(b"\x00\x01\x00\x02\x00\x01" + bytes(4) + nonce)
            expected = b"\x00\x02\x00\x02" + bytes(4) + nonce
            require(stream.recv(12, socket.MSG_WAITALL) == expected)
            if udp:
                nonce = os.urandom(32)
                source = test_socket(stack, socket.SOCK_DGRAM)
                source.sendto(nonce, ("127.0.0.1", int(tunnels[1]["address"].split(":")[1])))
                data, remote = sink.recvfrom(64)
                require(data == nonce)
                sink.sendto(data, remote)
                require(source.recv(64) == nonce)
            return client.poll() is None
        finally:
            client.kill()
            client.wait(timeout=2)


def active_rules(sock_path, pid):
    # Never follow an HTTP redirect, send credentials or dial a TCP endpoint.
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as conn:
        conn.settimeout(1)
        conn.connect(str(sock_path))
        peer, uid, _ = struct.unpack("3i", conn.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12))
        require(peer == pid and uid == 0)
        conn.sendall(b"GET /rules HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")
        with http.client.HTTPResponse(conn) as response:
            response.begin()
            require(response.status == 200)
            return json.loads(response.read(16 * 1024 * 1024))["rules"]


def policy_matches(wanted, active):
    if len(wanted) != len(active):
        return False
    for rule, current in zip(wanted, active):
        # Read the adapter from the end, past nested logical predicates.
        parts = [part.strip() for part in rule.split(",")]
        while len(parts) > 3 and parts[-1] in ("no-resolve", "src"):
            parts.pop()
        if not parts or current.get("proxy") != parts[-1]:
            return False
        kind = rule.split(",", 1)[0].strip().upper().replace("-", "")
        if kind in ("MATCH", "DOMAIN", "DOMAINKEYWORD", "DOMAINSUFFIX", "RULESET"):
            if current["type"].upper() != kind:
                return False
            if kind != "MATCH" and current["payload"].lower() != parts[1].lower():
                return False
    return True


def listener_sockets(pid):
    # Legacy installations lack the private control socket. A newly bound
    # service socket can still prove that a changed listener was installed.
    rows = run("ss", "-Hlnpte", timeout=2).decode().splitlines()
    return {m.group(1) for row in rows if "pid=%d," % pid in row
            for m in [re.search(r"\bino:(\d+)", row)] if m}


def reload_service(pid, text, port, changed):
    root = mapping(yaml.compose(text, Loader=yaml.SafeLoader))
    controller = root.get("external-controller-unix")
    path = record.parent / "mihomo.sock"
    private = controller is not None and controller.value == str(path)
    with ExitStack() as stack:
        if private:
            parent = path.parent.stat()
            require(parent.st_uid == 0 and not parent.st_mode & 0o077 and not path.parent.is_symlink())
            expected = [rule.value for rule in root["rules"].value] if "rules" in root else []
            previous = None
            try:
                # Pin the old inode to exclude name reuse during the reload.
                fd = os.open(str(path), os.O_PATH | os.O_NOFOLLOW)
            except FileNotFoundError:
                pass
            else:
                stack.callback(os.close, fd)
                previous = os.fstat(fd)
                require(stat.S_ISSOCK(previous.st_mode))
        else:
            previous = listener_sockets(pid)

        run("systemctl", "reload", "mihomo", timeout=10)
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline:
            require(service_pid() == pid)
            try:
                if private:
                    # Mihomo rebinds the API after parsing, before dispatching
                    # rules. Wait for both a new generation and its live table.
                    now = path.lstat()
                    if (stat.S_ISSOCK(now.st_mode) and
                            (previous is None or not os.path.samestat(previous, now)) and
                            policy_matches(expected, active_rules(path, pid)) and
                            os.path.samestat(now, path.lstat())):
                        return
                elif changed:
                    rows = run("ss", "-Hlnpte", "sport = :" + port, timeout=2).decode()
                    inode = re.search(r"\bino:(\d+)", rows)
                    if inode and inode.group(1) not in previous and "pid=%d," % pid in rows:
                        return
                else:
                    break
            except (OSError, http.client.HTTPException, ValueError):
                pass
            time.sleep(0.2)
    raise ValueError("unconfirmed reload")


def verify(pid, changes):
    port = changes.get("SS_PORT") or changes["VLESS_PORT"]
    udp = changes.get("SS_UDP") == "true"
    deadline = time.monotonic() + 12
    while time.monotonic() < deadline:
        require(service_pid() == pid)
        try:
            if owns(pid, port, udp) and local_probe(changes):
                require(service_pid() == pid and owns(pid, port, udp))
                return
        except (OSError, ValueError):
            pass
        time.sleep(0.25)
    raise TimeoutError()

def replace(path, data, check):
    # Keep the old inode until the replacement has been read back successfully.
    with tempfile.TemporaryDirectory(dir=str(path.parent)) as directory:
        tmp, old = Path(directory) / "new", Path(directory) / "old"
        with tmp.open("xb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.link(str(path), str(old))
        check()
        os.replace(str(tmp), str(path))
        try:
            require(read(path) == data and stat.S_IMODE(path.stat().st_mode) == 0o600)
        except Exception:
            os.replace(str(old), str(path))
            raise


def patch(tree, text, settings):
    # Management may change only the requested scalars in a synced file.
    # Slice by parser offsets so comments, spelling and unrelated fields survive.
    port, credential = os.fdopen(3).read().splitlines()
    nodes = mapping(tree)
    if "SS_PORT" in settings:
        pkey, ckey, target = "SS_PORT", "SS_PASSWORD", nodes["password"]
    else:
        user = one(nodes["users"].value)
        pkey, ckey = "VLESS_PORT", "UUID"
        target = dict((k.value, v) for k, v in user.value)["uuid"]
    edits = []
    if port != settings[pkey]:
        edits.append((nodes["port"], port))
    if credential != settings[ckey]:
        edits.append((target, credential))
    for node, value in sorted(edits, key=lambda e: e[0].start_mark.index, reverse=True):
        start, end = node.start_mark.index, node.end_mark.index
        if node.style in ("|", ">"):
            # A block's span includes its header and trailing line breaks.
            # These validated fields are single tokens. Edit only the token.
            body = text.index("\n", start, end) + 1
            start = text.index(node.value, body, end)
            end = start + len(node.value)
        elif node is target or node.style:
            value = json.dumps(value)
        text = text[:start] + value + text[end:]

    expected = dict(settings)
    expected[pkey], expected[ckey] = port, credential
    if pkey == "VLESS_PORT":
        expected["READER_PUBLIC_PORT"] = port
    return text.encode(), expected


def main():
    os.umask(0o077)
    original, contents = read(record), read(config)
    saved = fields(original)
    stored = saved.copy()
    saved.setdefault("SS_CIPHER", default_cipher)
    saved.setdefault("SS_UDP", "true")
    saved.setdefault("VLESS_FLOW", "xtls-rprx-vision")
    saved["VLESS_SNI"] = saved.get("VLESS_SNI") or saved.get("DOMAIN", "")
    saved.setdefault("SHORT_ID", "")
    text = contents.decode()
    tree, doc = parse(text, saved)
    changes = connection(doc, saved)
    redirect = None

    def unchanged():
        require(read(record) == original and read(config) == contents)
        if redirect is not None:
            require(read(caddy) == redirect)

    if action in ("compare", "patch"):
        require(all(saved.get(k) == v for k, v in changes.items()))
        if action == "patch":
            edited, expected = patch(tree, text, changes)
            require(connection(parse(edited.decode(), saved)[1], saved) == expected)
            if contents != edited:
                replace(config, edited, unchanged)
        return

    require(action == "sync")
    if "VLESS_PORT" in changes:
        require(local_fallback(text, doc))
        redirect = redirect_matches(saved, changes["VLESS_PORT"])
    pid = service_pid()
    port_key = "SS_PORT" if "SS_PORT" in changes else "VLESS_PORT"
    port = changes[port_key]
    if saved[port_key] != port and run("ss", "-Hlntu", "sport = :" + port).strip():
        # An earlier reload can have succeeded before persistence failed.
        # Accept only this service's complete listener set, then verify again
        # after reload, including an actual exchange with the edited credentials.
        require(owns(pid, port, changes.get("SS_UDP") == "true"))
    run(binary, "-t", "-d", str(config.parent), timeout=15)
    unchanged()
    require(pid == service_pid())
    reload_service(pid, text, port, any(saved.get(k) != v for k, v in changes.items()))
    unchanged()
    verify(pid, changes)
    stored.update(changes)
    data = "".join(k + "=" + v + "\n" for k, v in stored.items()).encode()
    replace(record, data, unchanged)


if __name__ == "__main__":
    main()
PYTHON
}

sync_connection() {
  echo "正在同步最新信息……"
  if connection_data sync >/dev/null 2>&1 && load_info >/dev/null 2>&1; then
    echo -e "${Green}同步成功${Font}"
  else
    echo -e "${Red}同步失败${Font}"
  fi
}

connection_menu() {
  local selection connection_ip=""
  if [[ $PROXY == ss ]]; then connection_ip=$(get_public_ip 4 || get_public_ip 6 || :); fi
  while :; do
    echo "—————— 查看 Connection ——————"
    deployment_line
    echo
    if [[ -n $PROXY ]] && ! connection_data compare >/dev/null 2>&1; then
      echo -e "${Yellow}[提示] 配置已变更，请同步。${Font}"
      echo "以下为上次保存的信息"
      echo
    fi
    show_info sections
    echo
    echo "—————— 操作 ——————"
    if [[ -n $PROXY ]]; then echo -e "${Green}1.${Font}  同步最新信息"; fi
    echo -e "${Green}0.${Font}  返回主菜单"
    echo
    read -rp "请输入数字：" selection || return 0
    case $selection in
      0) back=1; return 0 ;;
      1) if [[ -n $PROXY ]]; then sync_connection; continue; fi ;;
    esac
    print_error "请输入正确的数字"
  done
}

# ─── 菜单 ───
show_menu() {
  local kernel='更新 Linux 内核'
  [[ $OS_ID == debian ]] || kernel+='（仅 Debian）'
  echo -e "   Mihomo Next 一键安装脚本 ${Red}[${SCRIPT_VERSION}]${Font}"
  echo "   https://github.com/1432433gg/mihomo-next"
  echo
  deployment_line "   "
  echo
  echo "—————— 安装 ——————"
  echo -e "${Green}1.${Font}  安装（Mihomo + VLESS Reality + Caddy + Reader）"
  echo -e "${Green}2.${Font}  安装（Mihomo + Shadowsocks 2022）"
  echo -e "${Green}3.${Font}  安装（Caddy + Reader）"
  echo "—————— 管理 ——————"
  echo -e "${Green}4.${Font}  管理 Deployment"
  echo -e "${Green}5.${Font}  查看 Deployment"
  echo -e "${Green}6.${Font}  查看 Connection"
  echo "—————— 系统 ——————"
  echo -e "${Green}7.${Font}  $kernel"
  echo -e "${Green}8.${Font}  安装 BBR 加速"
  echo "—————— 脚本 ——————"
  echo -e "${Green}9.${Font}  升级脚本"
  echo -e "${Green}0.${Font}  退出脚本"
  echo
}

management_menu() {
  local selection
  local -a actions=()
  add_action() {
    actions+=("$1")
    echo -e "${Green}${#actions[@]}.${Font}  $2"
  }
  deployment_line
  echo "—————— 管理 Deployment ——————"
  if [[ $PROXY == vless ]]; then
    add_action modify_credential '修改 UUID'
    add_action vless "修改端口（当前 $VLESS_PORT，VLESS 和 Reader 共用）"
  elif [[ $PROXY == ss ]]; then
    add_action modify_credential '修改 SS 密码'
    add_action ss "修改 SS 端口（当前 $SS_PORT）"
  fi
  if has_reader; then
    if [[ $PROXY != vless ]]; then add_action reader "修改 Reader 端口（当前 $READER_PUBLIC_PORT）"; fi
    add_action reissue_cert '重新申请 SSL 证书'
  fi
  if [[ -n $PROXY ]]; then add_action update_mihomo '更新 / 指定版本 Mihomo'; fi
  if has_reader; then
    add_action update_caddy '更新 / 指定版本 Caddy'
    add_action update_docker '更新 / 指定版本 Docker'
    add_action update_reader '更新 / 指定版本 Reader'
    add_action update_webview '安装 / 更新 / 指定版本 WebView'
  fi
  echo -e "${Green}0.${Font}  返回主菜单"
  while :; do
    read -rp "请输入数字：" selection || return 0
    if [[ $selection == 0 ]]; then back=1; return 0; fi
    if [[ $selection =~ ^[1-9]$ ]] && (( selection <= ${#actions[@]} )); then break; fi
    print_error "请输入正确的数字"
  done
  local action=${actions[selection-1]}
  case $action in
    vless|reader|ss) modify_port "$action" ;;
    *) "$action" ;;
  esac
}

menu() (
  local choice back=0
  is_root
  detect_system
  # Serialize against other installer invocations without creating a lock file.
  exec 9<"${STATE_DIR%/*}" || return 1
  flock -x 9 || return 1
  load_info || { print_error "安装记录无效，请检查 $INFO_FILE"; return 1; }
  while :; do
    show_menu
    read -rp "请输入数字：" choice || return 0
    if [[ $choice =~ ^[1-6]$ && -e $STATE_DIR/info.conf ]]; then
      print_error "这是旧版本的安装，请重装系统后再使用 1.2.2"
      return 1
    fi
    case $choice in
      0) return 0 ;;
      9) exec 9<&-; update_script; return $? ;;
      4|5|6)
        if [[ ! -f $INFO_FILE ]]; then
          echo "请先通过菜单 1、2 或 3 完成安装"
          return 0
        fi ;;
      1|2|3|7|8) ;;
      *) print_error "请输入正确的数字"; continue ;;
    esac
    if [[ $choice == 5 ]]; then
      echo "—————— 查看 Deployment ——————"
      deployment_line
      show_status
      return $?
    fi
    if [[ $choice == 6 ]]; then
      back=0
      connection_menu || return 1
      if (( back )); then continue; fi
      return 0
    fi
    if [[ -z $TEMPLATE_DIR ]]; then
      TEMPLATE_DIR=$(mktemp -d) || return 1
      trap 'rm -rf -- "$TEMPLATE_DIR"' EXIT
    fi
    case $choice in
      1) install_deployment vless ;;
      2) install_deployment ss ;;
      3) install_deployment reader ;;
      4)
        back=0
        management_menu || return 1
        if (( back )); then continue; fi
        return 0 ;;
      7) update_kernel ;;
      8) install_bbr ;;
    esac
    return $?
  done
)

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  menu "$@"
fi
