# Sourced by deployment-ownership.sh. Each launch uses default shell options.
# Scope injected commands to one invocation and leave the state tree untouched
# between failure and retry. Never print records, environment files or keys.
fault_save() (
  local fault=$1
  mktemp() {
    if [[ $fault == mktemp && $1 == "$STATE_DIR/.deployment.XXXXXX" ]]; then
      echo fault-mktemp >>"$calls"
      return 1
    fi
    command mktemp "$@"
  }
  printf() {
    if [[ $fault == write && ${FUNCNAME[1]} == save_info && ${2:-} == SS_PORT ]]; then
      echo fault-write >>"$calls"
      return 1
    fi
    builtin printf "$@"
  }
  chmod() {
    if [[ $fault == chmod && $1 == 600 && $2 == "$STATE_DIR"/.deployment.* ]]; then
      echo fault-chmod >>"$calls"
      return 1
    fi
    command chmod "$@"
  }
  mv() {
    if [[ ${!#} == "$INFO_FILE" && ( $fault == rename || $fault == cleanup ) ]]; then
      echo fault-rename >>"$calls"
      return 1
    fi
    command mv "$@"
  }
  rm() {
    if [[ $fault == cleanup && ${!#} == "$STATE_DIR"/.deployment.* ]]; then
      echo fault-cleanup >>"$calls"
      return 1
    fi
    command rm "$@"
  }
  launch "$2"
)

save_trace() {
  grep -E '^(install-deps|firewall|sync|restart |stop |compose (rm|up) |fault-)' "$calls" | paste -sd,
}

full_input=$'4\n1\n2\n2.0.0'
for scenario in reader-rename lite-rename ss-chmod full-chmod lite-mktemp reader-write; do
  reset "save-$scenario"
  case $scenario in
    reader-*) input=$reader_input ;;
    lite-*) input=$web_input ;;
    ss-*) input=$ss_input ;;
    full-*) input=$full_input ;;
  esac
  if fault_save "${scenario#*-}" "$input"; then fail "accepted $scenario"; fi
  has "fault-${scenario#*-}" "$calls"
  if [[ $scenario == ss-* ]]; then
    has '已恢复原服务配置与运行状态' "$root/output"
    has 'stop mihomo' "$calls"
  else
    has '已恢复原部署' "$root/output"
    has 'compose rm -f -s' "$calls"
  fi
  [[ -d $STATE_DIR && -z $(find "$STATE_DIR" -mindepth 1 -print -quit) ]]
  [[ ! -e $MIHOMO_CONF && ! -e $MIHOMO_SERVICE && ! -e $CADDY_CONF && ! -e $CADDY_SERVICE ]]
  echo "PASS $entry R7 $scenario failed, rollback left empty state: $(save_trace)"
  launch "$input" || fail "retry $scenario"
  [[ -s $INFO_FILE && ! -L $INFO_FILE ]]
  if [[ $(uname -s) == Linux ]]; then [[ $(stat -c %a "$INFO_FILE") == 600 ]]; fi
  (load_info && deployment_files_ready) || fail "invalid record $scenario"
  case $scenario in
    reader-*) has 'READER_PUBLIC_PORT=443' "$INFO_FILE"; has ' true ' "$STATE_DIR/reader.container" ;;
    ss-*) has 'SS_PORT=15000' "$INFO_FILE"; has 'restart mihomo' "$calls" ;;
    *) has "WEBVIEW_TAG=2.0.0-${scenario%%-*}" "$INFO_FILE"; has ' true healthy ' "$STATE_DIR/webview.container" ;;
  esac
  echo "PASS $entry R7 $scenario identical retry without cleanup, record validated: $(save_trace)"
done

# Existing installation, edited inputs and an unrelated file with a similar name.
reset save-existing
launch "$web_input"
echo '# pending' >>"$TOKEN_FILE"
sed -i 's/^WEBVIEW_PORT=.*/WEBVIEW_PORT=18050/' "$BIND_FILE"
echo 'unrelated' >"$STATE_DIR/.deployment.ABC123"
cp "$INFO_FILE" "$root/original-record"
sha256sum "$BIND_FILE" "$TOKEN_FILE" "$VERSION_FILE" "$WEB_COMPOSE" "$WEBVIEW_DIR/.listener.env" \
  "$WEBVIEW_DIR/.token.env" "$STATE_DIR/.deployment.ABC123" >"$root/save-files"
prior=$(cut -d' ' -f1-4 "$STATE_DIR/webview.container")
for fault in write chmod rename; do
  if fault_save "$fault" $'4\n2\n2\n2.0.0'; then fail "edition switch $fault"; fi
  has "fault-$fault" "$calls"
  has '已恢复原部署' "$root/output"
  cmp "$root/original-record" "$INFO_FILE"
  sha256sum -c --status "$root/save-files"
  [[ $(find "$STATE_DIR" -name '.deployment.*' -print) == "$STATE_DIR/.deployment.ABC123" ]]
  [[ $(cut -d' ' -f1-4 "$STATE_DIR/webview.container") == "$prior" ]]
  echo "PASS $entry R7 existing $fault, prior record, pending inputs, applied files, image, health and lookalike retained"
done

# Fail deletion after the failed rename in each rollback path.
for target in ss reader lite; do
  reset "save-cleanup-$target"
  case $target in
    ss) input=$ss_input ;;
    reader) input=$reader_input ;;
    lite) input=$web_input ;;
  esac
  if fault_save cleanup "$input"; then fail "cleanup $target"; fi
  has fault-cleanup "$calls"
  has '自动恢复未完成' "$root/output"
  if grep -Eq '已恢复原部署|已恢复原服务配置与运行状态' "$root/output"; then fail 'false recovery'; fi
  [[ ! -e $INFO_FILE && -f $(find "$STATE_DIR" -name '.deployment.*' -print -quit) ]]
  if [[ $target != lite ]]; then
    has '入口自动恢复失败' "$root/output"
    has 'stop ' "$calls"
    [[ -d $(find "$STATE_DIR" -name '.ingress-previous.*' -type d -print -quit) ]]
  fi
  if [[ $target != ss ]]; then
    has 'compose rm -f -s' "$calls"
    [[ -d $(find "$STATE_DIR" -name '.projects.*' -type d -print -quit) ]]
  fi
  echo "PASS $entry R7 $target cleanup failed, incomplete warning and backups: $(save_trace)"
  before=$(fingerprint)
  if launch "$input"; then fail 'unguarded retry'; fi
  has '1.3.0 起创建' "$root/output"
  [[ ! -s $calls && $(fingerprint) == "$before" ]]
  echo "PASS $entry R7 $target incomplete retry guarded, files unchanged"
done
