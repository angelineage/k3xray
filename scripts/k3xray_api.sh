#!/bin/sh
case "$1" in ''|*[!0-9]*) exit 1;; esac
export PATH=/koolshare/bin:/sbin:/usr/sbin:/bin:/usr/bin
# RAM-resident toolchain: avoid cold-cache reads from squashfs (mtdblock4).
[ -f /koolshare/k3xray/memcache.sh ] && . /koolshare/k3xray/memcache.sh
action=$2
handler=/koolshare/k3xray/control.sh
live=
run=/tmp/k3xray

# 铁律：总开关关闭时，任何相关进程都不得起来或常驻后台。
# Web 页面打开/心跳新鲜都不构成例外——一律就地清掉采样器并拒绝自愈。
xray_enabled() {
    /koolshare/k3xray/jq -e '.enabled == 1' /koolshare/k3xray/data/settings.json >/dev/null 2>&1
}
kill_live() {
    local lp
    [ -r "$run/live.pid" ] && read -r lp _ < "$run/live.pid"
    case "$lp" in ''|*[!0-9]*) ;; *) kill "$lp" 2>/dev/null ;; esac
    rm -f "$run/live.pid" "$run/live.beat" "$run/live.json" "$run/rates" "$run/live-req"
}
case "$action" in
    live-start|live-ping|live-stop|runtime-sample)
        xray_enabled || { kill_live; printf '{"ok":false,"error":"disabled"}'; exit 0; } ;;
esac
case "$action" in
    start) action=start-async ;;
    live-start|live-ping|live-stop)
        # Sampling is demand driven: the daemon only runs while the 运行状态 tab
        # is open. start writes the beat and spawns it, ping refreshes the beat
        # manually (the daemon also gets beaten by every progress poll), stop
        # kills it at once and drops the cached sample so the next visit starts
        # clean.
        # Handled here rather than in control.sh: no handler exec, no forks
        # beyond the start-stop-daemon call that may be needed.
        [ -d "$run" ] || mkdir -p "$run" 2>/dev/null
        if [ "$action" != live-stop ]; then
            read -r bt _ < /proc/uptime
            printf '%s\n' "${bt%.*}" > "$run/live.beat" 2>/dev/null
        else
            rm -f "$run/live.beat"
        fi
        lp=
        [ -r "$run/live.pid" ] && read -r lp _ < "$run/live.pid"
        [ -n "$lp" ] && [ ! -d "/proc/$lp" ] && lp=
        if [ "$action" = live-stop ]; then
            [ -n "$lp" ] && kill "$lp" 2>/dev/null
            rm -f "$run/live.pid" "$run/live.json" "$run/rates"
        elif [ -z "$lp" ] && [ -x /koolshare/bin/start-stop-daemon ]; then
            # The request file doubles as the daemon's and the one-shot
            # fallback's; write it before spawning so the fallback can never
            # race the daemon's first tick.
            printf 'GET /debug/vars HTTP/1.0\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n' > "$run/live-req" 2>/dev/null
            /koolshare/bin/start-stop-daemon -S -b -x /koolshare/k3xray/live-metrics.sh >/dev/null 2>&1
        fi
        live='{"ok":true}' ;;
    runtime-sample)
        # The 3 s live sample normally comes straight from the RAM daemon's
        # file (live-metrics.sh writes /tmp/k3xray/live.json). Reading it with
        # the builtin costs no fork and no squashfs I/O, unlike running the
        # whole sampling chain. Fall back to the real handler when the file is
        # missing or stale.
        if [ -r "$run/live.json" ]; then
            read -r cand < "$run/live.json"
            if [ -n "$cand" ]; then
                livet=${cand#*\"t\":}; livet=${livet%%,*}
                livei=${livet%.*}
                case "$livei" in
                    ''|*[!0-9]*) ;;
                    *) read -r nowt _ < /proc/uptime
                       [ "$(( ${nowt%.*} - livei ))" -le 8 ] 2>/dev/null && live=$cand ;;
                esac
            fi
        fi
        if [ -n "$live" ]; then :; else
            handler=/koolshare/k3xray/runtime-metrics.sh
            # Self-heal, but only for a tab that is actually open: without a
            # fresh beat the daemon was stopped on purpose, and respawning it
            # here would put the 1 Hz loop back on the CPU for nobody.
            beat=
            [ -r "$run/live.beat" ] && read -r beat < "$run/live.beat"
            case "$beat" in
                ''|*[!0-9]*) ;;
                *) read -r nowt _ < /proc/uptime
                   lp=
                   [ -r "$run/live.pid" ] && read -r lp _ < "$run/live.pid"
                   if [ "$(( ${nowt%.*} - beat ))" -le 25 ] &&
                      { [ -z "$lp" ] || [ ! -d "/proc/$lp" ]; }; then
                       [ -x /koolshare/bin/start-stop-daemon ] &&
                           /koolshare/bin/start-stop-daemon -S -b -x /koolshare/k3xray/live-metrics.sh >/dev/null 2>&1
                   fi ;;
            esac
        fi ;;
    stability-start|stability-status) handler=/koolshare/k3xray/stability.sh ;;
    latency-sites|latency-probe) handler=/koolshare/k3xray/latency.sh ;;
    node-test-start|node-test-status) handler=/koolshare/k3xray/node-test.sh ;;
    sub-list|sub-get|sub-add|sub-save|sub-delete|sub-update|sub-page) handler=/koolshare/k3xray/subscription.sh ;;
    nodes-ids|nodes-delete|nodes-export|config-export|config-draft-new|config-draft-put|export-page) ;;
    progress)
        # The UI polls progress every few seconds for as long as the page is
        # open (operation watcher even faster), so it doubles as the sampling
        # daemon's heartbeat: no separate live-ping round-trip through the
        # dispatcher. The beat only matters while the daemon runs, which is
        # exactly when the 运行状态 tab is open (live-start/live-stop).
        read -r bt _ < /proc/uptime
        printf '%s\n' "${bt%.*}" > "$run/live.beat" 2>/dev/null ;;
    core-drop|core-export|core-export-clear|update-check|update-download|update-apply|update-status|queue|status|xl-dns-get|xl-dns-save|activity-clear|list|list-page|get|save|sub-import|batch-import|batch-preview|draft-new|draft-put|draft-drop|custom-get|delete|select|lb-save|mode|work-mode|proxy-mode|udp|options|start-async|stop|rules-start|rules-status) ;;
    *) exit 1 ;;
esac
if [ -n "$live" ]; then
    response=$live
else
    response=$("$handler" "$action" "$3" "$4" "$5" "$6" "$7" "$8" "$9" 2>/dev/null)
fi
[ -n "$response" ] || response='{"ok":false,"error":"internal"}'
payload=$(printf '%s' "$response" | base64 | tr -d '\r\n')
# Hand the payload back over a plain socket instead of curling it: curl costs
# ~134 flash sectors per exec (libcurl/libssl/libcrypto reload), nc ~78.
printf 'POST /_resp/%s HTTP/1.0\r\nHost: 127.0.0.1\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s' \
    "$1" "${#payload}" "$payload" | nc -w 5 127.0.0.1 80 >/dev/null 2>&1
