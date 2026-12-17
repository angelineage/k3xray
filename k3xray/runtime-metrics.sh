#!/bin/sh
# K3 Xray runtime sample - one-shot fallback used by the API when the RAM
# daemon has no fresh value yet (the moment the 运行状态 tab opens, or while
# the daemon restarts). The daemon (live-metrics.sh) is the real sampler;
# this path only exists so the panel can paint numbers immediately instead of
# waiting for the first 3 s tick.
#
# The old `runtime-metrics` action is gone: nothing has called it since the
# panel moved to the RAM daemon, and dropping it retired the whole node TCP
# branch here (the probe now lives in tcp-probe.sh, driven by the daemon
# every 30 s). "tcp" is always null here; the daemon fills it in within one
# tick.
umask 077
export PATH=/koolshare/bin:/sbin:/usr/sbin:/bin:/usr/bin
# Use RAM-resident toolchain to avoid re-reading squashfs (mtdblock4) on cold cache.
[ -f /koolshare/k3xray/memcache.sh ] && . /koolshare/k3xray/memcache.sh
run=/tmp/k3xray
if [ -x /koolshare/k3xray/k3-helper ]; then
    exec /koolshare/k3xray/k3-helper sample "$run"
fi

read -r pid birth < "$run/pid" 2>/dev/null
case $pid in ''|*[!0-9]*) echo '{"ok":true,"available":false}'; exit ;; esac
[ -r "/proc/$pid/stat" ] || { echo '{"ok":true,"available":false}'; exit; }
epoch=$pid-$birth

# Only /proc is touched: one awk for the CPU/memory resources, one nc+awk for
# the traffic counters. RSS here covers the Xray core only (the daemon's
# sample adds xl_dns and itself); the panel holds the previous value for
# the second this fallback is visible, so the difference is never rendered.
resources=$(awk -v birth="$birth" '
    FILENAME == "/proc/stat" && $1 == "cpu" {
        for (i = 2; i <= 9 && i <= NF; i++) system_ticks += $i
        next
    }
    FILENAME == ARGV[2] {
        sub(/^.*[)] /, "")
        if ($20 == birth && $1 != "Z" && $1 != "X") { process_ticks = $12 + $13; running = 1 }
        next
    }
    FILENAME == ARGV[3] && $1 == "VmRSS:" { rss = sprintf("%.0f", $2 * 1024) }
    END {
        if (!running || !system_ticks) exit 1
        printf "{\"cpuTicks\":%.0f,\"systemTicks\":%.0f,\"rss\":%s}\n",
            process_ticks, system_ticks, rss == "" ? "null" : rss
    }
' /proc/stat "/proc/$pid/stat" "/proc/$pid/status" 2>/dev/null)
case $resources in '') echo '{"ok":true,"available":false}'; exit ;; esac

read -r t _ < /proc/uptime
# /debug/vars over a plain socket (nc). Same join-awk as the daemon: the keys
# sit behind "uplink": / "downlink": and both appear twice (direct, then
# node); counters pass 2^31 on a busy link and this is a 32-bit ARM, so the
# summing happens in awk's doubles, not shell arithmetic.
up=
down=
nc -w 1 127.0.0.1 10084 < "$run/live-req" 2>/dev/null | awk '
    { gsub(/[\r\n]/, ""); s = s $0 }
    END {
        n = split(s, u, "\"uplink\":"); up = 0
        for (i = 2; i <= n; i++) { v = u[i]; sub(/[^0-9].*/, "", v); up += v + 0 }
        n = split(s, d, "\"downlink\":"); down = 0
        for (i = 2; i <= n; i++) { v = d[i]; sub(/[^0-9].*/, "", v); down += v + 0 }
        if (n < 2) exit
        printf "%.0f %.0f\n", up, down
    }' > "$run/rates" 2>/dev/null
read -r up down < "$run/rates" 2>/dev/null

# The process must still be the one we sampled: a stop/restart mid-flight
# would otherwise report ticks of a dead pid as if they were current.
read -r active_pid active_birth < "$run/pid" 2>/dev/null
case "$pid:$birth" in
    "$active_pid:$active_birth") ;;
    *) echo '{"ok":true,"available":false}'; exit ;;
esac

res_fields=${resources#\{}; res_fields=${resources%\}}
case $up in
    ''|*[!0-9]*) printf '{%s,"ok":true,"available":true,"epoch":"%s","t":%s,"tcp":null}\n' \
        "$res_fields" "$epoch" "$t" ;;
    *) printf '{"up":%s,"down":%s,%s,"ok":true,"available":true,"epoch":"%s","t":%s,"tcp":null}\n' \
        "$up" "${down:-0}" "$res_fields" "$epoch" "$t" ;;
esac
