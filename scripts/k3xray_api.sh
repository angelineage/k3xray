#!/bin/sh
case "$1" in ''|*[!0-9]*) exit 1;; esac
export PATH=/koolshare/bin:/sbin:/usr/sbin:/bin:/usr/bin
# RAM-resident toolchain: avoid cold-cache reads from squashfs (mtdblock4).
[ -f /koolshare/k3xray/memcache.sh ] && . /koolshare/k3xray/memcache.sh
action=$2
handler=/koolshare/k3xray/control.sh
live=
case "$action" in
    start) action=start-async ;;
    runtime-sample)
        # The 1s live sample normally comes straight from the RAM daemon's
        # file (live-metrics.sh writes /tmp/k3xray/live.json once a second).
        # Reading it with the builtin costs no fork and no squashfs I/O, unlike
        # running the whole sampling chain every second. Fall back to the real
        # handler when the file is missing or stale (>5s old).
        if [ -r /tmp/k3xray/live.json ]; then
            read -r cand < /tmp/k3xray/live.json
            if [ -n "$cand" ]; then
                livet=${cand#*\"t\":}; livet=${livet%%,*}
                livei=${livet%.*}
                case "$livei" in
                    ''|*[!0-9]*) ;;
                    *) read -r nowt _ < /proc/uptime
                       [ "$(( ${nowt%.*} - livei ))" -le 5 ] 2>/dev/null && live=$cand ;;
                esac
            fi
        fi
        if [ -n "$live" ]; then :; else
            handler=/koolshare/k3xray/runtime-metrics.sh
            # Self-heal: the UI polls this once a second, so if the daemon died
            # the whole heavy chain runs every second until cron restarts it.
            # Respawn it right away (single-instance, so this is a no-op when
            # it is merely a slow tick).
            lp=
            [ -r /tmp/k3xray/live.pid ] && read -r lp _ < /tmp/k3xray/live.pid
            if [ -z "$lp" ] || [ ! -d "/proc/$lp" ]; then
                [ -x /koolshare/bin/start-stop-daemon ] &&
                    /koolshare/bin/start-stop-daemon -S -b -x /koolshare/k3xray/live-metrics.sh >/dev/null 2>&1
            fi
        fi ;;
    runtime-metrics) handler=/koolshare/k3xray/runtime-metrics.sh ;;
    stability-start|stability-status) handler=/koolshare/k3xray/stability.sh ;;
    latency-sites|latency-probe) handler=/koolshare/k3xray/latency.sh ;;
    node-test-start|node-test-status) handler=/koolshare/k3xray/node-test.sh ;;
    sub-list|sub-get|sub-add|sub-save|sub-delete|sub-update|sub-page) handler=/koolshare/k3xray/subscription.sh ;;
    nodes-ids|nodes-delete|nodes-export|config-export|config-draft-new|config-draft-put|export-page) ;;
    core-drop|queue|status|progress|activity-clear|list|list-page|get|save|sub-import|batch-import|batch-preview|draft-new|draft-put|draft-drop|custom-get|delete|select|mode|work-mode|proxy-mode|udp|options|stop|rules-start|rules-status) ;;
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
