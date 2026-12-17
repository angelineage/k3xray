#!/bin/sh

umask 077
export PATH=/koolshare/bin:/koolshare/scripts:/sbin:/usr/sbin:/bin:/usr/bin
root=/koolshare/k3xray
data=$root/data
run=/tmp/k3xray
conflict_cache=$run/conflict.state
jq=$root/jq
core=$root/xray
port=10082
forced_port=10087
dns_port=10083
socks_port=10085
lan_socks_port=7890
metrics_port=10084
node_limit=128
action=$1
shift

. "$root/firewall.sh"
. "$root/dns.sh"
. "$root/xl-settings.sh"
. "$root/activity.sh"
. "$root/batch.sh"
. "$root/custom.sh"
. "$root/backup.sh"
. "$root/core-upload.sh"
mkdir -p "$run" || exit 1

rules_path() {
    local name
    name=$(cat "$data/rules-current" 2>/dev/null) || name=
    case "$name" in
        rules-[0-9]*)
            case "$name" in *[!a-z0-9-]*) ;; *) if [ -d "$data/$name" ]; then echo "$data/$name"; return; fi;; esac
            ;;
    esac
    echo "$root/rules"
}

remove_rules() {
    rm -f "$1/gfwlist.gz" "$1/chnlist.gz" "$1/chnroute.txt" "$1/rules.json.js"
    rmdir "$1" 2>/dev/null || :
}

case "${action}" in
    progress) read_activity "$1"; exit $? ;;
    activity-clear) clear_activity; exit $? ;;
    queue) queue_activity "$@"; exit $? ;;
    start-async) queue_activity start; exit $? ;;
    rules-start) queue_activity rules-update; exit $? ;;
    worker)
        job_id "$1" || exit 1
        job=$1; action=$2; shift 2
        reply=$run/activity-job-$job
        exec > "$reply.new" || exit 1
        ;;
    start|stop|udp|options|xl-dns-save|mode|work-mode|proxy-mode|select|lb-save|save|sub-import|batch-import|nodes-delete|config-import|custom-save|rules-update|rules-apply|core-replace|watch)
        exec 8>"$run/activity.lock" || exit 1
        if [ "$action" = watch ]; then flock -n 8 || exit 0; else flock -x 8 || exit 1; fi
        ;;
esac
trap '
    code=$?
    if [ "$action" = rules-update ]; then finish_rule_update "$code"; fi
    finish_activity "$code"
' EXIT
if [ "$action" = rules-update ]; then
    . "$root/rules.sh"
    begin_activity
    if ! download_rules; then
        "$jq" -cn --arg error "${job_error:-rules_fetch}" '{ok:false,$error}'
        exit 1
    fi
    if [ "$rules_result" = current ]; then
        echo '{"ok":true,"result":"current"}'
        exit 0
    fi
fi
case "$action" in
    config-import|config-export) exec 7>"$run/sub-lock" && flock -x 7 || exit 1 ;;
esac
exec 9>"$run/lock" || exit 1
flock -x 9 || exit 1
if [ ! -d "$data" ] && [ -d "$restore_old" ]; then mv "$restore_old" "$data" || exit 1; fi

node_id() {
    case "$1" in ''|*[!0-9a-f]*) return 1;; esac
    [ "${#1}" -eq 32 ]
}

# ---- 负载均衡节点（kind:"lb"，存于 data/nodes/<id>.json，成员为普通节点 id） ----
node_file_is_lb() {
    [ -f "$1" ] && "$jq" -e '.kind == "lb"' "$1" >/dev/null 2>&1
}

node_file_is_normal() {
    [ -f "$1" ] && ! node_file_is_lb "$1"
}

# 节点是否被任意负载均衡节点引用（被引用的成员节点禁止删除）
node_in_any_lb() {
    local file
    for file in "$data/nodes/"*.json; do
        [ -f "$file" ] || continue
        if node_file_is_lb "$file" &&
            "$jq" -e --arg id "$1" '.members | index($id) != null' "$file" >/dev/null 2>&1; then
            return 0
        fi
    done
    return 1
}

enabled=0
udp=1
proxy_local=0
mode=global
work_mode=auto
active=
ports=all
resolver=
china_dns=
# 节点配置目录（配置导入时临时指向待恢复目录）
node_dir=$data/nodes
# 空值统一写成 "-"，否则 read 按空白分词会让后面的字段整体左移（曾把 proxy_mode 读成 china_dns）。
settings_filter='[.enabled, (.udp // 1), (.proxy_local // 0), .mode, (.ports // "all"), (.node | if . == "" then "-" else . end), "-", "-", (.proxy_mode // "auto")] | join(" ")'
if [ -f "$data/settings.json" ]; then
    settings_line=$("$jq" -er "$settings_filter" "$data/settings.json") || {
            echo '{"ok":false,"error":"storage"}'
            exit 1
        }
    read -r enabled udp proxy_local mode ports active resolver china_dns work_mode <<EOF
$settings_line
EOF
elif [ -s "$data/active" ]; then
    active=$(cat "$data/active")
    if node_id "$active"; then enabled=1; fi
fi
case "$mode" in global|blacklist|whitelist) ;; *) mode=global;; esac
case "$work_mode" in auto|gateway|socks) ;; *) work_mode=auto;; esac
[ "$enabled" = 1 ] || enabled=0
[ "$udp" = 0 ] || udp=1
[ "$proxy_local" = 1 ] || proxy_local=0
[ "$ports" = web ] || ports=all
[ "$resolver" != "-" ] || resolver=
[ "$china_dns" != "-" ] || china_dns=
node_id "$active" || active=

# 路由器工作模式：梅林 sw_mode 1=无线路由器（网关），2=中继，3=接入点，4=媒体桥接。
router_mode() {
    local sm=
    [ -r "$run/router-mode" ] && read -r sm < "$run/router-mode"
    case "$sm" in
        1) echo gateway; return ;;
        2|3|4) echo ap; return ;;
    esac
    sm=$(nvram get sw_mode 2>/dev/null)
    printf '%s\n' "$sm" > "$run/router-mode" 2>/dev/null || :
    case "$sm" in
        1) echo gateway ;;
        2|3|4) echo ap ;;
        *) echo unknown ;;
    esac
}

# auto 模式下：网关模式用透明代理，AP/中继/未知模式用 SOCKS，避免在二层桥接下下发无效的 tproxy 规则。
effective_mode() {
    case "$work_mode" in
        gateway|socks) echo "$work_mode" ;;
        *)
            case "$(router_mode)" in
                gateway) echo gateway ;;
                *) echo socks ;;
            esac ;;
    esac
}

# 本次运行实际加载的模式（启动时写入）。路由器的 sw_mode 只在启动时读取一次：
# 华硕固件切换 AP/路由模式必然重启，无需在巡检里反复比对。
runtime_mode() {
    local recorded=
    [ -f "$run/effective-mode" ] && recorded=$(cat "$run/effective-mode")
    case "$recorded" in
        gateway|socks) echo "$recorded" ;;
        *) effective_mode ;;
    esac
}

process_birth() {
    awk '{sub(/^.*\) /, ""); if ($1 != "Z" && $1 != "X") print $20}' "/proc/$1/stat" 2>/dev/null
}

record_process() {
    local birth
    birth=$(process_birth "$2") && [ -n "$birth" ] || return 1
    printf '%s %s\n' "$2" "$birth" > "$1"
}

process_is() {
    local candidate=$1 birth=$2 executable expected
    shift 2
    case "$candidate" in ''|*[!0-9]*) return 1;; esac
    [ -n "$birth" ] && [ "$(process_birth "$candidate")" = "$birth" ] || return 1
    # The firmware can omit /proc/PID/exe for packed executables.
    executable=$(tr '\000' '\n' < "/proc/$candidate/cmdline" 2>/dev/null | head -1)
    for expected do
        [ "$executable" != "$expected" ] || return 0
    done
    return 1
}

running() {
    local birth
    [ -r "$run/pid" ] && read -r pid birth < "$run/pid" &&
        process_is "$pid" "$birth" "$core"
}

stop_runtime() {
    local left=30
    if [ -f "$run/firewall" ]; then activity_note '撤除代理转发与 DNS 接管规则'; fi
    remove_firewall || return 1
    # xl_dns 与 Xray 互不依赖：同时发 TERM 再一起等退出，不再串行各等 3 秒。
    if dns_running; then
        activity_note '停止 xl_dns'
        kill "$dns_pid" 2>/dev/null
    fi
    if running; then
        activity_note '停止当前 Xray 核心'
        kill "$pid" 2>/dev/null
    fi
    while [ "$left" -gt 0 ]; do
        if ! running && ! dns_running; then break; fi
        usleep 100000 2>/dev/null || sleep 1
        left=$((left - 1))
    done
    if running; then kill -KILL "$pid" 2>/dev/null; fi
    if dns_running; then kill -KILL "$dns_pid" 2>/dev/null; fi
    stop_dns
    rm -f "$run/pid" "$run/config.json" "$run/live-pending" "$run/effective-mode" "$run/dns-relay-epoch" "$run/runtime-probe"
}

error_state() {
    printf '%s\n' "$1" > "$run/error"
    return 1
}

# 巡检 cron 由总开关驱动：开则注册，关则注销且不留任何巡检进程。
sync_watch_cron() {
    if [ "${1:-$enabled}" = 1 ]; then
        /usr/sbin/cru a K3XrayWatch '* * * * * /koolshare/k3xray/hook.sh' >/dev/null 2>&1
    else
        /usr/sbin/cru d K3XrayWatch >/dev/null 2>&1
    fi
}

phase_begin() {
    read -r phase_at _ < /proc/uptime
}

phase_end() {
    [ "$logging" = 1 ] || return 0
    local now elapsed
    read -r now _ < /proc/uptime
    elapsed=$(awk -v a="$phase_at" -v b="$now" 'BEGIN {printf "%.2f", b-a}')
    activity_note "$1：${elapsed}s"
}

prepare_rule_lists() {
    local rules=$1 key
    key=$(sha256sum "$rules/gfwlist.gz" "$rules/chnlist.gz") || return 1
    if [ -s "$run/gfw-domains" ] && [ -s "$run/chn-domains" ] &&
        [ "$(cat "$run/rule-lists.key" 2>/dev/null)" = "$key" ]; then return 0; fi
    rm -f "$run/rule-lists.key"
    # The other worker renders the node; decompress serially here to cap concurrency at two.
    if ! { gzip -dc "$rules/gfwlist.gz" > "$run/gfw-domains.new" &&
        gzip -dc "$rules/chnlist.gz" > "$run/chn-domains.new"; } ||
        [ ! -s "$run/gfw-domains.new" ] || [ ! -s "$run/chn-domains.new" ]; then
        rm -f "$run/gfw-domains.new" "$run/chn-domains.new"
        return 1
    fi
    mv -f "$run/gfw-domains.new" "$run/gfw-domains" && mv -f "$run/chn-domains.new" "$run/chn-domains" &&
        printf '%s\n' "$key" > "$run/rule-lists.key"
}

generate() {
    local kind=${2:-global} rules=${3:-$(rules_path)}
    local network=tcp trusted=${6-$resolver} china=${7-$china_dns} bypass=0 lan_socks=0
    local lb_flag=false lb_files= lb_strategy=leastPing m
    [ "$(effective_mode)" = socks ] && lan_socks=1
    if [ "${9:-$proxy_local}" = 1 ]; then bypass=$((bypass_mark)); fi
    if [ "${4:-$udp}" = 1 ]; then network=tcp,udp; fi
    if node_file_is_lb "$1"; then
        # 负载均衡节点：成员必须是 2–8 个存在的普通节点，按成员顺序生成多个出站。
        lb_flag=true
        lb_strategy=$("$jq" -r '.strategy // "leastPing"' "$1" 2>/dev/null) || return 1
        for m in $("$jq" -r '.members[]?' "$1" 2>/dev/null); do
            if node_id "$m" && node_file_is_normal "$node_dir/$m.json"; then
                lb_files="$lb_files $node_dir/$m.json"
            else
                lb_files=
                break
            fi
        done
        [ -n "$lb_files" ] || return 1
    fi
    phase_begin
    local prepared node_ok=0 rules_ok=0
    if [ "$lb_flag" = true ]; then
        # shellcheck disable=SC2086
        ( "$jq" -es --argjson port "$port" --arg network "$network" --arg strategy "$lb_strategy" \
            -f "$root/lb.jq" $lb_files > "$run/base.json" ) & prepared=$!
    else
        ( "$jq" -e --argjson port "$port" --arg network "$network" \
            -f "$root/config.jq" "$1" > "$run/base.json" ) & prepared=$!
    fi
    prepare_rule_lists "$rules" || rules_ok=1
    wait "$prepared" || node_ok=1
    [ "$rules_ok:$node_ok" = 0:0 ] || return 1
    prepare_custom "${8:-$custom_file}" && write_dns_config "$trusted" "$china" "$bypass" "$rules" || return 1
    phase_end '节点与 DNS 规则准备'
    if [ "$kind" != global ] || [ -s "$run/black_domains" ] || [ -s "$run/white_domains" ]; then
        "$jq" -ce --arg mode "$kind" --argjson lb "$lb_flag" --rawfile gfw "$run/gfw-domains" --rawfile chn /dev/null \
            --rawfile black "$run/black_domains" --rawfile white "$run/white_domains" \
            --rawfile route "$rules/chnroute.txt" -f "$root/routing.jq" "$run/base.json" > "$run/routed.json" &&
            mv -f "$run/routed.json" "$run/base.json" || return 1
    fi
    local force=false
    if [ -s "$run/black_ips" ]; then force=true; fi
    "$jq" -ce --argjson dns_port "$dns_port" --argjson socks_port "$socks_port" \
        --argjson lan_socks_port "$lan_socks_port" --argjson lan_socks "$lan_socks" \
        --argjson force "$force" --argjson forced_port "$forced_port" --argjson bypass "$bypass" \
        --argjson lb "$lb_flag" \
        -f "$root/dns.jq" "$run/base.json" > "$run/pending.json"
    local result=$?
    rm -f "$run/base.json"
    return "$result"
}

check_config() {
    generate "$@" 2>"$run/check.log" || return 1
    phase_begin
    "$core" run -test -config "$run/pending.json" >"$run/check.log" 2>&1 || return 1
    phase_end 'Xray 全量配置校验'
}

has_listener() {
    local hex
    hex=$(printf '%04X' "${2:-$port}")
    awk -v port=":$hex" '$2 ~ port "$" && (FILENAME !~ /tcp/ || $4 == "0A") {found=1}
        END {exit !found}' "/proc/net/$1" "/proc/net/${1}6" 2>/dev/null
}

# 一次 awk 检查多个监听（规格形如 "tcp:1F5A udp:1F5A"），比逐个 has_listener
# 少 4-5 次进程创建；status 与每分钟巡检都会走这里。
listeners_open() {
    local files=/proc/net/tcp
    [ -r /proc/net/tcp6 ] && files="$files /proc/net/tcp6"
    [ -r /proc/net/udp ] && files="$files /proc/net/udp"
    [ -r /proc/net/udp6 ] && files="$files /proc/net/udp6"
    awk -v specs="$1" '
        BEGIN { n = split(specs, a, " "); for (i = 1; i <= n; i++) want[a[i]] = 1 }
        {
            split($2, addr, ":")
            key = (FILENAME ~ /tcp/ ? "tcp:" : "udp:") addr[2]
            if (!(key in want)) next
            if (FILENAME ~ /tcp/ && $4 != "0A") next
            found[key] = 1
        }
        END { for (k in want) if (!(k in found)) exit 1 }
    ' $files 2>/dev/null
}

core_listeners_ready() {
    local force=${2:-0} specs
    if [ -z "$2" ] && [ -f "$run/$custom_black_set.owned" ]; then force=1; fi
    specs="tcp:$(printf '%04X' "$port")"
    [ "${1:-$udp}" = 0 ] || specs="$specs udp:$(printf '%04X' "$port")"
    if [ "$force" = 1 ]; then
        specs="$specs tcp:$(printf '%04X' "$forced_port")"
        [ "${1:-$udp}" = 0 ] || specs="$specs udp:$(printf '%04X' "$forced_port")"
    fi
    specs="$specs tcp:$(printf '%04X' "$socks_port")"
    if [ "$(runtime_mode)" = socks ]; then specs="$specs tcp:$(printf '%04X' "$lan_socks_port")"; fi
    listeners_open "$specs"
}

listeners_ready() {
    core_listeners_ready "$@" && dns_ready
}

# K3 Clash 与本插件都接管代理端口与 DNS，同时运行必然冲突。
# 必须精确匹配 mihomo 内核二进制的 argv[0]：ps|grep 会撞上 k3clash 自己的
# 巡检脚本、以及任何含路径字样的诊断命令行，造成「插件没开却提示冲突」。
clash_running() {
    local p argv2
    # pidof 只匹配进程名，不会像遍历 /proc 那样为每个进程 fork 一次 tr/head/sed。
    for p in $(pidof mihomo 2>/dev/null); do
        argv2=$(tr '\000' '\n' < "/proc/$p/cmdline" 2>/dev/null | sed -n 2p)
        case "$argv2" in
            -v|--version|version) continue ;;
        esac
        return 0
    done
    return 1
}

read_conflict() {
    local state=
    [ -r "$conflict_cache" ] && read -r state < "$conflict_cache"
    case "$state" in k3clash|fancyss) echo "$state";; *) echo none;; esac
}

refresh_conflict() {
    local state=none
    if clash_running; then
        state=k3clash
    elif [ "$(dbus get ss_basic_enable 2>/dev/null)" = 1 ]; then
        state=fancyss
    fi
    printf '%s\n' "$state" > "$conflict_cache.new" && mv -f "$conflict_cache.new" "$conflict_cache"
}

other_proxy() {
    [ "$(read_conflict)" != none ]
}

# 当前冲突插件名，供界面置灰提示使用
conflict_plugin() {
    local state
    state=$(read_conflict)
    [ "$state" = none ] || echo "$state"
}

launch_runtime() {
    local attempt=0 limit=64 started_pid proxy_udp=${1:-$udp} proxy_ports=${2:-$ports} proxy_mode=${3:-$mode}
    local force=0 local_proxy=${4:-$proxy_local} dns_started=0
    if [ -s "$run/black_ips" ]; then force=1; fi
    if has_listener tcp || { [ "$proxy_udp" = 1 ] && has_listener udp; } ||
        { [ "$force" = 1 ] && { has_listener tcp "$forced_port" || has_listener udp "$forced_port"; }; } ||
        has_listener tcp "$dns_port" || has_listener udp "$dns_port" ||
        has_listener tcp "$socks_port" || has_listener tcp "$lan_socks_port" ||
        has_listener tcp "$metrics_port"; then
        error_state port
        return 1
    fi
    if ! mv -f "$run/pending.json" "$run/config.json"; then
        stop_runtime
        error_state storage
        return 1
    fi
    activity_note '启动 Xray，等待本机 SOCKS 和代理监听就绪'
    phase_begin
    nohup "$core" run -config "$run/config.json" </dev/null >"$run/service.log" 2>&1 7>&- 8>&- 9>&- &
    started_pid=$!
    if ! record_process "$run/pid" "$started_pid"; then
        kill "$started_pid" 2>/dev/null || :
        stop_runtime
        error_state core
        return 1
    fi
    while [ "$attempt" -lt "$limit" ]; do
        if ! kill -0 "$started_pid" 2>/dev/null; then break; fi
        if running && core_listeners_ready "$proxy_udp" "$force" && has_listener tcp "$metrics_port"; then
            if [ "$dns_started" = 0 ]; then
                phase_end 'Xray 监听就绪'
                activity_note '本机 SOCKS 已就绪，启动 xl_dns'
                phase_begin
                if ! start_dns; then error_state dns_start; break; fi
                dns_started=1
            elif ! dns_running; then
                error_state dns_start
                break
            fi
            if ! dns_ready; then
                attempt=$((attempt + 1))
                usleep 250000 2>/dev/null || sleep 1
                continue
            fi
            phase_end 'xl_dns 监听就绪'
            if [ "$(effective_mode)" = socks ]; then
                activity_note '监听已就绪，SOCKS 模式不接管网关流量'
                rm -f "$run/error"
                echo socks > "$run/effective-mode"
                return 0
            fi
            activity_note '监听已就绪，应用防火墙和 DNS 规则'
            phase_begin
            if add_firewall "$proxy_udp" "$proxy_ports" "$proxy_mode" "$local_proxy" &&
                firewall_ready "$proxy_udp" "$proxy_ports" "$local_proxy"; then
                phase_end '防火墙挂接与核验'
                if [ "$local_proxy" = 1 ]; then activity_note '已启用本机流量代理'; fi
                if [ "$proxy_udp" = 1 ]; then activity_note '已确认 TCP 与 UDP 代理规则生效'
                else activity_note '已确认 TCP 代理生效，UDP 按固件规则转发'; fi
                activity_note '已确认国内和可信 DNS 生效'
                rm -f "$run/error"
                echo gateway > "$run/effective-mode"
                return 0
            fi
            error_state firewall
            break
        fi
        attempt=$((attempt + 1))
        usleep 250000 2>/dev/null || sleep 1
    done
    if [ ! -f "$run/error" ]; then
        if [ "$dns_started" = 1 ] && running && ! dns_ready; then error_state dns_start
        else error_state core; fi
    fi
    stop_runtime
    return 1
}

read_error() {
    cat "$run/error" 2>/dev/null || :
}

switch_runtime() {
    activity_note '检查代理冲突'
    other_proxy && { error_state conflict; return 1; }
    [ -x "$core" ] || { error_state core; return 1; }
    activity_note "准备 Xray $(cat "$root/version") 与分流规则"
    if running; then
        if [ "${quick_switch:-0}" = 1 ] && ! node_file_is_lb "$1"; then
            # 仅切换节点：先用 config.jq + xray -test 单独校验新节点（不到 1 秒），
            # 整份 274KB 配置里除出站外都没变，跳过全量校验省约 6 秒；真起不来仍会回滚。
            activity_note '校验新节点，原代理继续运行'
            if ! "$jq" -ce --argjson port "$port" --arg network tcp -f "$root/config.jq" "$1" \
                > "$run/node-check.json" 2>"$run/check.log" ||
                ! "$core" run -test -config "$run/node-check.json" >"$run/check.log" 2>&1; then
                rm -f "$run/node-check.json"
                error_state config
                return 1
            fi
            rm -f "$run/node-check.json"
            activity_note '生成新配置，原代理继续运行'
            generate "$@" 2>"$run/check.log" || { error_state config; return 1; }
            activity_note '新配置已就绪，开始重新加载'
        else
            activity_note '校验新配置，原代理继续运行'
            check_config "$@" || { error_state config; return 1; }
            activity_note '配置校验通过，开始重新加载'
        fi
    else
        generate "$@" 2>"$run/check.log" || { error_state config; return 1; }
    fi
    changed=1
    if [ -n "$job" ]; then
        case "$action" in options|custom-save|config-import|rules-update) : > "$reply.runtime" ;; esac
    fi
    rm -f "$run/error"
    stop_runtime || { error_state cleanup; return 1; }
    if launch_runtime "${4:-$udp}" "${5:-$ports}" "${2:-$mode}" "${9:-$proxy_local}"; then
        rm -f "$run/core-switch.previous" "$run/core-switch.target"
        return 0
    fi
    return 1
}

# Only called under the runtime lock. Keep DNS, its address sets and hooks intact.
set_relay_epoch() {
    printf '%s\n' "$1" > "$run/dns-relay-epoch.new" && mv -f "$run/dns-relay-epoch.new" "$run/dns-relay-epoch"
}

stop_core_only() {
    local left=30
    if running; then kill "$pid" 2>/dev/null || return 1; fi
    while running && [ "$left" -gt 0 ]; do
        usleep 100000 2>/dev/null || sleep 1
        left=$((left - 1))
    done
    running && return 1
    rm -f "$run/pid"
}

launch_core_only() {
    local started attempt=0
    nohup "$core" run -config "$run/config.json" </dev/null >"$run/service.log" 2>&1 7>&- 8>&- 9>&- &
    started=$!
    if ! record_process "$run/pid" "$started"; then kill "$started" 2>/dev/null || :; return 1; fi
    while [ "$attempt" -lt 64 ]; do
        kill -0 "$started" 2>/dev/null || return 1
        if running && core_listeners_ready && has_listener tcp "$metrics_port"; then return 0; fi
        attempt=$((attempt + 1))
        usleep 250000 2>/dev/null || sleep 1
    done
    return 1
}

runtime_probe() (
    exec 7>&- 8>&- 9>&-
    local birth current target token i=0 np output result=degraded dns_result=degraded
    read -r target birth < "$run/pid" || exit 0
    token=$target-$birth
    if ! ( : > "$run/probe-$token.tx" && : > "$run/probe-$token.rx" ); then exit 0; fi
    trap 'rm -f "$run/probe-$token.tx" "$run/probe-$token.rx"' EXIT
    # SOCKS greeting followed by a CONNECT to a fixed public HTTPS service.
    printf '\005\001\000\005\001\000\003\017www.gstatic.com\001\273' > "$run/probe-$token.tx"
    busybox nc -w 3 127.0.0.1 "$socks_port" < "$run/probe-$token.tx" > "$run/probe-$token.rx" 2>/dev/null &
    np=$!
    while [ "$i" -lt 12 ]; do
        current=$(busybox hexdump -n 5 -v -e '5/1 "%02x"' "$run/probe-$token.rx" 2>/dev/null)
        case "$current" in 0500050000*) result=ok; break;; 050005*) [ "${#current}" -lt 10 ] || break;; esac
        kill -0 "$np" 2>/dev/null || break
        usleep 250000 2>/dev/null || sleep 1
        i=$((i+1))
    done
    kill "$np" 2>/dev/null || :
    wait "$np" 2>/dev/null || :
    for i in 1 2; do
        process_is "$target" "$birth" "$core" || exit 0
        if output=$("$root/dnsclient" -4 -q -p "$dns_port" -t 5 -i 1 @127.0.0.1 "k3-$token-$$-$i.1.1.1.1.sslip.io" 2>/dev/null) && [ "$output" = 1.1.1.1 ]; then
            dns_result=ok
            break
        fi
    done
    process_is "$target" "$birth" "$core" || exit 0
    printf '%s %s %s %s\n' "$target" "$birth" "$result" "$dns_result" > "$run/runtime-probe.$$.new" &&
        mv -f "$run/runtime-probe.$$.new" "$run/runtime-probe"
)

queue_runtime_probe() {
    runtime_probe </dev/null >/dev/null 2>&1 &
}

can_switch_core_only() {
    [ "$action" = select ] && [ "$enabled" = 1 ] && [ ! -e "$run/core-switch.previous" ] &&
        [ ! -e "$run/live-pending" ] && [ -s "$run/config.json" ] &&
        running && listeners_ready && has_listener tcp "$metrics_port" && dns_upstream_current && ! other_proxy &&
        [ "$(runtime_mode)" = "$(effective_mode)" ] && ! node_file_is_lb "$data/nodes/$active.json" &&
        { [ "$(runtime_mode)" != gateway ] || firewall_fast_ok; }
}

restore_core_only() {
    [ -s "$run/core-switch.previous" ] || return 1
    set_relay_epoch "switching:restore:$$" && stop_core_only &&
        cp "$run/core-switch.previous" "$run/core-switch.next" &&
        mv -f "$run/core-switch.next" "$run/config.json" && launch_core_only &&
        set_relay_epoch "ready:$(cat "$run/pid")" || return 1
    rm -f "$run/core-switch.previous" "$run/core-switch.target"
    activity_note '已恢复原 Xray，DNS 和防火墙保持运行'
}

switch_core_only() {
    local network=tcp
    [ "$udp" != 1 ] || network=tcp,udp
    phase_begin
    "$jq" -ce --argjson port "$port" --arg network "$network" -f "$root/config.jq" "$1" > "$run/node-check.json" 2>"$run/check.log" &&
        "$core" run -test -config "$run/node-check.json" >"$run/check.log" 2>&1 &&
        "$jq" -ce --slurpfile node "$run/node-check.json" '
            ($node[0].outbounds[0] | select(.tag == "node")) as $next |
            if ([.outbounds[] | select(.tag == "node")] | length) != 1 then error("unexpected outbounds")
            else .outbounds |= map(if .tag == "node" then
                (if .streamSettings.sockopt.mark != null then
                    .streamSettings.sockopt.mark as $mark | $next | .streamSettings.sockopt.mark=$mark
                 else $next end)
                else . end) end
        ' "$run/config.json" > "$run/core-switch.next" || {
            rm -f "$run/node-check.json" "$run/core-switch.next"; error_state config; return 1;
        }
    rm -f "$run/node-check.json"
    phase_end '新节点预检与出站替换准备'
    printf '%s\n' "$2" > "$run/core-switch.target" && cp "$run/config.json" "$run/core-switch.previous.new" &&
        mv -f "$run/core-switch.previous.new" "$run/core-switch.previous" || { error_state storage; return 1; }
    activity_note '仅重启 Xray，保留 DNS 和防火墙'
    phase_begin
    if set_relay_epoch "switching:$$" && stop_core_only &&
        mv -f "$run/core-switch.next" "$run/config.json" && launch_core_only &&
        set_relay_epoch "ready:$(cat "$run/pid")"; then
        phase_end '停止旧核心至新核心监听就绪'
        return 0
    fi
    if ! restore_core_only; then
        changed=1
        rollback_runtime
        rm -f "$run/core-switch.previous" "$run/core-switch.target"
    fi
    error_state core
}

rollback_runtime() {
    local failure
    failure=$(read_error)
    if [ "${changed:-0}" = 1 ]; then
        if stop_runtime && [ "$enabled" = 1 ] && [ -f "$data/nodes/$active.json" ]; then
            activity_note '尝试恢复此前生效的配置'
            if switch_runtime "$data/nodes/$active.json" "$mode" "$(rules_path)"; then
                activity_note '此前生效的配置已恢复'
            else
                activity_note '此前生效的配置恢复失败'
            fi
        fi
    fi
    error_state "${failure:-storage}"
}

settings_json() {
    "$jq" -cn --argjson enabled "$1" --arg node "$2" --arg mode "$3" \
        --argjson udp "$4" --arg ports "$5" --arg dns "$6" --arg china_dns "$7" --argjson proxy_local "$8" \
        --arg proxy_mode "$9" \
        '{$enabled,$node,$mode,$udp,$ports,kernel:"xwt",$dns,$china_dns,$proxy_local,$proxy_mode}'
}

apply_live_options() {
    # The Xray configuration and listener addresses are identical for these changes.
    if [ "$1" != "$ports" ] && [ "$(runtime_mode)" = gateway ]; then
        activity_note '更新新连接的接管端口'
        apply_firewall "$udp" "$1" "$mode" "$proxy_local" || { error_state firewall; return 1; }
    fi
    if [ "$2" != "$resolver" ] || [ "$3" != "$china_dns" ]; then
        activity_note '更新 DNS 设置'
        refresh_dns "$2" "$3" || { error_state dns_start; return 1; }
    fi
    activity_note '设置已应用，Xray 保持运行'
}

restore_live_options() {
    local failed=0
    if [ "$1" != "$ports" ] && [ "$(runtime_mode)" = gateway ]; then
        apply_firewall "$udp" "$ports" "$mode" "$proxy_local" || failed=1
    fi
    if [ "$2" != "$resolver" ] || [ "$3" != "$china_dns" ]; then refresh_dns "$resolver" "$china_dns" || failed=1; fi
    if [ "$failed" = 0 ]; then rm -f "$run/live-pending"; return 0; fi
    activity_note '局部恢复未完成，巡检将按已保存的设置重试'
}

apply_settings() {
    local next_enabled=$1 next_active=$2 next_mode=$3 next_udp=${4:-$udp}
    local next_ports=${5:-$ports} next_dns=${6-$resolver} next_china=${7-$china_dns} next_local=${8:-$proxy_local}
    local next_work=${9:-$work_mode} previous_work=$work_mode
    case "$next_work" in auto|gateway|socks) ;; *) next_work=$work_mode;; esac
    changed=0
    if [ -n "$next_active" ]; then
        node_id "$next_active" && [ -f "$data/nodes/$next_active.json" ] ||
            { error_state missing; return 1; }
    elif [ "$next_enabled" = 1 ]; then
        error_state missing
        return 1
    fi
    settings_json "$next_enabled" "$next_active" "$next_mode" "$next_udp" "$next_ports" "$next_dns" "$next_china" "$next_local" "$next_work" > "$data/settings.new" ||
        { error_state storage; return 1; }
    local live=0
    # 仅重启 Xray 的快速切换只适用于「普通节点 → 普通节点」：进出负载均衡节点
    # 时出站结构会变化（tag node ↔ lb-0..N + balancer），必须走完整切换。
    if [ "$next_enabled" = 1 ] && [ "$next_active" != "$active" ] && can_switch_core_only &&
        ! node_file_is_lb "$data/nodes/$next_active.json"; then
        live=2
        if ! switch_core_only "$data/nodes/$next_active.json" "$next_active"; then
            rm -f "$data/settings.new"
            return 1
        fi
    elif [ "$action" = options ] && [ "$next_enabled:$enabled" = 1:1 ] && [ "$next_work" = "$work_mode" ] &&
        [ "$next_active:$next_mode:$next_udp:$next_local" = "$active:$mode:$udp:$proxy_local" ] &&
        running && core_listeners_ready && ! other_proxy; then
        live=1
        : > "$run/live-pending" || { rm -f "$data/settings.new"; error_state storage; return 1; }
        if ! apply_live_options "$next_ports" "$next_dns" "$next_china"; then
            restore_live_options "$next_ports" "$next_dns" "$next_china"
            rm -f "$data/settings.new"
            return 1
        fi
    elif [ "$next_enabled" = 1 ]; then
        work_mode=$next_work
        if ! switch_runtime "$data/nodes/$next_active.json" "$next_mode" "$(rules_path)" \
            "$next_udp" "$next_ports" "$next_dns" "$next_china" "" "$next_local"; then
            work_mode=$previous_work
            rm -f "$data/settings.new"
            rollback_runtime
            return 1
        fi
    elif ! stop_runtime; then
        rm -f "$data/settings.new"
        error_state cleanup
        return 1
    elif [ "$enabled" = 1 ]; then
        changed=1
    fi
    if ! mv -f "$data/settings.new" "$data/settings.json"; then
        error_state storage
        work_mode=$previous_work
        if [ "$live" = 1 ]; then restore_live_options "$next_ports" "$next_dns" "$next_china"
        elif [ "$live" = 2 ]; then
            if ! restore_core_only; then changed=1; rollback_runtime; fi
        else rollback_runtime; fi
        return 1
    fi
    work_mode=$next_work
    if [ "$live" = 2 ]; then
        rm -f "$run/core-switch.previous" "$run/core-switch.target"
    fi
    if [ "$next_enabled" = 1 ] && { [ "$live" = 2 ] || [ "$changed" = 1 ]; }; then
        queue_runtime_probe
    fi
    rm -f "$data/active" "$run/error" "$run/live-pending"
    sync_watch_cron "$next_enabled"
    if [ "$next_enabled" = 1 ]; then
        ( exec 8>&-; "$root/control.sh" update-check >/dev/null 2>&1 ) &
    fi
    if [ "$next_enabled" = 0 ]; then
        # 总开关关闭 = 零残留：采样器/心跳/缓存一律清掉，页面开着也不许复活。
        local _lp
        [ -r "$run/live.pid" ] && read -r _lp _ < "$run/live.pid"
        case "$_lp" in ''|*[!0-9]*) ;; *) kill "$_lp" 2>/dev/null ;; esac
        rm -f "$run/live.pid" "$run/live.beat" "$run/live.json" "$run/rates" "$run/live-req"
        rm -f "$run/update-check.ts" "$run/update-info.json" "$run/update-dl.pid" "$run/update-dl.id" "$run/update-dl.error"
    fi
    if [ "$next_enabled" = 0 ] && [ "$action" != stop ]; then
        activity_note '代理处于关闭状态，设置将在启用时生效'
    fi
}

# 巡检每分钟一次，而 iptables-save 在这台机器上约 1 秒，占掉巡检九成开销。
# 稳态用 -C 逐条核对钩子与路由/ipset（毫秒级），完整快照比对每 10 分钟做一次，
# 轻量检查发现异常时立即升级为完整比对。
firewall_fast_ok() {
    local lan
    [ -s "$run/fw.expected" ] || return 1
    routing_ready || return 1
    dns_sets_ready || return 1
    read -r lan < "$run/firewall" 2>/dev/null || return 1
    iptables -t mangle -C PREROUTING -i "$lan" -j "$chain" >/dev/null 2>&1 || return 1
    iptables -t nat -C PREROUTING -j "$dns_chain" >/dev/null 2>&1 || return 1
    iptables -t nat -C PREROUTING -m mark --mark "$mark" -j ACCEPT >/dev/null 2>&1 || return 1
    iptables -C INPUT -j "$input" >/dev/null 2>&1 || return 1
    if grep -q -- "-A OUTPUT -j $output\$" "$run/fw.expected"; then
        iptables -t mangle -C OUTPUT -j "$output" >/dev/null 2>&1 || return 1
        iptables -t mangle -C PREROUTING -i lo -m mark --mark "$mark" -j "$chain" >/dev/null 2>&1 || return 1
        iptables -C "$input" -i lo -m mark --mark "$mark" -j ACCEPT >/dev/null 2>&1 || return 1
    fi
    return 0
}

firewall_verified() {
    local now last
    firewall_fast_ok || return 1
    read -r now _ < /proc/uptime || return 1
    now=${now%%.*}
    last=$(cat "$run/fw-verify.ts" 2>/dev/null)
    case "$last" in ''|*[!0-9]*) last=0 ;; esac
    [ $((now - last)) -lt 600 ] && return 0
    firewall_ready || return 1
    printf '%s\n' "$now" > "$run/fw-verify.ts" 2>/dev/null || :
}

health_issue() {
    if [ -s "$run/core-switch.previous" ]; then echo core-switch
    elif ! running; then echo core
    elif ! core_listeners_ready; then echo listener
    elif [ -f "$run/live-pending" ]; then echo pending
    elif ! dns_ready; then echo dns
    elif ! dns_upstream_current; then echo upstream
    elif [ "$(runtime_mode)" = gateway ] && ! firewall_verified; then echo firewall
    fi
}

reconcile() {
    local issue
    if [ "$enabled" != 1 ] || [ ! -f "$data/nodes/$active.json" ]; then
        stop_runtime
        return
    fi
    # 互斥只在启动阶段检查（switch_runtime 里的『检查代理冲突』）。
    # 巡检里不再轮询：对方的短命进程会造成误判，把本插件误杀。
    # 路由器工作模式只在启动时读取，这里不再比对 sw_mode：切换 AP/路由模式必然重启，
    # 重启后由 start 重新判定并生成对应配置。
    if [ "$(runtime_mode)" != gateway ] && [ -f "$run/firewall" ]; then
        begin_activity
        activity_note 'SOCKS 模式不需要透明代理规则，正在撤除'
        remove_firewall || { error_state firewall; return 1; }
    fi
    issue=$(health_issue)
    [ -n "$issue" ] || return 0
    sleep 1
    issue=$(health_issue)
    [ -n "$issue" ] || return 0
    if [ "$logging" != 1 ]; then begin_activity; fi
    case "$issue" in
        core-switch)
            local target
            read -r target < "$run/core-switch.target" || target=
            if [ "$target" = "$active" ]; then
                if ! { running && core_listeners_ready && has_listener tcp "$metrics_port"; }; then
                    switch_runtime "$data/nodes/$active.json" "$mode" "$(rules_path)" || return 1
                fi
                rm -f "$run/core-switch.previous" "$run/core-switch.target"
            elif ! restore_core_only; then
                switch_runtime "$data/nodes/$active.json" "$mode" "$(rules_path)" || return 1
                rm -f "$run/core-switch.previous" "$run/core-switch.target"
            fi
            queue_runtime_probe
            return 0 ;;
        core|listener)
            if [ "$issue" = core ]; then activity_note 'Xray 进程已退出，重新启动'
            else activity_note '复查确认 Xray 监听端口缺失，重新加载'; fi
            switch_runtime "$data/nodes/$active.json" "$mode" "$(rules_path)"
            return $? ;;
        dns|upstream)
            if [ "$issue" = upstream ]; then activity_note '宽带 DNS 已变化，更新 xl_dns'
            else activity_note 'xl_dns 进程或监听异常，恢复 DNS'; fi
            refresh_dns "$resolver" "$china_dns" || { error_state dns_start; return 1; } ;;
    esac
    if [ "$issue" = pending ]; then
        activity_note '上次保存被中断，恢复已保存的 DNS 和接管端口'
        refresh_dns "$resolver" "$china_dns" || { error_state dns_start; return 1; }
    fi
    if [ "$(runtime_mode)" = gateway ] && { [ "$issue" = pending ] || ! firewall_ready; }; then
        if ! routing_ready; then activity_note '代理使用的策略路由缺失，正在修复'
        elif ! dns_sets_ready; then activity_note 'DNS 分流地址表缺失，正在恢复'
        elif [ "$issue" != pending ]; then activity_note '代理防火墙规则与生效记录不一致，正在修复'; fi
        apply_firewall "$udp" "$ports" "$mode" "$proxy_local" || { error_state firewall; return 1; }
    fi
    activity_note '局部恢复完成，Xray 保持运行'
    rm -f "$run/error" "$run/live-pending"
}

save_node() {
    local id=$1 payload=$2 fingerprint file comparison=connection reload=false connection_changed=true
    case "$payload" in ''|*[!A-Za-z0-9+/=]*) error_state config; return 1;; esac
    [ "${#payload}" -le 8192 ] || { error_state size; return 1; }
    if [ "$id" = new ]; then
        id=$(tr -d '-' < /proc/sys/kernel/random/uuid)
    else
        node_id "$id" && [ -f "$data/nodes/$id.json" ] ||
            { error_state missing; return 1; }
        node_file_is_lb "$data/nodes/$id.json" && { error_state request; return 1; }
    fi
    node_id "$id" || return 1
    printf '%s' "$payload" | base64 -d > "$run/node.in" ||
        { error_state config; return 1; }
    "$jq" -ces 'if length == 1 and (.[0] | type == "object") then .[0] else error("malformed node") end' \
        "$run/node.in" > "$run/node.json" 2>"$run/check.log" ||
        { error_state config; return 1; }
    if [ "$action" = sub-import ]; then
        fingerprint=$("$jq" -cS 'del(.name)' "$run/node.json") || return 1
        for file in "$data/nodes/"*.json; do
            [ -f "$file" ] || continue
            if [ "$("$jq" -cS 'del(.name)' "$file")" = "$fingerprint" ]; then
                echo '{"ok":true,"duplicate":true}'
                return 0
            fi
        done
    fi
    if [ "$1" = new ] && [ "$(find "$data/nodes" -name '*.json' | wc -l)" -ge "$node_limit" ]; then
        error_state limit; return 1
    fi
    changed=0
    if [ "$1" != new ]; then
        comparison=$("$jq" -rs '
            if length != 2 then "connection"
            elif .[0] == .[1] then "same"
            elif (.[0]|del(.name)) == (.[1]|del(.name)) then "name"
            else "connection" end' "$data/nodes/$id.json" "$run/node.json" 2>/dev/null) || comparison=connection
    fi
    if [ "$comparison" = same ]; then
        "$jq" -cn --arg id "$id" '{ok:true,$id,connection_changed:false,runtime:false}'
        return $?
    fi
    if [ "$comparison" = connection ] && [ "$enabled" = 1 ] &&
        { [ "$id" = "$active" ] || node_in_any_lb "$id"; }; then
        reload=true
    else
        # Validate a stored node without building the router's live rules and DNS configuration.
        "$jq" -ce --argjson port "$port" --arg network tcp -f "$root/config.jq" \
            "$run/node.json" > "$run/pending.json" 2> "$run/check.log" || { error_state config; return 1; }
        if [ "$comparison" = name ]; then
            connection_changed=false
        elif ! "$core" run -test -config "$run/pending.json" > "$run/check.log" 2>&1; then
            error_state config
            return 1
        fi
    fi
    cp "$run/node.json" "$data/nodes/.new" || { error_state storage; return 1; }
    if [ "$reload" = true ]; then
        # 生效中的节点（当前单节点，或当前负载均衡节点的成员）：先落盘再重载，
        # 负载均衡配置从节点目录读取全部成员；失败则恢复旧文件并回滚运行时。
        rm -f "$run/node.prev"
        if [ -f "$data/nodes/$id.json" ]; then cp -p "$data/nodes/$id.json" "$run/node.prev" || :; fi
        if ! mv -f "$data/nodes/.new" "$data/nodes/$id.json"; then
            error_state storage
            rollback_runtime
            return 1
        fi
        if ! switch_runtime "$data/nodes/$active.json" "$mode" "$(rules_path)"; then
            if [ -f "$run/node.prev" ]; then mv -f "$run/node.prev" "$data/nodes/$id.json"
            else rm -f "$data/nodes/$id.json"; fi
            rollback_runtime
            return 1
        fi
        rm -f "$run/node.prev"
    elif ! mv -f "$data/nodes/.new" "$data/nodes/$id.json"; then
        error_state storage
        rollback_runtime
        return 1
    fi
    "$jq" -cn --arg id "$id" --argjson connection_changed "$connection_changed" --argjson runtime "$reload" \
        '{ok:true,$id,$connection_changed,$runtime}'
}

lb_save_node() {
    local id=$1 name_b64=$2 strategy=$3 members_csv=$4
    local name tmp=$run/lb-node.json members= m members_in lb_files= count=0 is_new=0 reload=false
    case "$name_b64" in ''|*[!A-Za-z0-9+/=]*) error_state config; return 1;; esac
    [ "${#name_b64}" -le 1024 ] || { error_state size; return 1; }
    name=$(printf '%s' "$name_b64" | base64 -d 2>/dev/null) || { error_state config; return 1; }
    case "$strategy" in leastPing|leastLoad|random|roundRobin) ;; *) error_state request; return 1;; esac
    if [ "$id" = new ]; then
        is_new=1
        id=$(tr -d '-' < /proc/sys/kernel/random/uuid)
        node_id "$id" || { error_state storage; return 1; }
        [ ! -e "$data/nodes/$id.json" ] || { error_state storage; return 1; }
    else
        node_id "$id" || { error_state missing; return 1; }
        node_file_is_lb "$data/nodes/$id.json" || { error_state missing; return 1; }
    fi
    # 成员：2–8 个互不相同的普通节点（不允许嵌套负载均衡节点）
    members_in=$(printf '%s' "$members_csv" | tr ',' ' ')
    for m in $members_in; do
        node_id "$m" || { error_state lb_pool; return 1; }
        case " $members " in *" $m "*) error_state lb_pool; return 1;; esac
        node_file_is_normal "$data/nodes/$m.json" || { error_state lb_pool; return 1; }
        members="${members:+$members }$m"
        count=$((count + 1))
        [ "$count" -le 8 ] || { error_state lb_pool; return 1; }
    done
    [ "$count" -ge 2 ] || { error_state lb_pool; return 1; }
    "$jq" -nce --arg name "$name" --arg strategy "$strategy" --arg members "$members" '
        ($name | gsub("^\\s+|\\s+$"; "")) as $n |
        if ($n | type == "string" and length > 5 and length <= 96 and startswith("负载均衡-") and (test("[\\x00-\\x1f\\x7f]") | not))
        then {kind:"lb", name:$n, strategy:$strategy,
              members:($members | split(" ") | map(select(length > 0)))}
        else error("bad name") end' > "$tmp" 2>"$run/check.log" || { rm -f "$tmp"; error_state lb_name; return 1; }
    for m in $members; do lb_files="$lb_files $data/nodes/$m.json"; done
    # shellcheck disable=SC2086
    if ! "$jq" -es --argjson port "$port" --arg network tcp,udp --arg strategy "$strategy" \
            -f "$root/lb.jq" $lb_files > "$run/lb-check.json" 2>"$run/check.log" ||
        ! "$core" run -test -config "$run/lb-check.json" > "$run/check.log" 2>&1; then
        rm -f "$run/lb-check.json" "$tmp"
        error_state config
        return 1
    fi
    rm -f "$run/lb-check.json"
    if [ "$is_new" = 0 ]; then
        if cmp -s "$tmp" "$data/nodes/$id.json"; then
            rm -f "$tmp"
            "$jq" -cn --arg id "$id" '{ok:true,$id,changed:false,runtime:false}'
            return $?
        fi
        # 名称变化不影响运行时配置；策略或成员变化且该节点正在生效时需要重载
        if [ "$id" = "$active" ] && [ "$enabled" = 1 ]; then
            if ! "$jq" -es 'length==2 and ((.[0] | del(.name)) == (.[1] | del(.name)))' \
                "$data/nodes/$id.json" "$tmp" >/dev/null; then
                reload=true
            fi
        fi
    fi
    if [ "$reload" = true ]; then
        cp -p "$data/nodes/$id.json" "$run/lb-node.prev" || { rm -f "$tmp"; error_state storage; return 1; }
        if ! mv -f "$tmp" "$data/nodes/$id.json"; then
            rm -f "$run/lb-node.prev" "$tmp"
            error_state storage
            rollback_runtime
            return 1
        fi
        if ! switch_runtime "$data/nodes/$id.json" "$mode" "$(rules_path)"; then
            mv -f "$run/lb-node.prev" "$data/nodes/$id.json"
            rollback_runtime
            return 1
        fi
        rm -f "$run/lb-node.prev"
    elif ! mv -f "$tmp" "$data/nodes/$id.json"; then
        rm -f "$tmp"
        error_state storage
        rollback_runtime
        return 1
    fi
    rm -f "$run/error"
    "$jq" -cn --arg id "$id" --argjson runtime "$reload" '{ok:true,$id,changed:true,$runtime}'
}

core_version() {
    local key cached_key cached_version banner ver cache=$run/core-version.cache
    [ -x "$core" ] || return 1
    key=$(LC_ALL=C ls -Lidlc "$core" 2>/dev/null) || return 1
    if [ -r "$cache" ]; then
        { IFS= read -r cached_key && IFS= read -r cached_version; } < "$cache" &&
            [ "$key" = "$cached_key" ] && [ ! "$core" -nt "$cache" ] && [ -n "$cached_version" ] &&
            { printf '%s\n' "$cached_version"; return 0; }
    fi
    banner=$("$core" version 2>/dev/null) || return 1
    ver=$(printf '%s\n' "$banner" | awk 'NR==1 && $1=="Xray" && $2 ~ /^[0-9]+\.[0-9]+\.[0-9]+([+.-][A-Za-z0-9.+-]+)?$/ {print $2}')
    [ -n "$ver" ] || return 1
    if [ "$key" = "$(LC_ALL=C ls -Lidlc "$core" 2>/dev/null)" ]; then
        { printf '%s\n%s\n' "$key" "$ver" > "$cache.new" && mv -f "$cache.new" "$cache"; } 2>/dev/null || :
    fi
    printf '%s\n' "$ver"
}

status_json() {
    local up=false effective conflict=false conflict_by= xray_version probe_pid probe_birth socks_probe=unknown dns_probe_state=unknown
    if [ -r "$run/runtime-probe" ] && read -r probe_pid probe_birth socks_probe dns_probe_state < "$run/runtime-probe"; then
        if ! process_is "$probe_pid" "$probe_birth" "$core"; then socks_probe=unknown; dns_probe_state=unknown; fi
    fi
    xray_version=$(core_version) || xray_version=—
    # 显示本次运行实际生效的模式；未运行时回落到按 sw_mode 推算的目标模式。
    effective=$(runtime_mode)
    if running && listeners_ready; then up=true; fi
    conflict_by=$(read_conflict)
    [ "$conflict_by" = none ] || conflict=true
    "$jq" -cn --argjson running "$up" --arg active "$active" --arg mode "$mode" \
        --argjson enabled "$enabled" --argjson udp "$udp" --argjson proxy_local "$proxy_local" \
        --arg ports "$ports" --arg dns "$resolver" --arg china_dns "$china_dns" \
        --arg proxy_mode "$work_mode" --arg router_mode "$(router_mode)" --arg effective_mode "$effective" \
        --argjson lan_socks_port "$lan_socks_port" \
        --arg default_trust_dns "$default_trust_dns" --arg default_china_dns "$default_china_dns" \
        --arg error "$(read_error)" --arg version "$xray_version" \
        --arg plugin_version "$(dbus get softcenter_module_k3xray_version 2>/dev/null)" \
        --argjson conflict "$conflict" \
        --arg conflict_by "$conflict_by" --arg socks_probe "$socks_probe" --arg dns_probe "$dns_probe_state" \
        '{ok:true,probe:{socks:$socks_probe,dns:$dns_probe},running:$running,active:$active,enabled:($enabled == 1),udp:($udp == 1),proxy_local:($proxy_local == 1),
          $mode,$ports,kernel:"xwt",$dns,$china_dns,$error,$version,$plugin_version,$conflict,$conflict_by,kernels:{xwt:$version},
          $proxy_mode,$router_mode,$effective_mode,$lan_socks_port,
          dns_defaults:{trust:$default_trust_dns,china:$default_china_dns}}'
}

valid_dns() {
    [ -z "$1" ] && return 0
    "$jq" -en --arg dns "$1" --argjson max "${2:-1}" --arg allow_wan "${3:-0}" '
        def ipv4: test("^[0-9]{1,3}(\\.[0-9]{1,3}){3}\\z") and
            (split(".") | all(.[]; (tonumber >= 0 and tonumber < 256)));
        def hostname: if test("^[0-9.]+$") then ipv4 else
            (rtrimstr(".") | split(".") | all(.[]; test("^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$"))) end;
        def endpoint:
            [capture("^(?<scheme>https|tcp|udp)://(?<host>[A-Za-z0-9.-]+)(:(?<port>[0-9]{1,5}))?(?<path>/[A-Za-z0-9._/-]*)?\\z") |
                (.port == null or (.port | tonumber | . > 0 and . <= 65535)) and
                (if .scheme == "https" then (.host | hostname) else .path == null and (.host | ipv4) end)] | any;
        def valid: (. == "wan" and $allow_wan == "1") or ipv4 or (length <= 192 and endpoint);
        $dns | split(",") | length <= $max and all(.[]; valid)
    ' >/dev/null 2>&1
}

apply_rules() {
    local old next file source stage=${rules_stage:-$run/rules-stage}
    old=$(rules_path)
    if [ "$action" = rules-apply ]; then
        local old_hash new_hash hashes='[.gfwlist.sha256,.chnlist.sha256,.chnroute.sha256]'
        old_hash=$("$jq" -c "$hashes" "$old/rules.json.js") &&
            new_hash=$("$jq" -c "$hashes" "$stage/rules.json.js") || { job_error=rules_verify; return 1; }
        if [ "$old_hash" = "$new_hash" ]; then
            activity_note '三项规则均为最新'
            rules_result=current
            return 0
        fi
    fi
    activity_note '保存已校验的新规则'
    next="rules-$(date +%s)-$$"
    mkdir "$data/$next" || { job_error=storage; return 1; }
    changed=0
    for file in gfwlist.gz chnlist.gz chnroute.txt rules.json.js; do
        source=$stage/$file
        if [ "$action" = rules-update ] && [ "$file" != rules.json.js ] && [ ! -f "$source" ]; then
            source=$old/$file
        fi
        cp "$source" "$data/$next/$file" || { job_error=storage; break; }
    done
    if [ -z "$job_error" ]; then
        if ! printf '%s\n' "$next" > "$data/rules-current.new"; then
            job_error=storage
        elif [ "${rules_payload_changed:-1}" = 0 ] || [ "$enabled" = 0 ] ||
            switch_runtime "$data/nodes/$active.json" "$mode" "$data/$next"; then
            if mv -f "$data/rules-current.new" "$data/rules-current"; then
                if [ "$old" != "$root/rules" ]; then remove_rules "$old"; fi
                rules_result=applied
                activity_note '新规则已生效'
                return 0
            fi
            job_error=storage
        fi
    fi
    rm -f "$data/rules-current.new"
    remove_rules "$data/$next"
    rollback_runtime
}

list_node_page() {
    local page=${1:-1}
    case "$page" in ''|*[!0-9]*) error_state request; return 1;; esac
    [ "${#page}" -le 3 ] || { error_state request; return 1; }
    set -- "$data/nodes/"*.json
    [ -f "$1" ] || set -- /dev/null
    "$jq" -cn --arg requested "$page" --arg active "$active" '
        [inputs | (input_filename | split("/") | last | rtrimstr(".json")) as $id |
            if .kind == "lb" then
                {$id, name, kind:"lb", strategy, members, member_count:(.members | length)}
            else
                {$id, name, kind:"node", protocol, transport, address, port}
            end] | sort_by(.name,.id) as $nodes |
        ($nodes | length) as $total |
        ([1, ($total / 20 | ceil)] | max) as $pages |
        ([$pages, ([1, ($requested | tonumber)] | max)] | min) as $page |
        (($page-1)*20) as $start |
        {ok:true,$page,$pages,$total,first:($nodes[0].id // ""),
            active_node:([$nodes[] | select(.id==$active)][0] // null),
            nodes:$nodes[$start:$start+20]}
    ' "$@"
}

# 自更新：校验浏览器上传的离线包（GitHub release 的 tar.gz），解包后在
# 后台执行包内 install.sh。完整流程见 update-apply 分支注释。
update_limit=67108864

update_apply() {
    local id=$1 size=$2 upload stage inode
    case "$id" in ''|*[!0-9]*) error_state update; return 1 ;; esac
    case "$size" in ''|*[!0-9]*) error_state update; return 1 ;; esac
    upload=/tmp/upload/k3xray-update-$id.tar.gz
    stage=/tmp/k3xray-update-$id
    [ "$size" -gt 0 ] && [ "$size" -le "$update_limit" ] || { error_state update; return 1; }
    # /_upload 落盘的文件必须原样存在（大小一致、非软链），且 gzip 流可读。
    [ -f "$upload" ] && [ ! -L "$upload" ] &&
        [ "$size" = "$(wc -c < "$upload" | tr -d ' ')" ] || { error_state update; return 1; }
    tar -tzf "$upload" >/dev/null 2>&1 || { error_state update; return 1; }
    rm -rf "$stage"
    mkdir -p "$stage" || { error_state storage; return 1; }
    tar -xzf "$upload" -C "$stage" 2>/dev/null || { error_state update; return 1; }
    # 官方离线包按 Koolshare 惯例多包一层：顶层 k3xray/ 是包根（install.sh
    # 在里面），里面又有一个同名 k3xray/ 放插件代码。目标布局是 install.sh
    # 与插件目录都在 stage 根。注意两层同名，不能整体 rename（目标是 cwd
    # 自己，rename 报 Directory not empty），只能逐项搬。
    if [ ! -f "$stage/install.sh" ] && [ -f "$stage/k3xray/install.sh" ]; then
        pkg=$stage/k3xray
        for entry in "$pkg"/.[!.]* "$pkg"/*; do
            case ${entry##*/} in k3xray) continue ;; esac
            mv "$entry" "$stage/" 2>/dev/null
        done
        for entry in "$pkg"/k3xray/.[!.]* "$pkg"/k3xray/*; do
            mv "$entry" "$stage/k3xray/" 2>/dev/null
        done
        rmdir "$pkg/k3xray" "$pkg" 2>/dev/null || true
    fi
    # 清单至少要有安装器和主控制脚本，防止拿别的 tar 包把插件覆盖坏。
    # 混合布局：install.sh 在根、插件代码在 k3xray/；摊平后的官方包：
    # 两者都在根。
    [ -f "$stage/install.sh" ] || { rm -rf "$stage"; error_state update; return 1; }
    [ -f "$stage/k3xray/control.sh" ] || [ -f "$stage/control.sh" ] || {
        rm -rf "$stage"; error_state update; return 1;
    }
    chmod 755 "$stage/install.sh" 2>/dev/null || true
    rm -f "$run/update-install.log"
    # update.lock 挡住 hook.sh 的 watch：安装期间别把代理拉起来，新旧文件
    # 混跑比停机几十秒难受得多。装完由下面的清理段删除。
    : > "$run/update.lock"
    (
        sh "$stage/install.sh" > "$run/update-install.log" 2>&1 < /dev/null
        rc=$?
        rm -rf "$stage" "$run/update.lock"
        echo "installer exit=$rc" >> "$run/update-install.log"
    # 关键：必须关掉继承来的 fd（8=activity.lock、9=worker 互斥锁、7=杂项），
    # 否则安装器带着这把排它锁去跑 install.sh，install.sh 里 control.sh stop
    # 再 flock 同一把锁就死锁（install.sh 等 stop，stop 等锁，锁在祖父进程）。
    # 同时 </dev/null 脱离 stdin，避免卡住 api 层的命令替换管道。
    ) 7>&- 8>&- 9>&- &
    echo $! > "$run/update.pid"
    "$jq" -cn '{ok:true,started:true}'
}

# ---- 插件自更新：检查与下载（路由器端执行，流量经透明代理按分流走） ----
gh_fetch() {
    # $1=URL $2=输出文件 $3=最长秒数。github 相关域名在分流名单内，
    # 本机出站被透明代理接管（proxy_local=1），无需给 curl 配代理参数。
    curl -sL --connect-timeout 8 --max-time "${3:-20}" -o "$2" "$1" 2>/dev/null && [ -s "$2" ]
}

update_check() {
    local force=${1:-0} tmp=$run/gh-release.json tag url size checked_at now
    # 页面每次打开、每次启用/切换节点都会来问一次；非强制请求 10 分钟内复用上次结果，
    # 避免反复请求 GitHub API（共享出口 IP 有每小时 60 次的限额）。
    now=$(date +%s)
    checked_at=$("$jq" -r '.checked_at // 0' "$run/update-info.json" 2>/dev/null)
    case "$checked_at" in ''|*[!0-9]*) checked_at=0 ;; esac
    if [ "$force" != 1 ] && [ "$checked_at" -gt 0 ] && [ $((now - checked_at)) -lt 600 ]; then
        return 0
    fi
    gh_fetch 'https://api.github.com/repos/angelineage/k3xray/releases/latest' "$tmp" 20 || return 1
    tag=$("$jq" -r '.tag_name // empty | sub("^v";"")' "$tmp" 2>/dev/null)
    [ -n "$tag" ] || { rm -f "$tmp"; return 1; }
    url=$("$jq" -r '[.assets[]? | select(.name | test("\\.tar\\.gz$"))][0].browser_download_url // empty' "$tmp" 2>/dev/null)
    size=$("$jq" -r '[.assets[]? | select(.name | test("\\.tar\\.gz$"))][0].size // 0' "$tmp" 2>/dev/null)
    rm -f "$tmp"
    case "$url" in https://*) ;; *) return 1 ;; esac
    "$jq" -cn --arg version "$tag" --arg url "$url" --argjson size "${size:-0}" \
        --arg current "$(dbus get softcenter_module_k3xray_version 2>/dev/null)" \
        --argjson checked_at "$(date +%s)" \
        '{version:$version,url:$url,size:$size,current:$current,checked_at:$checked_at}' \
        > "$run/update-info.new" && mv -f "$run/update-info.new" "$run/update-info.json"
}

update_download() {
    local url size got id dest=$run/update-pkg.tar.gz
    url=$("$jq" -r '.url // empty' "$run/update-info.json" 2>/dev/null)
    case "$url" in https://*) ;; *) echo 'no update info'; return 1 ;; esac
    size=$("$jq" -r '.size // 0' "$run/update-info.json" 2>/dev/null)
    rm -f "$dest" "$dest.new"
    gh_fetch "$url" "$dest.new" 420 || { rm -f "$dest.new"; echo 'download failed'; return 1; }
    if [ "${size:-0}" -gt 0 ]; then
        got=$(wc -c < "$dest.new" | tr -d ' ')
        [ "$got" = "$size" ] || { rm -f "$dest.new"; echo "size mismatch ($got != $size)"; return 1; }
    fi
    id="$(date +%s)$$"
    mv -f "$dest.new" "$dest" && mv -f "$dest" "/tmp/upload/k3xray-update-$id.tar.gz" || return 1
    echo "$id" > "$run/update-dl.id"
    echo "downloaded $id"
}

update_status() {
    local running=0 pid version logtail
    pid=$(cat "$run/update.pid" 2>/dev/null)
    case "$pid" in ''|*[!0-9]*) ;; *) kill -0 "$pid" 2>/dev/null && running=1 ;; esac
    version=$(dbus get softcenter_module_k3xray_version 2>/dev/null)
    logtail=$(tail -c 600 "$run/update-install.log" 2>/dev/null | tr -d '\r' | tr '\n' ' ' | tail -c 200)
    dl_running=0
    dl_pid=$(cat "$run/update-dl.pid" 2>/dev/null)
    case "$dl_pid" in ''|*[!0-9]*) dl_pid=0 ;; *) kill -0 "$dl_pid" 2>/dev/null && dl_running=1 ;; esac
    dl_id=$(cat "$run/update-dl.id" 2>/dev/null)
    dl_ready=0 dl_size=0
    if [ -n "$dl_id" ] && [ -s "/tmp/upload/k3xray-update-$dl_id.tar.gz" ]; then
        dl_ready=1
        dl_size=$(wc -c < "/tmp/upload/k3xray-update-$dl_id.tar.gz" | tr -d ' ')
        [ -n "$dl_size" ] || dl_size=0
    fi
    dl_error=""
    [ -f "$run/update-dl.error" ] && dl_error=$(head -c 200 "$run/update-dl.error" 2>/dev/null)
    info=$(cat "$run/update-info.json" 2>/dev/null)
    case "$info" in '{'*'}') ;; *) info=null ;; esac
    "$jq" -cn --arg version "$version" --argjson running "$running" --arg log "$logtail" \
        --argjson info "$info" --argjson dl_ready "$dl_ready" --argjson dl_running "$dl_running" \
        --arg dl_id "$dl_id" --argjson dl_size "$dl_size" --arg dl_error "$dl_error" \
        '{ok:true,$version,$running,$log,$info,download:{ready:$dl_ready,running:$dl_running,id:$dl_id,size:$dl_size,error:$dl_error}}'
}

live_beat() {
    local up secs
    read -r up _ < /proc/uptime 2>/dev/null || return 1
    secs=${up%%.*}
    case "$secs" in ''|*[!0-9]*) return 1 ;; esac
    printf '%s\n' "$secs" > "$run/live.beat"
}

live_start() {
    [ "$enabled" = 1 ] || { echo '{"ok":false,"error":"disabled"}'; return 0; }
    live_beat || return 1
    sh "$root/live-metrics.sh" >/dev/null 2>&1 &
    echo '{"ok":true}'
}

live_stop() {
    local lp
    [ -r "$run/live.pid" ] && read -r lp _ < "$run/live.pid"
    case "$lp" in ''|*[!0-9]*) ;; *) kill "$lp" 2>/dev/null ;; esac
    rm -f "$run/live.pid" "$run/live.beat" "$run/live.json"
    echo '{"ok":true}'
}

case "$action" in
    status) status_json; exit $? ;;
    xl-dns-get) xl_status; exit $? ;;
    xl-dns-save) xl_save "$@" || { echo '{"ok":false,"error":"xl_dns_save"}'; exit 1; }; exit 0 ;;
    live-start) live_start; exit $? ;;
    live-stop) live_stop; exit $? ;;
    runtime-sample) live_beat && echo '{"ok":true}'; exit $? ;;
    conflict-refresh) refresh_conflict && echo '{"ok":true}'; exit $? ;;
    core-replace)
        begin_activity
        if replace_core "$1" "$2"; then
            "$jq" -cn --arg version "$(cat "$root/version")" '{ok:true,$version}'
            exit $?
        fi ;;
    core-drop)
        if node_id "$1" && rm -f "$core_stage-$1.bin"; then echo '{"ok":true}'; exit 0; fi
        error_state core_upload ;;
    core-export)
        # 内核有 6.7MB，走 /_api 的 base64 回传装不下（payload 要拼进 URL），
        # 所以拷一份到可写的 web 目录 /www/res（jffs），让浏览器直接下载。
        # 扩展名必须是 httpd 白名单里的：.bin/.dat 一律 404，.zip 才原样输出
        # （application/octet-stream，不被 gzip 改写）。前端下载时自己指定 .bin 文件名。
        # 下载发起后由前端调 core-export-clear 删掉，不长期占 JFFS。
        dest=/www/res/k3xray-core-export.zip
        rm -f /www/res/k3xray-core-export.zip /www/res/k3xray-core-export.bin
        if cp "$root/xray" "$dest" 2>/dev/null && chmod 644 "$dest" 2>/dev/null; then
            size=$(wc -c < "$dest" | tr -d ' ')
            "$jq" -cn --arg version "$(cat "$root/version")" --argjson size "${size:-0}" \
                '{ok:true,$version,$size,url:"/res/k3xray-core-export.zip"}'
            exit $?
        fi
        rm -f "$dest"
        error_state storage ;;
    core-export-clear)
        if rm -f /www/res/k3xray-core-export.zip /www/res/k3xray-core-export.bin 2>/dev/null; then
            echo '{"ok":true}'; exit 0
        fi
        error_state storage ;;
    update-check)
        if update_check "$1"; then
            "$jq" -c '{ok:true,version:.version,url:.url,size:.size,current:.current}' "$run/update-info.json"
            exit 0
        fi
        echo '{"ok":false,"error":"check_failed"}'
        exit 1 ;;
    update-download)
        # 后台下载 release 资产（透明代理接管），完成后包落入 /tmp/upload 交给 update-apply。
        rm -f "$run/update-dl.id" "$run/update-dl.error" "$run/update-dl.log"
        ( update_download > "$run/update-dl.log" 2>&1
          rc=$?
          if [ "$rc" != 0 ]; then
              echo "download failed rc=$rc" > "$run/update-dl.error"
              rm -f "$run/update-dl.id"
          fi
          echo "exit=$rc" >> "$run/update-dl.log" ) &
        echo $! > "$run/update-dl.pid"
        echo '{"ok":true}'
        exit 0 ;;
    update-apply)
        # 自更新：浏览器从 GitHub 下载好离线包并经 /_upload 传到这里。
        # 这里只做校验、解包和拉起安装器（detached），真正的安装由包内的
        # install.sh 在后台完成——它会把 control.sh 自己也替换掉，绝不能
        # 在本进程里同步执行（脚本被覆盖时 ash 可能读到半新半旧的指令）。
        # install.sh 自带停插件→拷贝→dbus 写版本→重启的完整流程，进度看
        # update-install.log，完成与否由 update-status 以 dbus 版本为准。
        if update_apply "$1" "$2"; then exit 0; fi ;;
    update-status) update_status; exit 0 ;;
    draft-new) new_draft; exit $? ;;
    draft-put) if write_draft "$1" "$2" "$3"; then exit 0; fi ;;
    config-draft-new) new_draft config-draft; exit $? ;;
    config-draft-put) if write_draft "$1" "$2" "$3" config-draft "$backup_limit"; then exit 0; fi ;;
    draft-drop)
        if node_id "$1" && rm -f "$run/draft-$1"; then echo '{"ok":true}'; exit 0; fi
        error_state draft ;;
    custom-get) if read_custom_page "$1"; then exit 0; fi ;;
    custom-save) begin_activity; if save_custom "$1"; then exit 0; fi ;;
    batch-preview) if preview_batch "$1"; then exit 0; fi ;;
    batch-import) if import_batch "$1" "$2"; then exit 0; fi ;;
    nodes-ids)
        set -- "$data/nodes/"*.json
        {
            for file do
                [ -f "$file" ] || continue
                id=${file##*/}
                printf '%s\n' "${id%.json}"
            done
        } | "$jq" -Rnc '{ok:true,ids:[inputs]}'
        exit $? ;;
    nodes-delete) if delete_selected "$1"; then exit 0; fi ;;
    nodes-export) if export_selected "$1"; then exit 0; fi ;;
    config-export) if export_configuration; then exit 0; fi ;;
    config-import) if import_configuration "$1"; then exit 0; fi ;;
    export-page) if read_export_page "$1" "$2"; then exit 0; fi ;;
    list-page) if list_node_page "$1"; then exit 0; fi ;;
    list)
        set -- "$data/nodes/"*.json
        if [ ! -f "$1" ]; then echo '{"ok":true,"nodes":[]}'; exit 0; fi
        for file do
            id=${file##*/}
            "$jq" -c --arg id "${id%.json}" 'if .kind == "lb" then {$id, name, kind:"lb", strategy, members, member_count:(.members | length)} else {$id, name, kind:"node", protocol, transport, address, port} end' "$file"
        done | "$jq" -cs '{ok:true,nodes:sort_by(.name)}'
        exit $? ;;
    get)
        if node_id "$1" && [ -f "$data/nodes/$1.json" ]; then
            "$jq" -c '{ok:true,node:.}' "$data/nodes/$1.json"
            exit $?
        fi
        error_state missing ;;
    sub-import|save)
        if [ "$action" = sub-import ]; then set -- new "$1"; fi
        if save_node "$1" "$2"; then
            rm -f "$run/node.in" "$run/node.json" "$run/pending.json" "$run/error"
            exit 0
        fi
        rm -f "$run/node.in" "$run/node.json" "$run/pending.json" ;;
    delete)
        if ! node_id "$1" || [ ! -f "$data/nodes/$1.json" ]; then error_state missing
        elif [ "$1" = "$active" ] && [ "$enabled" = 1 ]; then error_state active
        elif node_in_any_lb "$1"; then error_state lb_member
        elif [ "$1" = "$active" ] && ! apply_settings 0 "" "$mode"; then :
        elif rm -f "$data/nodes/$1.json"; then echo '{"ok":true}'; exit 0
        else error_state storage
        fi ;;
    select)
        if [ "$enabled" = 1 ] && [ "$1" = "$active" ] && [ -r "$data/nodes/$1.json" ]; then
            echo '{"ok":true}'
            exit 0
        fi
        begin_activity
        quick_switch=1
        if apply_settings "$enabled" "$1" "$mode"; then
            if [ "$1" != "$active" ] && name=$("$jq" -er '.name' "$data/nodes/$1.json"); then
                activity_note "当前节点已切换为 $name"
            fi
            echo '{"ok":true}'
            exit 0
        fi ;;
    lb-save)
        begin_activity
        if lb_save_node "$1" "$2" "$3" "$4"; then exit 0; fi ;;
    mode)
        begin_activity
        case "$1" in
            global|blacklist|whitelist)
                if apply_settings "$enabled" "$active" "$1"; then echo '{"ok":true}'; exit 0; fi ;;
            *) error_state request ;;
        esac ;;
    work-mode|proxy-mode)
        begin_activity
        case "$1" in
            auto|gateway|socks)
                if apply_settings "$enabled" "$active" "$mode" "$udp" "$ports" "$resolver" "$china_dns" "$proxy_local" "$1"; then
                    echo '{"ok":true}'; exit 0
                fi ;;
            *) error_state request ;;
        esac ;;
    udp)
        begin_activity "$1"
        case "$1" in
            0|1)
                if apply_settings "$enabled" "$active" "$mode" "$1"; then echo '{"ok":true}'; exit 0; fi ;;
            *) error_state request ;;
        esac ;;
    options)
        case "$1:$2" in all:xwt|web:xwt|all:0|all:1|web:0|web:1)
            next_udp=$2
            [ "$next_udp" != xwt ] || next_udp=$udp
            next_local=${5:-$proxy_local}
            case "$next_local" in 0|1) ;; *) echo '{"ok":false,"error":"request"}'; exit 1;; esac
            next_mode=${6:-$mode}
            case "$next_mode" in global|blacklist|whitelist) ;; *) echo '{"ok":false,"error":"request"}'; exit 1;; esac
            next_dns=$3
            next_china=$4
            next_work=${7:-$work_mode}
            case "$next_work" in auto|gateway|socks) ;; *) echo '{"ok":false,"error":"request"}'; exit 1;; esac
            [ "$next_dns" != - ] || next_dns=
            [ "$next_china" != - ] || next_china=
            if [ "$next_mode" = "$mode" ] && [ "$1" = "$ports" ] && [ "$next_udp" = "$udp" ] &&
                [ "$next_dns" = "$resolver" ] && [ "$next_china" = "$china_dns" ] && [ "$next_local" = "$proxy_local" ] &&
                [ "$next_work" = "$work_mode" ]; then
                echo '{"ok":true}'
                exit 0
            fi
            begin_activity
            activity_note '校验工作模式、分流模式、接管端口和 DNS 设置'
            if valid_dns "$next_dns" 3 && valid_dns "$next_china" 2 1; then
                if apply_settings "$enabled" "$active" "$next_mode" "$next_udp" "$1" "$next_dns" "$next_china" "$next_local" "$next_work"; then
                    echo '{"ok":true}'; exit 0
                fi
            else error_state dns
            fi ;;
        *) error_state request ;;
        esac ;;
    start)
        refresh_conflict
        begin_activity
        if apply_settings 1 "$active" "$mode"; then
            echo '{"ok":true}'; exit 0
        fi
        # 失败路径必须返回 JSON 并退出：error_state 已写入具体错误（含 conflict），
        # 否则网页 API 层拿不到响应，报 -6/-8 而不是真实原因。
        printf '{"ok":false,"error":"%s"}\n' "$(cat "$run/error" 2>/dev/null)"
        exit 1 ;;
    stop)
        begin_activity
        if apply_settings 0 "$active" "$mode"; then
            rm -f "$run/error" "$run/gfw-domains" "$run/chn-domains"
            if has_listener tcp 53 && has_listener udp 53; then
                activity_note '已恢复路由器原有的 DNS'
            else
                activity_note '插件已停止处理 DNS，暂未确认路由器原有的 DNS 已恢复'
            fi
            echo '{"ok":true}'
            exit 0
        fi ;;
    rules-status)
        rules_result=$(cat "$run/rules-result" 2>/dev/null)
        if [ "$rules_result" = downloading ] && (flock -n 8) 8>"$run/activity.lock"; then
            rules_result=$(cat "$run/rules-result" 2>/dev/null)
            [ "$rules_result" != downloading ] || rules_result=failed
        fi
        "$jq" -c --arg source "$(cat "$root/rules-url")" \
            --arg result "$rules_result" \
            '{ok:true,$source,$result,rules:{gfwlist,chnlist,chnroute}}' "$(rules_path)/rules.json.js"
        exit $? ;;
    rules-apply)
        begin_activity
        if apply_rules; then echo "$rules_result"; exit 0; fi ;;
    rules-update)
        if apply_rules; then
            "$jq" -cn --arg result "$rules_result" '{ok:true,$result}'
            exit 0
        fi ;;
    watch)
        if [ -f "$run/service.log" ] && [ "$(wc -c < "$run/service.log")" -gt 65536 ]; then
            : > "$run/service.log"
        fi
        reconcile
        exit $? ;;
    *) error_state request ;;
esac
"$jq" -cn --arg error "${job_error:-$(read_error)}" '{ok:false,error:$error}'
exit 1
