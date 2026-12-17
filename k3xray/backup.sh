backup_limit=2097152
restore_next=$root/.restore-next
restore_old=$root/.restore-old

selection_ids() {
    draft_exists "$1" || { error_state draft; return 1; }
    "$jq" -ers --argjson limit "$node_limit" '
        if length==1 and (.[0] | type=="array" and length>0 and length<=$limit and
            all(.[]; type=="string" and test("^[0-9a-f]{32}$")))
        then .[0] | unique[] else error("selection") end
    ' "$run/draft-$1" || { error_state request; return 1; }
}

delete_selected() {
    local ids id deleted=0 protected=0 failed=0
    ids=$(selection_ids "$1") || return 1
    for id in $ids; do
        [ -f "$data/nodes/$id.json" ] || continue
        if [ "$id" = "$active" ] && [ "$enabled" = 1 ]; then protected=$((protected + 1)); continue; fi
        # 被负载均衡节点引用的成员节点受保护，需先编辑/删除对应的均衡节点
        if node_in_any_lb "$id"; then protected=$((protected + 1)); continue; fi
        if [ "$id" = "$active" ]; then
            if ! apply_settings 0 "" "$mode"; then failed=$((failed + 1)); continue; fi
        fi
        if rm -f "$data/nodes/$id.json"; then deleted=$((deleted + 1))
        else failed=$((failed + 1)); fi
    done
    rm -f "$run/draft-$1"
    "$jq" -cn --argjson deleted "$deleted" --argjson protected "$protected" --argjson failed "$failed" \
        '{ok:true,$deleted,$protected,$failed}'
}

begin_export() {
    export_id=$(tr -d '-' < /proc/sys/kernel/random/uuid)
    node_id "$export_id" || return 1
    export_file=$run/export-$export_id
    ls -t "$run"/export-[0-9a-f]* 2>/dev/null | tail -n +5 | while IFS= read -r old; do rm -f "$old"; done
}

finish_export() {
    local size
    size=$(wc -c < "$export_file.new") &&
        [ "$size" -le "$backup_limit" ] && mv -f "$export_file.new" "$export_file" &&
        "$jq" -cn --arg id "$export_id" --argjson size "$size" '{ok:true,$id,$size}'
}

read_export_page() {
    local id=$1 page=$2
    node_id "$id" && [ -f "$run/export-$id" ] || { error_state draft; return 1; }
    case "$page" in ''|*[!0-9]*) error_state request; return 1;; esac
    [ "${#page}" -le 4 ] && [ "$page" -lt "$((backup_limit / 2048))" ] || { error_state request; return 1; }
    "$jq" -cn --arg page "$(dd if="$run/export-$id" bs=2048 skip="$page" count=1 2>/dev/null |
        base64 | tr -d '\r\n')" '{ok:true,$page}'
}

export_selected() {
    local draft=$1 ids id
    ids=$(selection_ids "$draft") || return 1
    set --
    for id in $ids; do
        [ -f "$data/nodes/$id.json" ] || continue
        node_file_is_lb "$data/nodes/$id.json" && continue
        set -- "$@" "$data/nodes/$id.json"
    done
    rm -f "$run/draft-$draft"
    [ "$#" -gt 0 ] || { error_state lb_export; return 1; }
    begin_export && "$jq" -cs 'sort_by(.name)' "$@" > "$export_file.new" && finish_export && return 0
    [ -z "$export_file" ] || rm -f "$export_file.new"
    error_state storage
}

export_configuration() {
    local subscriptions=$data/subscriptions.json custom=$data/custom.json legacy=
    set -- "$data/nodes/"*.json
    [ -f "$1" ] || set -- /dev/null
    if [ ! -f "$subscriptions" ]; then
        subscriptions=/dev/null
        legacy=$(cat "$data/subscription" 2>/dev/null || :)
    fi
    [ -f "$custom" ] || custom=/dev/null
    if begin_export && settings_json "$enabled" "$active" "$mode" "$udp" "$ports" "$resolver" "$china_dns" "$proxy_local" "$work_mode" > "$run/export-settings" &&
        "$jq" -cn --slurpfile settings "$run/export-settings" --slurpfile subscriptions "$subscriptions" \
            --slurpfile custom "$custom" --arg legacy "$legacy" --arg sid "$(cat /proc/sys/kernel/random/uuid)" '
            {format:"k3xray",version:1,settings:$settings[0],
             nodes:[inputs | (input_filename | split("/") | last | rtrimstr(".json")) as $id | {$id,profile:.}],
             subscriptions:($subscriptions[0] // (if $legacy=="" then [] else [{id:$sid,name:"已有订阅",url:$legacy}] end)),
             custom:($custom[0] // {black_domains:[],white_domains:[],black_ips:[],white_ips:[]})}
        ' "$@" > "$export_file.new"; then
        rm -f "$run/export-settings"
        if finish_export; then return 0; fi
    fi
    rm -f "$run/export-settings"
    [ -z "$export_file" ] || rm -f "$export_file.new"
    error_state storage
}

validate_backup() {
    "$jq" -es --argjson limit "$node_limit" '
        length==1 and (.[0] | (.nodes | map(.id)) as $ids |
            (.nodes | map(select(.profile.kind == "lb") | .id)) as $lbids |
            type=="object" and .format=="k3xray" and .version==1 and
            (.nodes | type=="array" and length<=$limit and
                (map(.id) | length==(unique|length)) and
                all(.[]; (.id | type=="string" and test("^[0-9a-f]{32}$")) and (.profile | type=="object") and
                    (if .profile.kind == "lb" then
                        (.profile | (.name | type=="string" and length > 5 and length <= 96 and test("^负载均衡-.+$") and (test("[\\x00-\\x1f\\x7f]") | not)) and
                            (.strategy | IN("leastPing","leastLoad","random","roundRobin")) and
                            (.members | type=="array" and length >= 2 and length <= 8 and
                                (length == (unique | length)) and
                                all(.[]; type=="string" and test("^[0-9a-f]{32}$") and
                                    (. as $m | ($ids | index($m)) != null) and
                                    (. as $m | ($lbids | index($m)) == null))))
                    else true end))) and
            (.custom | [.black_domains,.white_domains,.black_ips,.white_ips] |
                all(.[]; type=="array" and all(.[]; type=="string"))) and
            (.settings | type=="object" and (.enabled | IN(0,1)) and (.udp | IN(0,1)) and
            (.proxy_local | IN(0,1)) and (.mode | IN("global","blacklist","whitelist")) and
            (.ports | IN("web","all")) and (.node | type=="string") and
            (.node as $node | ($node=="" and .enabled==0) or ($ids | index($node))!=null) and
            (.proxy_mode == null or (.proxy_mode | IN("auto","gateway","socks"))) and
            (.dns | type=="string" and (test("[[:space:]]")|not)) and
            (.china_dns | type=="string" and (test("[[:space:]]")|not))))
    ' "$1" >/dev/null
}

stage_configuration() {
    local file=$1 row id tab
    validate_backup "$file" || { error_state backup_format; return 1; }
    rm -rf "$restore_next" "$restore_old"
    cp -pR "$data" "$restore_next" || { error_state storage; return 1; }
    rm -rf "$restore_next/nodes"
    rm -f "$restore_next/active" "$restore_next/subscription"
    mkdir -m 700 "$restore_next/nodes" || { error_state storage; return 1; }
    "$jq" -ce '.settings | {enabled,node,mode,udp,ports,kernel:"xwt",dns,china_dns,proxy_local,proxy_mode:(if (.proxy_mode | IN("auto","gateway","socks")) then .proxy_mode else "auto" end)}' "$file" > "$restore_next/settings.json" &&
        "$jq" -ce '.subscriptions' "$file" > "$restore_next/subscriptions.json" &&
        "$jq" -ce '.custom | with_entries(.value |= join("\n"))' "$file" > "$run/restore-custom" &&
        "$jq" -ce -f "$root/custom.jq" "$run/restore-custom" > "$restore_next/custom.json" &&
        "$root/subscription.sh" validate-file "$restore_next/subscriptions.json" ||
        { error_state backup_format; return 1; }
    "$jq" -r '.nodes[] | .id + "\t" + (.profile | tojson)' "$file" > "$run/restore-rows" &&
        "$jq" -c '.nodes | map(select((.profile.kind // "node") != "lb") | .profile)' "$file" > "$run/restore-profiles" &&
        "$jq" -ce --argjson port "$port" --arg network tcp -f "$root/config.jq" "$run/restore-profiles" > "$run/restore-outbounds" &&
        "$jq" -e 'all(.[]; . != null)' "$run/restore-outbounds" >/dev/null ||
        { error_state backup_format; return 1; }
    if [ -s "$run/restore-rows" ]; then
        "$jq" -c '. as $configs | .[0] |
            .outbounds = [$configs | to_entries[] | .key as $i |
                .value.outbounds[0] | .tag=("restore-"+($i|tostring))]' \
            "$run/restore-outbounds" > "$run/restore-core.json" &&
            "$core" run -test -config "$run/restore-core.json" > "$run/check.log" 2>&1 ||
            { error_state config; return 1; }
    fi
    tab=$(printf '\t')
    while IFS="$tab" read -r id row; do
        node_id "$id" && printf '%s\n' "$row" > "$restore_next/nodes/$id.json" ||
            { error_state storage; return 1; }
    done < "$run/restore-rows"
}

same_runtime() {
    local old_custom=$data/custom.json id
    [ -f "$old_custom" ] || old_custom=/dev/null
    [ "$enabled" = "$1" ] && [ "$active" = "$2" ] && [ "$mode" = "$3" ] && [ "$udp" = "$4" ] &&
        [ "$ports" = "$5" ] && [ "$resolver" = "$6" ] && [ "$china_dns" = "$7" ] && [ "$proxy_local" = "$8" ] &&
        [ "$work_mode" = "$9" ] &&
        running || return 1
    "$jq" -es 'length==2 and ((.[0] | del(.name)) == (.[1] | del(.name)))' \
        "$data/nodes/$active.json" "$restore_next/nodes/$active.json" >/dev/null || return 1
    # 当前生效的是负载均衡节点时，还要比较各成员节点配置
    if [ -f "$restore_next/nodes/$active.json" ] &&
        "$jq" -e '.kind == "lb"' "$restore_next/nodes/$active.json" >/dev/null 2>&1; then
        for id in $("$jq" -r '.members[]?' "$restore_next/nodes/$active.json" 2>/dev/null); do
            node_id "$id" || return 1
            "$jq" -es 'length==2 and ((.[0] | del(.name)) == (.[1] | del(.name)))' \
                "$data/nodes/$id.json" "$restore_next/nodes/$id.json" >/dev/null || return 1
        done
    fi
    "$jq" -es 'map(with_entries(.value |= sort)) | .[0] == (.[1] // {}) or
        (length==1 and (.[0] | all(.[]; length==0)))' \
        "$restore_next/custom.json" "$old_custom" >/dev/null
}

apply_configuration() {
    local next_enabled next_udp next_local next_mode next_ports next_node next_dns next_china next_work line
    local old_node_dir=$node_dir old_work=$work_mode
    line=$("$jq" -er "$settings_filter" "$restore_next/settings.json") || { error_state backup_format; return 1; }
    read -r next_enabled next_udp next_local next_mode next_ports next_node next_dns next_china next_work <<EOF
$line
EOF
    [ "$next_node" != "-" ] || next_node=
    [ "$next_dns" != "-" ] || next_dns=
    [ "$next_china" != "-" ] || next_china=
    case "$next_work" in auto|gateway|socks) ;; *) next_work=auto;; esac
    valid_dns "$next_dns" 3 && valid_dns "$next_china" 2 1 || { error_state dns; return 1; }
    changed=0
    if [ "$next_enabled" = 1 ]; then
        if ! same_runtime "$next_enabled" "$next_node" "$next_mode" "$next_udp" "$next_ports" "$next_dns" "$next_china" "$next_local" "$next_work"; then
            work_mode=$next_work
            node_dir=$restore_next/nodes
            if ! switch_runtime "$restore_next/nodes/$next_node.json" "$next_mode" "$(rules_path)" \
                "$next_udp" "$next_ports" "$next_dns" "$next_china" "$restore_next/custom.json" "$next_local"; then
                node_dir=$old_node_dir
                work_mode=$old_work
                rollback_runtime
                return 1
            fi
            node_dir=$old_node_dir
        fi
    elif [ "$enabled" = 1 ] || running; then
        if [ -n "$job" ]; then : > "$reply.runtime"; fi
        activity_note '导入的配置关闭了代理，正在停止核心'
        if ! stop_runtime; then error_state cleanup; return 1; fi
        changed=1
    fi
    if ! mv "$data" "$restore_old" || ! mv "$restore_next" "$data"; then
        [ -d "$data" ] || mv "$restore_old" "$data"
        work_mode=$old_work
        error_state storage
        rollback_runtime
        return 1
    fi
    work_mode=$next_work
    rm -rf "$restore_old"
    rm -f "$run/error"
    activity_note '导入的配置已保存'
    echo '{"ok":true}'
}

import_configuration() {
    local id=$1 result file=$run/config-draft-$1
    node_id "$id" && [ -f "$file" ] || { error_state draft; return 1; }
    begin_activity
    activity_note '正在校验备份文件、节点和订阅'
    if stage_configuration "$file"; then
        activity_note '备份校验通过，正在应用设置'
        apply_configuration
        result=$?
    else
        result=1
    fi
    rm -f "$file" "$run/restore-custom" "$run/restore-rows" "$run/restore-profiles" \
        "$run/restore-outbounds" "$run/restore-core.json"
    rm -rf "$restore_next"
    return "$result"
}
