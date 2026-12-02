#!/bin/sh
root=/koolshare/k3xray
# 总开关就是总开关：关闭时不注册巡检、不执行任何检查、不留任何进程。
case "${0##*/}" in
    V98k3xray.sh) "$root/jq" -e '.enabled == 1' "$root/data/settings.json" >/dev/null 2>&1 || exit 0 ;;
esac
enabled=$("$root/jq" -r '.enabled // 0' "$root/data/settings.json" 2>/dev/null)
[ "$enabled" = 1 ] || { /usr/sbin/cru d K3XrayWatch >/dev/null 2>&1; exit 0; }
case "${0##*/}" in
    V98k3xray.sh) /usr/sbin/cru a K3XrayWatch '* * * * * /koolshare/k3xray/hook.sh' >/dev/null 2>&1 ;;
esac
# 自更新进行中时别插手：install.sh 正在替换插件文件并自行重启代理。
[ -f /tmp/k3xray/update.lock ] && exit 0
# live-metrics 由 Web 状态页按需启停，不常驻（1 Hz 采样曾占 29% CPU）。
[ -L /www/res/k3xray-live.js ] || ln -s /tmp/k3xray/live.json /www/res/k3xray-live.js 2>/dev/null
"$root/control.sh" watch >/dev/null 2>&1
