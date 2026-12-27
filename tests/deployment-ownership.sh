# Sourced by optional-webview-install.sh with both Compose dispatch paths.
(
  ss_input=$'2\n15000'
  reader_input=$'3\nexample.invalid\n443'
  web_input=$'4\n1\n1\n2.0.0'

  # R4. A saved deployment only owns the ingress components it installed.
  for ingress in mihomo caddy; do
    reset "unregistered-$ingress"
    if [[ $ingress == mihomo ]]; then
      run_ok "$reader_input"
      config=$MIHOMO_CONF unit=$MIHOMO_SERVICE add=$ss_input
    else
      run_ok "$ss_input"
      config=$CADDY_CONF unit=$CADDY_SERVICE add=$reader_input
    fi
    mkdir -p "${config%/*}" "${unit%/*}"
    cp "$INFO_FILE" "$root/record"
    printf 'unmanaged %s config\n' "$ingress" >"$root/original-config"
    printf 'independent %s unit\n' "$ingress" >"$root/original-unit"
    for conflict in both config unit; do
      if [[ $conflict != unit ]]; then cp "$root/original-config" "$config"; fi
      if [[ $conflict != config ]]; then cp "$root/original-unit" "$unit"; fi
      before=$(fingerprint)
      run_fail "$add"
      has '未登记的配置或服务文件' "$root/output"
      [[ ! -s $calls && ! -s $downloads && $(fingerprint) == "$before" ]]
      cmp "$INFO_FILE" "$root/record"
      if [[ $conflict != unit ]]; then cmp "$config" "$root/original-config"; rm "$config"; fi
      if [[ $conflict != config ]]; then cmp "$unit" "$root/original-unit"; rm "$unit"; fi
      echo "PASS $entry R4 $ingress $conflict refused, byte-identical files and record, setup/service calls=0"
    done
    run_ok "$add"
    has 'PROXY=ss' "$INFO_FILE"
    has 'READER_PUBLIC_PORT=443' "$INFO_FILE"
    has "restart $ingress" "$calls"
    echo "PASS $entry R4 clean add $ingress, SS + Reader"
  done

  # R5. A project can exist without the expected name and vice versa.
  for target in reader webview; do
    if [[ $target == reader ]]; then input=$reader_input; else input=$web_input; fi
    for orphan in reader webview; do
      for conflict in project name; do
        reset "orphan-$target-$orphan-$conflict"
        if [[ $conflict == project ]]; then orphan_project=$orphan; else orphan_name=$orphan; fi
        run_fail "$input"
        has "$orphan-next 项目或容器归属不明确" "$root/output"
        [[ ! -e $STATE_DIR && ! -s $calls && ! -s $downloads ]]
        echo "PASS $entry R5 $target with $orphan $conflict refused before state creation, setup/service calls=0"
        unset orphan_project orphan_name
      done
    done
    reset "late-conflict-$target"
    engine_missing=1 orphan_project=$target
    run_fail "$input"
    has 'docker-install' "$calls"
    has '项目归属不明确' "$root/output"
    if grep -Eq 'pull |compose |restart ' "$calls"; then fail 'late ownership'; fi
    echo "PASS $entry R5 $target deployment recheck refused after engine setup, no pull or replacement"
    unset orphan_project engine_missing

    for engine_missing in 0 1; do
      reset "clean-$target-$engine_missing"
      run_ok "$input"
      order=$(grep -E '^(install-deps|firewall|sync|docker-install|pull |compose up)' "$calls" | cut -d' ' -f1 | paste -sd,)
      expected=install-deps,firewall,sync
      if (( engine_missing )); then expected+=,docker-install; fi
      [[ $order == "$expected,pull,compose" && -s $INFO_FILE ]] || fail "setup order $order"
      echo "PASS $entry R5 clean $target setup=$order"
    done
    unset engine_missing
  done

  # R6. Reopen the actual menu with default shell options and identical input.
  launch() (
    trap - ERR
    set +e +u +E
    set +o pipefail
    : >"$calls"
    menu <<<"$1" >"$root/output" 2>&1
  )
  for target in reader webview; do
    reset "retry-$target"
    if [[ $target == reader ]]; then input=$reader_input; else input=$web_input; fi
    echo persistent >"$engine/reader-data"
    (
      if [[ $target == webview ]]; then
        replace_service() { echo "replace-failed $1" >>"$calls"; return 1; }
      else
        fail_first=reader
      fi
      if launch "$input"; then fail 'first install accepted'; fi
    )
    has '已恢复原部署' "$root/output"
    has "compose rm -f -s $target" "$calls"
    [[ -z $(find "$STATE_DIR" -mindepth 1 -print -quit) ]]
    echo "PASS $entry R6 $target first failure: $(paste -sd, "$calls"), empty state"
    launch "$input" || fail 'retry'
    [[ -s $INFO_FILE && -s $STATE_DIR/$target/docker-compose.yaml ]]
    has ' true ' "$STATE_DIR/$target.container"
    has persistent "$engine/reader-data"
    echo "PASS $entry R6 $target same input without cleanup: $(paste -sd, "$calls"), running, data retained"
  done

  reset preexisting
  run_ok "$ss_input"
  mkdir "$WEBVIEW_DIR"
  original=$(stat -c '%d:%i' "$WEBVIEW_DIR")
  fail_first=webview run_fail $'4\n4\n1\n2.0.0'
  has '已恢复原部署' "$root/output"
  [[ $(stat -c '%d:%i' "$WEBVIEW_DIR") == "$original" ]]
  echo "PASS $entry R6 pre-existing empty directory retained"

  reset unknown
  (
    replace_service() { echo 'keep' >"$WEBVIEW_DIR/unknown"; return 1; }
    run_fail "$web_input"
  )
  has '自动恢复未完成' "$root/output"
  [[ -d $(find "$STATE_DIR" -type d -name '.projects.*' -print -quit) ]]
  has keep "$WEBVIEW_DIR/unknown"
  run_fail "$web_input"
  has '1.3.0 起创建' "$root/output"
  [[ ! -s $calls && ! -s $downloads ]]
  has keep "$WEBVIEW_DIR/unknown"
  echo "PASS $entry R6 unknown file preserved, incomplete recovery warning and backup, retry guarded"

  source "$repo/tests/deployment-save.sh"
)
