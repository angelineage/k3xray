#!/bin/sh
case "${0##*/}" in
    V98k3xray.sh) /usr/sbin/cru a K3XrayWatch '* * * * * /koolshare/k3xray/hook.sh' ;;
esac
# 自更新进行中时别插手：install.sh 正在替换插件文件并自行重启代理，
# watch 若此刻拉起代理，会把新旧两套文件混在一起跑。
[ -f /tmp/k3xray/update.lock ] && exit 0
# No live-metrics daemon here on purpose: it is started by the web UI when the
# 运行状态 tab is opened and stops when that tab is left (k3xray_api.sh
# live-start / live-ping / live-stop). Keeping a 1 Hz sampler alive for a page
# nobody has open cost ~29% of this router's CPU.
# httpd serves /res/ out of /jffs/.koolshare/res (flash). Pin a symlink there to
# the RAM sample so the UI poll can be served as a static file instead of
# going through the Softcenter API dispatcher (~276 flash sectors per request).
# Only created when missing: re-linking every minute would write to jffs.
[ -L /www/res/k3xray-live.js ] || ln -s /tmp/k3xray/live.json /www/res/k3xray-live.js 2>/dev/null

/koolshare/k3xray/control.sh watch >/dev/null 2>&1
