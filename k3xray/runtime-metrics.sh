#!/bin/sh
# K3 Xray runtime metrics - identical output to upstream 0.5.4, but replaces
# the expensive jq parse of /debug/vars (4.6KB JSON, ~49% CPU on Cortex-A9)
# with fixed-order field extraction. Same 1s real-time sampling, same fields.
umask 077
export PATH=/koolshare/bin:/sbin:/usr/sbin:/bin:/usr/bin
# Use RAM-resident toolchain to avoid re-reading squashfs (mtdblock4) on cold cache.
[ -f /koolshare/k3xray/memcache.sh ] && . /koolshare/k3xray/memcache.sh
root=/koolshare/k3xray
run=/tmp/k3xray
jq=$root/jq
[ -x /tmp/k3xray-mem/bin/jq ] && jq=/tmp/k3xray-mem/bin/jq
cache=$run/node-tcp-sample
bypass_mark=33554432

uptime_now() { local t; read -r t _ < /proc/uptime; printf '%s' "$t"; }

# The active node address only changes when config.json is regenerated, but the
# old code ran jq over the 275KB config on every probe (~38 forks, and jq is
# the single most expensive thing on a Cortex-A9). Cache it, keyed on the
# config file identity, and re-parse only when the config actually changes.
node_target() {
    local key k hit
    # busybox has no `stat` on this firmware; `date -r` is the cheap way to get
    # the config's mtime (a real node change always rewrites config.json).
    key=$(date -r "$run/config.json" +%s 2>/dev/null) || return 1
    if [ -n "$key" ] && [ -r "$run/node-target" ]; then
        read -r k hit < "$run/node-target" 2>/dev/null
        if [ "$k" = "$key" ] && [ -n "$hit" ]; then
            printf '%s\n' "$hit"
            return 0
        fi
    fi
    hit=$("$jq" -er '
        .outbounds[] | select(.tag=="node") | (.settings.vnext // .settings.servers)[0] |
        select((.address | test("^[A-Za-z0-9._:-]+$")) and (.port >= 1 and .port <= 65535)) |
        [.address, .port] | join(" ")
    ' "$run/config.json" 2>/dev/null) || return 1
    [ -n "$hit" ] || return 1
    printf '%s %s\n' "$key" "$hit" > "$run/node-target.tmp" 2>/dev/null &&
        mv -f "$run/node-target.tmp" "$run/node-target" 2>/dev/null
    printf '%s\n' "$hit"
}

tcp_delay() {
    local target host port before after
    target=$(node_target) || return 1
    read -r host port <<EOF
$target
EOF
    case "$host" in *:*) host="[$host]";; esac
    before=$(uptime_now)
    socat -u OPEN:/dev/null "TCP:$host:$port,connect-timeout=3,setsockopt-int=1:36:$bypass_mark" \
        >/dev/null 2>&1 || return 1
    after=$(uptime_now)
    awk -v a="$before" -v b="$after" 'BEGIN {printf "%.0f\n", (b-a)*1000}'
}

node_tcp() (
    local stamp=0 previous= result=null
    if [ -r "$cache" ]; then read -r previous stamp result < "$cache"; fi
    if [ "$previous" = "$epoch" ] && awk -v now="$sample_time" -v t="$stamp" \
        'BEGIN {exit !(now >= t && now-t < 2.5)}'; then
        printf '%s\n' "$result"
        exit
    fi
    exec 8>"$run/node-tcp.lock" || exit 1
    if ! flock -n 8; then
        if [ "$previous" = "$epoch" ]; then printf '%s\n' "$result"; else echo null; fi
        exit
    fi
    result=$(tcp_delay) || result=null
    if [ "$result" = null ]; then
        # A single failed probe (anycast endpoint, transient SYN loss) used to
        # blink the latency readout to "—". Hold the last good value instead.
        pgood=
        read -r pgood < "$run/node-tcp-last" 2>/dev/null
        [ -n "$pgood" ] && result=$pgood
    else
        printf '%s\n' "$result" > "$run/node-tcp-last"
    fi
    printf '%s %s %s\n' "$epoch" "$sample_time" "$result" > "$cache.new" && mv -f "$cache.new" "$cache"
    printf '%s\n' "$result"
)

read_resources() {
    awk -v birth="$birth" '
        FILENAME == "/proc/stat" && $1 == "cpu" {
            for (i = 2; i <= 9 && i <= NF; i++) system_ticks += $i
            next
        }
        FILENAME == ARGV[2] {
            sub(/^.*[)] /, "")
            if ($20 == birth && $1 != "Z" && $1 != "X") {
                process_ticks = $12 + $13
                running = 1
            }
            next
        }
        FILENAME == ARGV[3] && $1 == "VmRSS:" { rss = sprintf("%.0f", $2 * 1024) }
        END {
            if (!running || !system_ticks) exit 1
            printf "{\"cpuTicks\":%.0f,\"systemTicks\":%.0f,\"rss\":%s}\n",
                process_ticks, system_ticks, rss == "" ? "null" : rss
        }
    ' /proc/stat "$1" "$2" 2>/dev/null
}

case "$1" in
    runtime-sample) include_details=0 ;;
    runtime-metrics) include_details=1 ;;
    *) exit 1 ;;
esac
if ! read -r pid birth < "$run/pid" 2>/dev/null || [ ! -r "/proc/$pid/stat" ]; then
    echo '{"ok":true,"available":false}'
    exit
fi
epoch=$pid-$birth
if [ "$include_details" = 1 ]; then set -- "/proc/$pid/status"
else set -- /dev/null; fi
resources=$(read_resources "/proc/$pid/stat" "$@") || { echo '{"ok":true,"available":false}'; exit; }
sample_time=$(uptime_now)
# Fetch /debug/vars over a plain socket (busybox nc) instead of curl: the same
# request via curl costs ~134 flash sectors per call (its dynamic loader pulls
# libcurl/libssl/libcrypto every exec), nc costs ~78 and is already resident.
stats=$(printf 'GET /debug/vars HTTP/1.0\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n' |
    nc -w 1 127.0.0.1 11858 2>/dev/null | sed '1,/^\r$/d')
[ -n "$stats" ] || stats=null
delay=null
if [ "$include_details" = 1 ]; then delay=$(node_tcp) || delay=null; fi
if ! read -r active_pid active_birth < "$run/pid" 2>/dev/null ||
    [ "$pid:$birth" != "$active_pid:$active_birth" ]; then
    echo '{"ok":true,"available":false}'
    exit
fi

# --- jq-free extraction of .stats.outbound (same upstream fields) ---
# /debug/vars has exactly two "uplink" and two "downlink" fields, in the
# fixed order direct then node. jq summed them as node+(direct//0).
# Counters pass 2^31 on a busy link and this is a 32-bit ARM: shell $(( ))
# arithmetic would overflow and silently drop the large value (breaking the
# reported rate). awk's double stays integer-exact up to 2^53, and doing the
# extract+sum in one awk also drops the previous tr|tr|sed pipeline.
if [ -n "$stats" ] && [ "$stats" != null ]; then
    set -- $(printf '%s' "$stats" | tr -d '\n\r' |
        awk '{
            n = split($0, u, "\"uplink\":"); up = 0
            for (i = 2; i <= n; i++) { v = u[i]; sub(/[^0-9].*/, "", v); up += v + 0 }
            n = split($0, d, "\"downlink\":"); down = 0
            for (i = 2; i <= n; i++) { v = d[i]; sub(/[^0-9].*/, "", v); down += v + 0 }
            printf "%.0f %.0f\n", up, down
        }')
    up=${1:-0}; down=${2:-0}
    bytes="\"up\":$up,\"down\":$down,"
else
    bytes=''
fi
# $resources is a full JSON object {"cpuTicks":..,"systemTicks":..,"rss":..}
# strip its braces so we can splice its fields into the top-level object
res_fields=${resources#\{}; res_fields=${res_fields%\}}
printf '{%s%s,"ok":true,"available":true,"epoch":"%s","t":%s,"tcp":%s}\n' \
    "$bytes" "$res_fields" "$epoch" "$sample_time" "$delay"
