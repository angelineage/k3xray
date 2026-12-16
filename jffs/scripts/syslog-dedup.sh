#!/bin/sh
# 固件内核（2.6.36.4brcmarm）内置代码会成批 printk "out_fd is a pipe"（优先级 4），
# 把 /tmp/syslog.log 与 dmesg 环形缓冲刷满、挤掉真正的日志。该字符串不在任何可加载
# 模块或用户态程序里，属于内核镜像本身，插件侧无法消除来源；这里让 syslogd 以
# -D（丢弃连续重复行）运行，把成批的相同行折叠成一行。
PATH=/sbin:/usr/sbin:/bin:/usr/bin
ps_out=$(ps)
case "$ps_out" in
    *"syslogd "*"-D"*) exit 0 ;;
esac
size=$(nvram get log_size 2>/dev/null)
case "$size" in ''|*[!0-9]*) size=256 ;; esac
level=$(nvram get log_level 2>/dev/null)
case "$level" in ''|*[!0-9]*) level=6 ;; esac
for p in $(echo "$ps_out" | awk '$5 ~ /syslogd$/ {print $1}'); do
    kill "$p" 2>/dev/null
done
i=0
while [ "$i" -lt 20 ]; do
    echo "$(ps)" | grep -q "syslogd -" || break
    usleep 100000 2>/dev/null || sleep 1
    i=$((i + 1))
done
/sbin/syslogd -m 0 -S -D -O /tmp/syslog.log -s "$size" -l "$level"
exit 0
