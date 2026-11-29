#!/bin/sh
# K3 Xray node TCP probe.
#
# Measures the TCP handshake to the currently selected node and writes the
# result (ms) to /tmp/k3xray/node-tcp-last. Prints the same value.
#
# Why a separate script: the panel only needs this one number, but it used to
# be produced by runtime-metrics.sh, which pulls ~37 processes along (jq, nc,
# sed, tr, awk, ...). On a Cortex-A9 that chain was the single largest CPU
# consumer of the plugin. Here it is 3 forks: date (config mtime), socat (the
# probe itself) and nothing else -- the millisecond math is done by the shell
# in centiseconds, so no awk.
#
# Callers serialize themselves (live-metrics.sh holds tcp-probe.lock,
# runtime-metrics.sh holds node-tcp.lock), so there is no lock here.
umask 077
export PATH=/koolshare/bin:/sbin:/usr/sbin:/bin:/usr/bin
[ -f /koolshare/k3xray/memcache.sh ] && . /koolshare/k3xray/memcache.sh
run=/tmp/k3xray
jq=/koolshare/k3xray/jq
[ -x /tmp/k3xray-mem/bin/jq ] && jq=/tmp/k3xray-mem/bin/jq
bypass_mark=33554432

# /proc/uptime gives 10 ms resolution; keeping it as centiseconds lets the
# shell do the subtraction on integers instead of forking out to awk.
uptime_cs() {
    read -r UPT _ < /proc/uptime
    UPT_F=${UPT#*.}
    case ${#UPT_F} in
        0) UPT_F=00 ;;
        1) UPT_F=${UPT_F}0 ;;
    esac
    UPT_CS=${UPT%.*}$UPT_F
}

# The active node address only changes when config.json is regenerated, but
# parsing the 275 KB config costs a full jq start (~38 forks). Cache it, keyed
# on the config's mtime, and re-parse only when the config really changed.
node_target() {
    local key k hit
    # busybox here has no `stat`; `date -r` is the cheap way to get the mtime.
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

target=$(node_target) || exit 1
host=${target%% *}
port=${target##* }
case "$host" in *:*) host="[$host]" ;; esac

uptime_cs
before=$UPT_CS
# SO_MARK keeps the probe off the transparent-proxy path; without it the SYN
# is caught by the nft redirect and the "latency" measured is the proxy's.
socat -u OPEN:/dev/null "TCP:$host:$port,connect-timeout=3,setsockopt-int=1:36:$bypass_mark" \
    >/dev/null 2>&1 || exit 1
uptime_cs
ms=$(( (UPT_CS - before) * 10 ))
[ "$ms" -ge 0 ] || ms=0
printf '%s\n' "$ms" > "$run/node-tcp-last"
printf '%s\n' "$ms"
