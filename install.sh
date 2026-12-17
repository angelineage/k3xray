#!/bin/sh
# K3 Xray - Koolshare Merlin armv7l (384/386) offline installer
# 保留现有 data/（节点、订阅、规则缓存），其余文件覆盖为安装包版本。

set -e

BASE=$(cd "$(dirname "$0")" && pwd)
LOG=/tmp/upload/soft_log.txt

log() {
    echo "[k3xray] $*"
    echo "[k3xray] $*" >> "$LOG" 2>/dev/null || true
}

log "开始安装 K3 Xray"

# 先取 pid 再停：control.sh stop 成功后会删掉 /tmp/k3xray/pid，
# 顺序反过来 cut 就会失败，在 set -e 下整脚本立刻退出（装到一半）。
old_pid=$(cut -d' ' -f1 /tmp/k3xray/pid 2>/dev/null) || old_pid=
/koolshare/k3xray/control.sh stop >/dev/null 2>&1 || true
if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null; then
    log "结束仍在运行的旧内核（pid $old_pid）"
    kill "$old_pid" 2>/dev/null || true
    sleep 1
    kill -9 "$old_pid" 2>/dev/null || true
fi
log "安装包目录：$BASE"

mkdir -p /koolshare/k3xray /koolshare/scripts /koolshare/webs /koolshare/res /www/res /jffs/scripts

# ---------- 主程序（保留已有 data） ----------
KEEP_DATA=0
[ -f /koolshare/k3xray/data/settings.json ] && KEEP_DATA=1
if [ "$KEEP_DATA" = "1" ]; then
    log "检测到已有配置，保留 /koolshare/k3xray/data"
else
    log "首次安装，写入默认 data"
fi

for item in "$BASE"/k3xray/* "$BASE"/k3xray/.[!.]*; do
    [ -e "$item" ] || continue
    name=${item##*/}
    if [ "$KEEP_DATA" = "1" ] && [ "$name" = "data" ]; then
        continue
    fi
    cp -rf "$item" /koolshare/k3xray/
done

# ---------- 脚本 / 页面 / 资源 ----------
# scripts/ 只放插件自己的脚本（k3xray_api.sh / uninstall_k3xray.sh）。
# base.sh / center_config.sh / 软件中心自带的安装器与状态脚本属于
# 软件中心公共文件，由固件自带且会随软件中心升级，插件包不再携带、也不覆盖。
for item in "$BASE"/scripts/*; do
    [ -f "$item" ] || continue
    cp -f "$item" /koolshare/scripts/
done

for item in "$BASE"/webs/*; do
    [ -f "$item" ] || continue
    cp -f "$item" /koolshare/webs/
done

for item in "$BASE"/res/*; do
    [ -f "$item" ] || continue
    cp -f "$item" /koolshare/res/
    cp -f "$item" /www/res/
done

# 旧版内核 / DNS 文件名，改名后不再使用
rm -f /koolshare/k3xray/xray-xwt /koolshare/k3xray/smartdns

for item in "$BASE"/jffs/scripts/*; do
    [ -f "$item" ] || continue
    cp -f "$item" /jffs/scripts/
done

# ---------- 权限 ----------
# 顺序很重要：先按不可执行设一遍，再把可执行文件提回来。
# 之前 644 的通配符排在 755 之后，把 control.sh 等脚本又改回 644，
# 装完以后插件根本停不下来（stop 报 Permission denied）。
chmod 644 /koolshare/k3xray/*.jq \
          /koolshare/webs/Module_k3xray.asp \
          /koolshare/res/k3xray-*.js 2>/dev/null || true
chmod 755 /koolshare/k3xray/*.sh \
          /koolshare/k3xray/xray \
          /koolshare/k3xray/xl_dns \
          /koolshare/k3xray/k3-helper \
          /koolshare/k3xray/dnsclient \
          /koolshare/k3xray/jq \
          /koolshare/scripts/*.sh 2>/dev/null || true
chmod +x /jffs/scripts/* 2>/dev/null || true

# ---------- 软件中心注册 ----------
dbus set softcenter_module_k3xray_name=k3xray
dbus set softcenter_module_k3xray_title="K3 Xray"
dbus set softcenter_module_k3xray_description="VLESS / Trojan - WS / XHTTP - TLS"
dbus set softcenter_module_k3xray_install=4
# 离线安装即代表升到这个版本：版本号必须跟着包走，
# 否则软件中心里仍然显示旧版本，用户会以为没升级成功。
dbus set softcenter_module_k3xray_version=0.5.10

# syslogd 加 -D 折叠内核重复 printk（下次开机由 services-start 再执行一次）
[ -x /jffs/scripts/syslog-dedup.sh ] && /jffs/scripts/syslog-dedup.sh >/dev/null 2>&1 || true

# ---------- 重启插件 ----------
log "重启插件"
/koolshare/k3xray/control.sh stop >/dev/null 2>&1 || true
sleep 1
/koolshare/k3xray/control.sh start >/dev/null 2>&1 || true

log "安装完成"
exit 0
