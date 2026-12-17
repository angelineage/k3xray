#!/bin/sh
# K3 Xray live sample daemon - demand driven, 3 s per sample.
#
# Three things changed after profiling the 0.5.4 plugin at ~29% CPU while the
# router sat idle:
#
#  1. It is no longer always on. The web UI starts it when the 运行状态 tab
#     becomes visible (live-start) and stops it when that tab is left or the
#     page is hidden (live-stop). The heartbeat rides on the UI's existing
#     progress poll (the API refreshes the beat on every progress call), so
#     it costs no extra round-trip. The beat file also gives us a safety net: if the beats stop for 25 s -- browser closed,
#     laptop asleep, session dropped -- the loop exits by itself, so a stale
#     sampling loop can never keep burning CPU behind a closed page.
#  2. The sample interval is 3 s instead of 1 s, and the node TCP probe (37
#     processes through runtime-metrics.sh every 3 s) is now one small script
#     every 60 s.
#  3. No `[` anywhere in the loop. On this firmware ash was built without the
#     test builtin, so `[ -f x ]` exec'd /usr/bin/[ -- one fork per test, and
#     the VmRSS scan alone did ~20 of them per sample. `case` and $(( )) are
#     builtins, so the whole tick now costs 4 forks: nc, awk, printf, usleep.
#
# Everything still happens in a single long-lived shell, so squashfs
# (mtdblock4) stays idle: shell builtins plus /proc reads, one nc to the Xray
# admin API, one awk to pull the two counters out of the expvar blob.
#
# Output is /tmp/k3xray/live.json (tmpfs), served to the browser as a static
# file through the /www/res symlink created by hook.sh.

umask 077
export PATH=/koolshare/bin:/sbin:/usr/sbin:/bin:/usr/bin
[ -f /koolshare/k3xray/memcache.sh ] && . /koolshare/k3xray/memcache.sh
memdir=/tmp/k3xray-mem
[ -x "$memdir/bin/awk" ] && PATH="$memdir/bin:$PATH"
export PATH

run=/tmp/k3xray
out=$run/live.json
beatf=$run/live.beat
pidf=$run/pid
self=$run/live.pid
req=$run/live-req
res=$run/res

[ -d "$run" ] || exit 1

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
if [ -x /koolshare/k3xray/k3-helper ]; then
    exec /koolshare/k3xray/k3-helper live "$run"
fi

# The request is fixed, so keep it in a file and let nc read it with a plain
# redirection: a `printf | nc` pipeline would cost an extra process per tick.
printf 'GET /debug/vars HTTP/1.0\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n' > "$req"

tick=0
fails=0
# /proc/uptime has 10 ms resolution. Converting it to centiseconds lets the loop
# pace itself to an exact interval instead of "work + sleep", which drifted and
# made the UI re-read the same sample. Setting a global from a function avoids
# the $( ) subshell that the old version forked twice a tick.
NOW=0
NOWT=0
now_cs() {
    read -r NOWT _ < /proc/uptime
    local f=${NOWT#*.} s=${NOWT%.*}
    case ${#f} in
        0) f=00 ;;
        1) f=${f}0 ;;
    esac
    NOW=$s$f
}

INTERVAL_CS=300     # 3 s between samples
PROBE_EVERY=20      # ticks between node TCP probes -> 60 s
BEAT_TTL=25         # seconds without a beat before the loop gives up

while :; do
    now_cs
    loop_start=$NOW
    secs=$((NOW / 100))

    # Nobody is watching any more: clean up and go away rather than sample
    # forever. live-start writes the first beat before it spawns us, so a fresh
    # start always passes this check.
    beat=
    read -r beat < "$beatf" 2>/dev/null
    case $beat in ''|*[!0-9]*) beat=0 ;; esac
    case $(( secs - beat > BEAT_TTL )) in
        1) rm -f "$out" "$self"; exit 0 ;;
    esac

    # Node TCP latency, refreshed every 60 s. A probe killed mid-flight
    # (kill -9, reboot of the shell) would leave the lock behind and silently
    # freeze the latency field, so the lock carries its own start time and is
    # aged out -- reading that is free, while `date -r` forked twice a tick.
    case $(( tick % PROBE_EVERY )) in
        0)
            lk=
            read -r lk < "$run/tcp-probe.lock" 2>/dev/null
            case $lk in ''|*[!0-9]*) lk=0 ;; esac
            busy=0
            case $lk in 0) ;; *) busy=$(( secs - lk <= 20 )) ;; esac
            case $busy in
                1) ;;   # a probe is already in flight
                *) printf '%s' "$secs" > "$run/tcp-probe.lock"
                   ( sh /koolshare/k3xray/tcp-probe.sh >/dev/null 2>&1
                     rm -f "$run/tcp-probe.lock" ) & ;;
            esac ;;
    esac
    tcp=null
    tv=
    read -r tv < "$run/node-tcp-last" 2>/dev/null
    case $tv in ''|*[!0-9]*) ;; *) tcp=$tv ;; esac

    dns_pid=
    read -r dns_pid _ < "$run/dns.pid" 2>/dev/null
    pid=
    birth=
    read -r pid birth < "$pidf" 2>/dev/null

    # The panel reports the *whole plugin*, not one process: the Xray core, the
    # xl_dns resolver it depends on, and this sampling daemon (the daemon is
    # real plugin overhead, so hiding it would flatter the numbers). Only /proc
    # is touched -- five files per tick, no flash. The short-lived helpers
    # (probes, backups) are sampled too rarely to matter.
    proc=0
    rss=0
    xrss=null
    alive=0
    for p in "$pid" "$dns_pid" "$$"; do
        case $p in ''|*[!0-9]*) continue ;; esac
        pline=
        read -r pline < "/proc/$p/stat" 2>/dev/null
        case $pline in '') continue ;; esac
        case $p in "$pid") alive=1 ;; esac
        prest=${pline##*) }
        set -- $prest
        proc=$(( proc + ${12:-0} + ${13:-0} ))
        while read -r k v _; do
            case $k in
                VmRSS:*)
                    rss=$(( rss + v * 1024 ))
                    case $p in "$pid") xrss=$(( v * 1024 )) ;; esac
                    break ;;
            esac
        done < "/proc/$p/status" 2>/dev/null
    done
    case $rss in 0) rss=null ;; esac

    sys=0
    up=
    down=
    case $alive in
        1)  read -r cline < /proc/stat
            set -- $cline
            sys=$(( ${2:-0} + ${3:-0} + ${4:-0} + ${5:-0} + ${6:-0} + ${7:-0} + ${8:-0} + ${9:-0} ))
            t=$NOWT
            # nc + awk in one pipeline writing straight to a file: no $( )
            # wrapper around the pipeline, and the result never passes through
            # the shell as a string.
            nc -w 1 127.0.0.1 10084 < "$req" 2>/dev/null | awk '
                { gsub(/[\r\n]/, ""); s = s $0 }
                END {
                    # The counters sit behind "uplink": / "downlink": keys and
                    # both appear twice (direct, then node). Join first: the
                    # expvar blob is pretty-printed, a per-line pass would see
                    # each key alone.
                    n = split(s, u, "\"uplink\":"); up = 0
                    for (i = 2; i <= n; i++) { v = u[i]; sub(/[^0-9].*/, "", v); up += v + 0 }
                    n = split(s, d, "\"downlink\":"); down = 0
                    for (i = 2; i <= n; i++) { v = d[i]; sub(/[^0-9].*/, "", v); down += v + 0 }
                    if (n < 2) exit
                    printf "%.0f %.0f\n", up, down
                }' > "$run/rates" 2>/dev/null
            read -r up down < "$run/rates" 2>/dev/null
            case $up in ''|*[!0-9]*) up= ;; esac ;;
    esac

    case $up in
        '') fails=$((fails + 1))
            # A single missed fetch (a dropped /debug/vars read) is not worth
            # blanking the panel. Leaving the previous sample in place means
            # the poller sees an unchanged timestamp and simply holds the last
            # reading -- no zero, no "—". Only after ~3 consecutive misses do
            # we admit the sample is unavailable.
            case $(( fails >= 3 )) in
                1) printf '{"ok":true,"available":false}\n' > "$out" ;;
            esac ;;
        *)  fails=0
            # Direct overwrite instead of write-to-tmp+rename: mv is a fork per
            # tick and the payload is ~170 bytes, which tmpfs writes in one go.
            # The browser retries once if it ever catches a torn line.
            printf '{"up":%s,"down":%s,"cpuTicks":%s,"systemTicks":%s,"rss":%s,"xrss":%s,"ok":true,"available":true,"epoch":"%s-%s","t":%s,"tcp":%s}\n' \
                "$up" "${down:-0}" "$proc" "$sys" "$rss" "$xrss" "$pid" "$birth" "$t" "$tcp" > "$out" ;;
    esac

    tick=$((tick + 1))
    now_cs
    left=$((INTERVAL_CS - (NOW - loop_start)))
    case $(( left > 0 )) in
        1) usleep $((left * 10000)) ;;
    esac
done
