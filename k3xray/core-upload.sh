# Accept only a raw little-endian 32-bit ARM executable. Running a user-supplied
# kernel is an administrative operation, just like installing a KoolCenter package.
core_stage="/tmp/upload/k3xray-core"
core_limit=50331648

core_check_command() {
    local child deadline code
    "$@" > "$run/core-check.log" 2>&1 7>&- 8>&- 9>&- &
    child=$!
    ( sleep 24; kill -KILL "$child" 2>/dev/null ) </dev/null >/dev/null 2>&1 7>&- 8>&- 9>&- &
    deadline=$!
    if wait "$child"; then code=0; else code=$?; fi
    kill "$deadline" 2>/dev/null || :
    return "$code"
}

replace_core() (
    local id=$1 size=$2 upload candidate version saved_core saved_version header touched=0 stopped=0
    node_id "$id" || { error_state core_upload; exit 1; }
    upload=$core_stage-$id.bin
    candidate=$root/.core-candidate
    saved_core=$root/.core-previous
    saved_version=$root/.version-previous
    trap "rm -f '$upload' '$candidate' '$root/.version-candidate'" EXIT
    case "$size" in ''|*[!0-9]*) error_state core_upload; exit 1;; esac
    if [ "${#size}" -gt 8 ] || [ "$size" -le 0 ] || [ "$size" -gt "$core_limit" ] ||
        [ ! -f "$upload" ] || [ -L "$upload" ] || [ "$size" != "$(wc -c < "$upload" | tr -d ' ')" ]; then
        error_state core_upload
        exit 1
    fi
    header=$(hexdump -n 20 -v -e '1/1 "%02x"' "$upload")
    case "$header" in
        7f454c460101????????????????????0[23]002800) ;;
        *) error_state core_format; exit 1 ;;
    esac
    if cmp -s "$upload" "$core"; then
        activity_note '上传文件与当前内核相同'
        exit 0
    fi
    if [ "$enabled" = 1 ] && other_proxy; then error_state conflict; exit 1; fi
    [ ! -e "$saved_core" ] && [ ! -e "$saved_version" ] || { error_state core_restore; exit 1; }
    activity_note '检查 ARM 内核版本与运行兼容性'
    cp "$upload" "$candidate" && chmod 700 "$candidate" || { error_state storage; exit 1; }
    if ! core_check_command "$candidate" version; then
        if grep -q 'wants memfd_create' "$run/core-check.log"; then
            activity_note '当前固件无法解包这个 UPX 内核，可上传未压缩的 ARM 内核'
        fi
        error_state core_format
        exit 1
    fi
    version=$(awk '$1=="Xray" && $2 ~ /^[0-9][A-Za-z0-9._+-]*$/ && length($2)<=48 {print $2; exit}' "$run/core-check.log")
    [ -n "$version" ] || { error_state core_format; exit 1; }
    if [ -f "$data/nodes/$active.json" ]; then
        generate "$data/nodes/$active.json" "$mode" "$(rules_path)" || { error_state config; exit 1; }
    else
        printf '%s\n' '{"stats":{},"metrics":{"listen":"127.0.0.1:11858"},"outbounds":[{"protocol":"freedom"}]}' > "$run/pending.json" ||
            { error_state storage; exit 1; }
    fi
    activity_note "校验 Xray $version 的代理配置"
    core_check_command "$candidate" run -test -config "$run/pending.json" || { error_state core_config; exit 1; }
    printf '%s\n' "$version" > "$root/.version-candidate" &&
        ln "$core" "$saved_core" && ln "$root/version" "$saved_version" ||
        { rm -f "$saved_core" "$saved_version"; error_state storage; exit 1; }

    activity_note '切换内核'
    if [ "$enabled" = 0 ] || stop_runtime; then
        stopped=1
        if mv -f "$candidate" "$core"; then
            touched=1
            if mv -f "$root/.version-candidate" "$root/version" &&
                { [ "$enabled" = 0 ] || launch_runtime; }; then
                rm -f "$saved_core" "$saved_version" "$run/error"
                activity_note "Xray $version 已就绪"
                exit 0
            fi
        fi
    fi
    activity_note '替换失败，恢复原内核'
    if [ "$touched" = 1 ]; then
        stop_runtime || { error_state core_restore; exit 1; }
        mv -f "$saved_core" "$core" && mv -f "$saved_version" "$root/version" ||
            { error_state core_restore; exit 1; }
    else
        rm -f "$saved_core" "$saved_version"
    fi
    if [ "$stopped" = 1 ] && [ "$enabled" = 1 ]; then
        switch_runtime "$data/nodes/$active.json" "$mode" "$(rules_path)" ||
            { error_state core_restore; exit 1; }
    fi
    activity_note '原内核已恢复'
    error_state core_replace
    exit 1
)
