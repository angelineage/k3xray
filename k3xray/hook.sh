#!/bin/sh
case "${0##*/}" in
    V98k3xray.sh) /usr/sbin/cru a K3XrayWatch '* * * * * /koolshare/k3xray/hook.sh' ;;
esac
# Keep the live metrics daemon alive. It is single-instance (pid + flock), so
# starting it when it already runs is a no-op -- but that no-op still costs an
# exec of start-stop-daemon plus a shell start every minute, which shows up as
# flash reads. Check liveness first and only pay for the start when needed.
lp=
[ -r /tmp/k3xray/live.pid ] && read -r lp _ < /tmp/k3xray/live.pid
if [ -x /koolshare/k3xray/live-metrics.sh ] && { [ -z "$lp" ] || [ ! -d "/proc/$lp" ]; }; then
    if [ -x /koolshare/bin/start-stop-daemon ]; then
        /koolshare/bin/start-stop-daemon -S -b -x /koolshare/k3xray/live-metrics.sh >/dev/null 2>&1
    else
        /koolshare/k3xray/live-metrics.sh >/dev/null 2>&1 &
    fi
fi
# httpd serves /res/ out of /jffs/.koolshare/res (flash). Pin a symlink there to
# the RAM sample so the 1 Hz UI poll can be served as a static file instead of
# going through the Softcenter API dispatcher (~276 flash sectors per request).
# Only created when missing: re-linking every minute would write to jffs.
[ -L /www/res/k3xray-live.js ] || ln -s /tmp/k3xray/live.json /www/res/k3xray-live.js 2>/dev/null

/koolshare/k3xray/control.sh watch >/dev/null 2>&1
