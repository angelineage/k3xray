#!/bin/sh
# K3 Xray live metrics daemon
# Serves the 1s "running status" sample that the web UI polls.
#
# Why a daemon: the previous design ran k3xray_api.sh -> runtime-metrics.sh on
# every poll (1/s). Each invocation exec'd curl (libcurl+libssl+libcrypto) and
# awk, and every exec of a dynamically linked binary re-reads its loader and
# libs from squashfs, pushing [mtdblock4] to tens of percent CPU.
#
# Here the sampling loop lives in one long-lived shell. Inside the loop only
# shell builtins (read / parameter expansion) and busybox applets (nc, sleep,
# mv) plus awk from /tmp/k3xray-mem are used, so squashfs stays idle. The
# result is written atomically to /tmp/k3xray/live.json (tmpfs) for the API.

umask 077
export PATH=/koolshare/bin:/sbin:/usr/sbin:/bin:/usr/bin
[ -f /koolshare/k3xray/memcache.sh ] && . /koolshare/k3xray/memcache.sh
memdir=/tmp/k3xray-mem
[ -x "$memdir/bin/awk" ] && PATH="$memdir/bin:$PATH"
export PATH

run=/tmp/k3xray
out=$run/live.json
pidf=$run/pid
self=$run/live.pid

# Single instance by pid + starttime (field 20 after the ") " in /proc/PID/stat).
if [ -r "$self" ]; then
    read -r lp lb < "$self" 2>/dev/null
    if [ -n "$lp" ] && [ -r "/proc/$lp/stat" ]; then
        read -r lst < "/proc/$lp/stat" 2>/dev/null
        lrest=${lst##*) }
        set -- $lrest
        [ "${20}" = "$lb" ] && exit 0
    fi
fi
# flock acts as a second guard against a simultaneous cold start.
exec 9>"$run/live.lock" 2>/dev/null || exit 1
flock -n 9 2>/dev/null || exit 0

read -r mst < "/proc/$$/stat" 2>/dev/null
mrest=${mst##*) }
set -- $mrest
printf '%s %s\n' "$$" "${20}" > "$self"

tick=0
fails=0
# /proc/uptime has 10ms resolution. Converting it to centiseconds lets the loop
# pace itself to an exact 1.000s instead of "work + sleep 1", which drifted to
# ~1.3-1.6s. That drift is what made the 1 Hz UI poll re-read the same sample
# (rate/CPU blinking to 0 or "—"), so the two sides are locked here instead.
now_cs() {
    local t f
    read -r t _ < /proc/uptime
    f=${t#*.}
    t=${t%.*}
    case ${#f} in
        0) f=00 ;;
        1) f=${f}0 ;;
    esac
    printf '%s%s' "$t" "$f"
}
while :; do
    loop_start=$(now_cs)
    ok=0
    # Node TCP latency, refreshed every third tick (3s) by the same probe the
    # API used to run. Doing it here means the status panel never has to call
    # /_api, whose Softcenter dispatcher alone costs ~276 flash sectors per
    # request. The probe writes node-tcp-last, so the value is read, not
    # recomputed, on every tick.
    if [ $((tick % 3)) -eq 0 ]; then
        # A probe killed mid-flight (kill -9, reboot of the shell) would leave
        # the lock behind and silently freeze the latency field, so age it out.
        if [ -f "$run/tcp-probe.lock" ]; then
            lk=$(date -r "$run/tcp-probe.lock" +%s 2>/dev/null)
            if [ -n "$lk" ] && [ "$(( $(date +%s) - lk ))" -gt 20 ]; then
                rm -f "$run/tcp-probe.lock"
            fi
        fi
        if [ ! -f "$run/tcp-probe.lock" ]; then
            : > "$run/tcp-probe.lock"
            ( sh /koolshare/k3xray/runtime-metrics.sh runtime-metrics >/dev/null 2>&1
              rm -f "$run/tcp-probe.lock" ) &
        fi
    fi
    tcp=null
    if [ -r "$run/node-tcp-last" ]; then
        read -r tv < "$run/node-tcp-last" 2>/dev/null
        [ -n "$tv" ] && tcp=$tv
    fi

    if read -r pid birth < "$pidf" 2>/dev/null && [ -r "/proc/$pid/stat" ]; then
        read -r t _ < /proc/uptime

        read -r cline < /proc/stat
        set -- $cline
        sys=$(( ${2:-0} + ${3:-0} + ${4:-0} + ${5:-0} + ${6:-0} + ${7:-0} + ${8:-0} + ${9:-0} ))

        # The panel reports the *whole plugin*, not one process: the Xray core,
        # the SmartDNS resolver it depends on, and this sampling daemon (the
        # daemon is real plugin overhead, so hiding it would flatter the
        # numbers). Only /proc is touched — three files per tick, no flash. The
        # short-lived helpers (probes, backups) are sampled too rarely to matter
        # and would just add spikes.
        dns_pid=
        [ -r "$run/dns.pid" ] && read -r dns_pid _ < "$run/dns.pid" 2>/dev/null
        proc=0
        rss=0
        xrss=null
        for p in "$pid" "$dns_pid" "$$"; do
            [ -n "$p" ] && [ -r "/proc/$p/stat" ] || continue
            if read -r pline < "/proc/$p/stat" 2>/dev/null; then
                prest=${pline##*) }
                set -- $prest
                proc=$(( proc + ${12:-0} + ${13:-0} ))
            fi
            while read -r k v _; do
                if [ "$k" = "VmRSS:" ]; then
                    rss=$(( rss + v * 1024 ))
                    [ "$p" = "$pid" ] && xrss=$(( v * 1024 ))
                    break
                fi
            done < "/proc/$p/status" 2>/dev/null
        done
        [ "$rss" -gt 0 ] || rss=null

        raw=$(printf 'GET /debug/vars HTTP/1.0\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n' |
            nc -w 1 127.0.0.1 11858 2>/dev/null)
        if [ -n "$raw" ]; then
            body=${raw#*\{}
            [ "$body" = "$raw" ] && body= || body="{$body"
            if [ -n "$body" ]; then
                # Join every line first: the expvar payload is pretty-printed,
                # so a per-line awk run would emit one result per line.
                set -- $(printf '%s' "$body" | awk '
                    { gsub(/[\r\n]/, ""); s = s $0 }
                    END {
                        n = split(s, u, "\"uplink\":"); up = 0
                        for (i = 2; i <= n; i++) { v = u[i]; sub(/[^0-9].*/, "", v); up += v + 0 }
                        n = split(s, d, "\"downlink\":"); down = 0
                        for (i = 2; i <= n; i++) { v = d[i]; sub(/[^0-9].*/, "", v); down += v + 0 }
                        printf "%.0f %.0f\n", up, down
                    }')
                up=${1:-0}; down=${2:-0}
                ok=1
            fi
        fi
    fi

    if [ "$ok" = 1 ]; then
        fails=0
        printf '{"up":%s,"down":%s,"cpuTicks":%s,"systemTicks":%s,"rss":%s,"xrss":%s,"ok":true,"available":true,"epoch":"%s-%s","t":%s,"tcp":%s}\n' \
            "$up" "$down" "$proc" "$sys" "$rss" "$xrss" "$pid" "$birth" "$t" "$tcp" > "$out.tmp"
        mv -f "$out.tmp" "$out"
    else
        # A single missed fetch (a dropped /debug/vars read) is not worth
        # blanking the panel. Leaving the previous sample in place means the
        # poller sees an unchanged timestamp and simply holds the last reading
        # — no zero, no "—". Only after ~3 consecutive misses do we admit the
        # sample is unavailable.
        fails=$((fails + 1))
        if [ "$fails" -ge 3 ]; then
            printf '{"ok":true,"available":false}\n' > "$out.tmp"
            mv -f "$out.tmp" "$out"
        fi
    fi
    tick=$((tick + 1))
    left=$((100 - ( $(now_cs) - loop_start )))
    [ "$left" -gt 0 ] && usleep $((left * 10000))
done
