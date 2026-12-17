activity_log=$run/activity.log
activity_state=$run/activity.state
logging=0
job=

operation_name() {
    case "$1" in
        start) echo '启用代理' ;;
        stop) echo '关闭代理' ;;
        udp) if [ "$2" = 1 ]; then echo '启用 UDP 代理'; else echo '关闭 UDP 代理'; fi ;;
        options) echo '应用代理与 DNS 设置' ;;
        mode) echo '切换代理模式' ;;
        select) echo '切换节点' ;;
        lb-save) echo '保存负载均衡节点' ;;
        rules-apply) echo '应用分流规则' ;;
        rules-update) echo '更新规则数据库' ;;
        custom-save) echo '应用自定义分流规则' ;;
        core-replace) echo '替换 Xray 内核' ;;
        config-import) echo '应用导入的配置' ;;
        watch) echo '恢复代理服务' ;;
    esac
}

write_activity_state() {
    printf '%s %s\n' "$1" "$2" > "$activity_state.new" && mv -f "$activity_state.new" "$activity_state"
}

activity_note() {
    [ "$logging" = 1 ] || return 0
    printf '%s  %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$activity_log"
}

begin_activity() {
    title=$(operation_name "$action" "$1")
    local history=$activity_log
    if [ ! -r "$history" ]; then history=$data/last-activity.log; fi
    if [ ! -r "$history" ]; then history=$data/last-start.log; fi
    tail -60 "$history" > "$activity_log.new" 2>/dev/null || :
    mv -f "$activity_log.new" "$activity_log"
    logging=1
    write_activity_state running "$action"
    activity_note "开始$title"
}

finish_activity() {
    local result=success error
    if [ "$1" != 0 ]; then result=failed; fi
    if [ "$logging" = 1 ]; then
        if [ "$result" = success ]; then
            activity_note "${title}完成"
        else
            case "${job_error:-$(read_error)}" in
                conflict) error='K3 Clash / fancyss 等代理插件正在运行，请先关闭' ;;
                missing) error='未选中可用节点' ;;
                port) error='代理或 DNS 监听端口已被占用' ;;
                config) error='生成或校验核心配置失败' ;;
                dns) error='DNS 地址格式无效' ;;
                lb_pool) error='负载均衡节点需要 2–8 个不同的普通节点' ;;
                lb_member) error='节点正被负载均衡节点使用，请先编辑或删除对应的均衡节点' ;;
                lb_export) error='负载均衡节点不能导出为分享链接' ;;
                lb_name) error='负载均衡节点名称必须为「负载均衡-*」格式' ;;
                dns_start) error='xl_dns 未能启动' ;;
                firewall) error='防火墙规则应用失败' ;;
                cleanup) error='未能确认代理规则已撤除' ;;
                storage) error='无法保存配置' ;;
                backup_format) error='备份格式错误或包含不兼容的条目' ;;
                request) error='设置参数无效' ;;
                rules_fetch) error='规则下载失败，继续使用原有规则' ;;
                rules_verify) error='规则校验失败，继续使用原有规则' ;;
                custom) error='自定义域名或 IPv4/CIDR 格式无效，或规则超过 512 条' ;;
                core_upload) error='上传文件不完整或超出大小限制' ;;
                core_format) error='文件无法作为 K3 的 Xray 内核运行' ;;
                core_config) error='上传的内核无法加载当前配置' ;;
                core_replace) error='替换失败，已恢复原内核' ;;
                core_restore) error='内核恢复未完成，请查看运行日志' ;;
                core) error='Xray 退出或监听未就绪' ;;
                *) error='操作未完成，请查看核心与 DNS 日志' ;;
            esac
            activity_note "${title}失败：$error"
        fi
        if [ "$action" != watch ]; then
            tail -60 "$activity_log" > "$data/last-activity.log.new" &&
                mv -f "$data/last-activity.log.new" "$data/last-activity.log" || :
        fi
    fi
    if [ -n "$job" ]; then
        [ -s "$reply.new" ] || echo '{"ok":false,"error":"internal"}' > "$reply.new"
        mv -f "$reply.new" "$reply"
    fi
    if [ "$logging" = 1 ]; then write_activity_state "$result" "$action"; fi
}

job_id() {
    case "$1" in ''|*[!0-9-]*) return 1;; esac
    [ "${#1}" -le 32 ]
}

queue_activity() {
    case "$1" in start|stop|udp|options|mode|select|save|custom-save|rules-update|config-import|core-replace) ;; *) return 1;; esac
    exec 8>"$run/activity.lock" || return 1
    if ! flock -n 8; then echo '{"ok":false,"error":"busy"}'; return 1; fi
    local id=$(date +%s)-$$
    ls -t "$run"/activity-job-* 2>/dev/null | tail -n +17 | while IFS= read -r old; do rm -f "$old"; done
    : > "$run/activity-job-$id.new" || return 1
    nohup "$0" worker "$id" "$@" </dev/null >/dev/null 2>&1 &
    printf '{"ok":true,"job":"%s"}\n' "$id"
}

read_activity() {
    local requested=$1 state=idle operation= log=$activity_log result=null runtime=false
    if [ -r "$activity_state" ]; then read -r state operation < "$activity_state"; fi
    if [ "$state" = running ] && (flock -n 8) 8>"$run/activity.lock"; then
        read -r state operation < "$activity_state"
        if [ "$state" = running ]; then state=interrupted; fi
    fi
    if job_id "$requested"; then
        if [ -f "$run/activity-job-$requested.new" ] && ! (flock -n 8) 8>"$run/activity.lock"; then
            state=running
        else
            state=interrupted
        fi
        if [ -s "$run/activity-job-$requested" ]; then
            result=$(cat "$run/activity-job-$requested")
            case "$result" in *'"ok":true'*) state=success;; *) state=failed;; esac
        fi
        if [ -f "$run/activity-job-$requested.runtime" ]; then runtime=true; fi
    fi
    if [ ! -r "$log" ]; then log=$data/last-activity.log; fi
    if [ ! -r "$log" ]; then log=$data/last-start.log; fi
    "$jq" -cn --arg state "$state" --arg operation "$operation" --arg log "$(tail -60 "$log" 2>/dev/null)" \
        --argjson result "$result" --argjson runtime "$runtime" '{ok:true,$state,$operation,$log,$result,$runtime}'
}

clear_activity() {
    exec 8>"$run/activity.lock" || { echo '{"ok":false,"error":"storage"}'; return 1; }
    if ! flock -n 8; then echo '{"ok":false,"error":"busy"}'; return 1; fi
    if rm -f "$data/last-activity.log" "$data/last-start.log" &&
        : > "$activity_log" && write_activity_state idle ''; then
        echo '{"ok":true}'
    else
        echo '{"ok":false,"error":"storage"}'
        return 1
    fi
}
