mark=0x04000000/0x04000000
bypass_mark=0x02000000
table=248
priority=146
chain=K3XRAY_LAN
output=K3XRAY_OUT
input=K3XRAY_IN
dns_chain=K3XRAY_DNS
custom_black_set=k3xr_black
custom_white_set=k3xr_white

load_custom_set() {
    [ -s "$2" ] || return 0
    ipset create "$1" hash:net family inet maxelem 512 || return 1
    : > "$run/$1.owned" || { ipset destroy "$1"; return 1; }
    awk -v set="$1" '{print "add " set " " $0}' "$2" | ipset -exist restore
}

# 批量删除钩子与私有链：每张表只调用一次 iptables-restore --noflush（-D/-F/-X），
# 比旧实现约 20 次 iptables 进程创建快 1 秒以上。只把确实存在的规则写进脚本，
# 任一张表失败就由调用方回退到逐条删除。
remove_firewall_batch() {
    local lan tab script rc=0
    read -r lan < "$run/firewall" || :
    for tab in mangle nat filter; do
        script=$run/fw.del.$tab
        {
            echo "*$tab"
            case "$tab" in
                mangle)
                    iptables -t mangle -C OUTPUT -j "$output" 2>/dev/null && echo "-D OUTPUT -j $output"
                    if [ -n "$lan" ]; then
                        iptables -t mangle -C PREROUTING -i "$lan" -j "$chain" 2>/dev/null &&
                            echo "-D PREROUTING -i $lan -j $chain"
                    fi
                    iptables -t mangle -C PREROUTING -i lo -m mark --mark "$mark" -j "$chain" 2>/dev/null &&
                        echo "-D PREROUTING -i lo -m mark --mark $mark -j $chain"
                    iptables -t mangle -C PREROUTING -j "$chain" 2>/dev/null && echo "-D PREROUTING -j $chain"
                    iptables -t mangle -S "$chain" >/dev/null 2>&1 && echo "-F $chain" && echo "-X $chain"
                    iptables -t mangle -S "$output" >/dev/null 2>&1 && echo "-F $output" && echo "-X $output"
                    ;;
                nat)
                    iptables -t nat -C PREROUTING -m mark --mark "$mark" -j ACCEPT 2>/dev/null &&
                        echo "-D PREROUTING -m mark --mark $mark -j ACCEPT"
                    iptables -t nat -C PREROUTING -j "$dns_chain" 2>/dev/null && echo "-D PREROUTING -j $dns_chain"
                    iptables -t nat -S "$dns_chain" >/dev/null 2>&1 && echo "-F $dns_chain" && echo "-X $dns_chain"
                    ;;
                filter)
                    iptables -C INPUT -j "$input" 2>/dev/null && echo "-D INPUT -j $input"
                    iptables -S "$input" >/dev/null 2>&1 && echo "-F $input" && echo "-X $input"
                    ;;
            esac
            echo COMMIT
        } > "$script" || return 1
        iptables-restore --noflush < "$script" || rc=1
        rm -f "$script"
    done
    return $rc
}

remove_firewall() {
    [ -f "$run/firewall" ] || return 0
    local nat_rules mangle_rules lan
    read -r lan < "$run/firewall" || :
    if ! remove_firewall_batch; then
        while iptables -t mangle -D OUTPUT -j "$output" 2>/dev/null; do :; done
        while iptables -t mangle -D PREROUTING -i lo -m mark --mark "$mark" -j "$chain" 2>/dev/null; do :; done
        if [ -n "$lan" ]; then
            while iptables -t mangle -D PREROUTING -i "$lan" -j "$chain" 2>/dev/null; do :; done
        fi
        while iptables -t mangle -D PREROUTING -j "$chain" 2>/dev/null; do :; done
        while iptables -t nat -D PREROUTING -m mark --mark "$mark" -j ACCEPT 2>/dev/null; do :; done
        while iptables -t nat -D PREROUTING -j "$dns_chain" 2>/dev/null; do :; done
        iptables -t nat -F "$dns_chain" 2>/dev/null
        iptables -t nat -X "$dns_chain" 2>/dev/null
        iptables -t mangle -F "$chain" 2>/dev/null
        iptables -t mangle -X "$chain" 2>/dev/null
        iptables -t mangle -F "$output" 2>/dev/null
        iptables -t mangle -X "$output" 2>/dev/null
        while iptables -D INPUT -j "$input" 2>/dev/null; do :; done
        iptables -F "$input" 2>/dev/null
        iptables -X "$input" 2>/dev/null
    fi
    ip rule del pref "$priority" fwmark "$mark" table "$table" 2>/dev/null
    ip route del local default dev lo table "$table" 2>/dev/null
    # 逐条核对残留（都是毫秒级 -C/-S），替代原来两次整表 -S 文本匹配。
    iptables -t mangle -S "$chain" >/dev/null 2>&1 && return 1
    iptables -t mangle -S "$output" >/dev/null 2>&1 && return 1
    iptables -t nat -S "$dns_chain" >/dev/null 2>&1 && return 1
    iptables -S "$input" >/dev/null 2>&1 && return 1
    iptables -t mangle -C OUTPUT -j "$output" >/dev/null 2>&1 && return 1
    iptables -t mangle -C PREROUTING -i lo -m mark --mark "$mark" -j "$chain" >/dev/null 2>&1 && return 1
    if [ -n "$lan" ]; then
        iptables -t mangle -C PREROUTING -i "$lan" -j "$chain" >/dev/null 2>&1 && return 1
    fi
    iptables -t mangle -C PREROUTING -j "$chain" >/dev/null 2>&1 && return 1
    iptables -t nat -C PREROUTING -m mark --mark "$mark" -j ACCEPT >/dev/null 2>&1 && return 1
    iptables -t nat -C PREROUTING -j "$dns_chain" >/dev/null 2>&1 && return 1
    iptables -C INPUT -j "$input" >/dev/null 2>&1 && return 1
    local owned
    for owned in "$custom_black_set" "$custom_white_set"; do
        [ ! -f "$run/$owned.owned" ] || { ipset destroy "$owned" && rm -f "$run/$owned.owned"; } || return 1
    done
    rm -f "$run/firewall" "$run/fw.expected" "$run"/fw.want.* "$run"/fw.applied.*
    return 0
}

# Render only our private chains. Built-in chains are never flushed.
fw() {
    local tab=$1
    shift
    printf '%s\n' "$*" >> "$run/fw.want.$tab"
}

render_firewall() {
    local protocols=tcp ports=$2 mode=$3 local_proxy=$4 protocol cidr excluded tab
    [ "$1" = 0 ] || protocols="tcp udp"
    for tab in filter nat mangle; do : > "$run/fw.want.$tab" || return 1; done
    fw mangle -N "$chain" || return 1
    fw filter -N "$input" || return 1
    fw mangle -A "$chain" -m addrtype --dst-type LOCAL -j RETURN || return 1
    excluded="0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16
        172.16.0.0/12 192.168.0.0/16 198.18.0.0/15 224.0.0.0/4 240.0.0.0/4 \
        $(ip -4 route show dev "$lan" scope link | awk '$1 ~ /^[0-9]+\./ {print $1}')"
    for cidr in $excluded; do
        fw mangle -A "$chain" -d "$cidr" -j RETURN || return 1
    done
    # Pin the port decision to each non-web TCP flow. Preserve a transparent
    # socket accepted before upgrading from a version without the connmark.
    local scope_mark=0x08000000/0x08000000
    if [ "$ports" = all ]; then
        fw mangle -A "$chain" -p tcp -m multiport ! --dports 80,443 --syn -m state --state NEW \
            -j CONNMARK --set-xmark "$scope_mark" || return 1
    fi
    fw mangle -A "$chain" -p tcp -m multiport ! --dports 80,443 -m connmark ! --mark "$scope_mark" \
        -m state --state ESTABLISHED -m socket --transparent -j CONNMARK --set-xmark "$scope_mark" &&
        fw mangle -A "$chain" -p tcp -m multiport ! --dports 80,443 -m connmark ! --mark "$scope_mark" -j RETURN || return 1
    if [ "$local_proxy" = 1 ]; then
        add_router_output "$protocols" "$ports" "$excluded
            $(ip -4 route show scope link | awk '$1 ~ /^[0-9]+\./ && $0 !~ / dev lo( |$)/ {print $1}')" || return 1
        fw filter -A "$input" -i lo -m mark --mark "$mark" -j ACCEPT || return 1
    fi
    if [ -s "$run/black_ips" ] || [ -s "$run/white_ips" ]; then
        modprobe xt_set.ko >/dev/null 2>&1 || :
        if [ -s "$run/black_ips" ]; then
            for protocol in $protocols; do
                tproxy_rule -A "$protocol" "$ports" "$forced_port" -m set --match-set "$custom_black_set" dst || return 1
            done
        fi
        if [ -s "$run/white_ips" ]; then
            fw mangle -A "$chain" -m set --match-set "$custom_white_set" dst -j RETURN || return 1
        fi
    fi
    if [ "$mode" = whitelist ]; then
        modprobe xt_set.ko >/dev/null 2>&1 || :
        fw mangle -A "$chain" -m set --match-set "$dns_china_set" dst \
            -m set ! --match-set "$dns_trust_set" dst -j RETURN || return 1
    fi
    for protocol in $protocols; do
        tproxy_rule -A "$protocol" "$ports" "$port" || return 1
    done
    fw filter -A "$input" -i "$lan" -m mark --mark "$mark" -j ACCEPT || return 1
    for protocol in $protocols; do
        fw filter -A "$input" -p "$protocol" --dport "$port" -j DROP || return 1
        if [ -s "$run/black_ips" ]; then
            fw filter -A "$input" -p "$protocol" --dport "$forced_port" -j DROP || return 1
        fi
    done
    fw nat -N "$dns_chain" || return 1
    for protocol in tcp udp; do
        fw nat -A "$dns_chain" -i "$lan" -m addrtype --dst-type LOCAL \
            -p "$protocol" --dport 53 -j REDIRECT --to-ports "$dns_port" || return 1
        fw filter -A "$input" -i "$lan" -p "$protocol" --dport "$dns_port" -j ACCEPT || return 1
        fw filter -A "$input" -i lo -d 127.0.0.1 -p "$protocol" --dport "$dns_port" -j ACCEPT || return 1
        fw filter -A "$input" -p "$protocol" --dport "$dns_port" -j DROP || return 1
    done
    fw filter -I INPUT 1 -j "$input" &&
        fw nat -I PREROUTING 1 -m mark --mark "$mark" -j ACCEPT &&
        fw nat -I PREROUTING 1 -j "$dns_chain" &&
        fw mangle -I PREROUTING 1 -i "$lan" -j "$chain" || return 1
    if [ "$local_proxy" = 1 ]; then
        fw mangle -I PREROUTING 1 -i lo -m mark --mark "$mark" -j "$chain" &&
            fw mangle -I OUTPUT 1 -j "$output" || return 1
    fi
}

add_router_output() {
    local protocol cidr ports=$2
    fw mangle -N "$output" &&
        fw mangle -A "$output" -o lo -j RETURN &&
        fw mangle -A "$output" -m mark --mark "$bypass_mark/$bypass_mark" -j RETURN &&
        fw mangle -A "$output" -m addrtype --dst-type LOCAL,BROADCAST,MULTICAST -j RETURN || return 1
    for cidr in $(printf '%s\n' $3 | awk '!seen[$0]++'); do
        fw mangle -A "$output" -d "$cidr" -j RETURN || return 1
    done
    # The firmware resolver and time sync must work before Xray can connect.
    fw mangle -A "$output" -p tcp --dport 53 -j RETURN &&
        fw mangle -A "$output" -p udp -m multiport --dports 53,123 -j RETURN || return 1
    for protocol in $1; do
        router_mark_rule -A "$protocol" "$ports" || return 1
    done
}

router_mark_rule() {
    local operation=$1 protocol=$2 ports=$3
    set -- "$operation" "$output" -p "$protocol"
    if [ "$ports" = web ]; then set -- "$@" -m multiport --dports 80,443; fi
    # Mark the local flow on its first outbound packet. Replies to incoming
    # connections have no mark, so router services keep their original path.
    if [ "$protocol" = tcp ]; then set -- "$@" --syn; fi
    fw mangle "$@" -m state --state NEW -j CONNMARK --set-xmark "$mark" &&
        fw mangle "$operation" "$output" -p "$protocol" -m connmark --mark "$mark" \
            -j MARK --set-xmark "$mark"
}

tproxy_rule() {
    local operation=$1 protocol=$2 port_scope=$3 destination=$4
    shift 4
    set -- "$operation" "$chain" -p "$protocol" "$@"
    if [ "$protocol" = udp ] && [ "$port_scope" = web ]; then set -- "$@" -m multiport --dports 80,443; fi
    fw mangle "$@" -j TPROXY --on-port "$destination" --tproxy-mark "$mark"
}

# Read only plugin chains and hooks. Ignore counters and unrelated firmware rules.
firewall_snapshot() (
    set -o pipefail
    iptables-save | awk '
        /^\*/ {table=substr($0,2)}
        /^:K3XRAY_(LAN|OUT|IN|DNS) / {print table, $1; next}
        /^-A K3XRAY_(LAN|OUT|IN|DNS) / ||
            (table=="mangle" && (/^-A PREROUTING .* -j K3XRAY_LAN$/ || $0=="-A PREROUTING -j K3XRAY_LAN" || $0=="-A OUTPUT -j K3XRAY_OUT")) ||
            (table=="filter" && $0=="-A INPUT -j K3XRAY_IN") ||
            (table=="nat" && $0=="-A PREROUTING -j K3XRAY_DNS") ||
            (table=="nat" && $0=="-A PREROUTING -m mark --mark 0x4000000/0x4000000 -j ACCEPT") {print table, $0}
    '
)

routing_ready() {
    ip rule show | grep -q "^$priority:.*fwmark 0x4000000/0x4000000 lookup $table" &&
        ip route show table "$table" 2>/dev/null | grep -q '^local default dev lo'
}

firewall_ready() {
    [ -s "$run/fw.expected" ] && routing_ready && dns_sets_ready &&
        firewall_snapshot > "$run/fw.current" && cmp -s "$run/fw.expected" "$run/fw.current"
}

ensure_routes() {
    local routes rules
    routes=$(ip route show table "$table" 2>/dev/null)
    rules=$(ip rule show | grep "^$priority:" || :)
    case "$routes" in ''|'local default dev lo'*) ;; *) return 1;; esac
    case "$rules" in ''|*"fwmark 0x4000000/0x4000000 lookup $table"*) ;; *) return 1;; esac
    if [ -z "$routes" ]; then ip route add local default dev lo table "$table" || return 1; fi
    if [ -z "$rules" ]; then ip rule add pref "$priority" fwmark "$mark" table "$table" || return 1; fi
    routing_ready
}

apply_firewall() {
    local lan tab cmdset protocol restored=0
    lan=$(nvram get lan_ifname)
    case "$lan" in ''|*[!a-zA-Z0-9_.-]*) return 1;; esac
    [ -d "/sys/class/net/$lan" ] && [ -s "$run/firewall" ] || return 1
    for tab in "$custom_black_set:black_ips" "$custom_white_set:white_ips"; do
        [ -s "$run/${tab#*:}" ] || continue
        if [ -f "$run/${tab%:*}.owned" ] && ipset list -n | grep -Fxq "${tab%:*}"; then continue; fi
        load_custom_set "${tab%:*}" "$run/${tab#*:}" || return 1
    done
    repair_dns_sets || return 1
    modprobe xt_socket.ko >/dev/null 2>&1 || :
    render_firewall "$@" && ensure_routes && firewall_snapshot > "$run/fw.current" || return 1
    for tab in filter nat mangle; do
        awk -v t="$tab" '$1==t {print}' "$run/fw.current" > "$run/fw.table"
        if [ -s "$run/fw.expected" ] && cmp -s "$run/fw.applied.$tab" "$run/fw.want.$tab" &&
            awk -v t="$tab" '$1==t {print}' "$run/fw.expected" | cmp -s - "$run/fw.table"; then continue; fi
        # Restore a single table atomically, preserving other services and their counters.
        # If only an entry hook disappeared, leave even the private chains untouched.
        cmdset=$run/fw.restore
        awk -v force="$(if cmp -s "$run/fw.applied.$tab" "$run/fw.want.$tab"; then echo 0; else echo 1; fi)" -v t="$tab" -v expected="$run/fw.expected" '
            BEGIN {print "*" t}
            FILENAME==ARGV[1] {
                sub(/^[^ ]+ /,"")
                if ($0 ~ /^:/) {chain[substr($1,2)]=1; own=own $0 "\n"}
                else if ($2 ~ /^K3XRAY_/) own=own $0 "\n"
                else {sub(/^-A /,"-D "); hooks[++n]=$0}
                next
            }
            FILENAME==ARGV[2] {
                if (!initialized) {
                    initialized=1
                    while ((getline row < expected)>0) {
                        if (sub("^" t " ", "", row) && (row ~ /^:/ || row ~ /^-A K3XRAY_/)) prior=prior row "\n"
                    }
                    close(expected)
                    body=(own!=prior || !prior || force)
                    for(i=1;i<=n;i++) print hooks[i]
                }
                if ($1=="-I") {print; next}
                if (!body) next
                if ($1=="-N" && chain[$2]) {print "-F", $2; next}
                print
            }
            END {print "COMMIT"}
        ' \
            "$run/fw.table" "$run/fw.want.$tab" > "$cmdset" || return 1
        iptables-restore --noflush < "$cmdset" || return 1
        cp "$run/fw.want.$tab" "$run/fw.applied.$tab" || return 1
        restored=1
    done
    # 只有真的动过表才需要再快照一次（~1 秒）；三张表都跳过时，上面的逐表比对
    # 已经证明现状与 fw.expected 一致。末尾不再重跑 firewall_ready（那会再快照
    # 一次），独立复验由 launch_runtime 的 firewall_ready 完成。
    if [ "$restored" = 1 ]; then
        firewall_snapshot > "$run/fw.verified" && mv -f "$run/fw.verified" "$run/fw.expected" || return 1
    fi
    printf '%s\n' "$lan" > "$run/firewall" || return 1
    routing_ready && dns_sets_ready
}

add_firewall() {
    local lan
    [ -z "$(ip route show table "$table" 2>/dev/null)" ] || return 1
    if ip rule show | grep -q "^$priority:"; then return 1; fi
    if iptables -t mangle -S "$chain" >/dev/null 2>&1 ||
        iptables -t mangle -S "$output" >/dev/null 2>&1 ||
        iptables -t nat -S "$dns_chain" >/dev/null 2>&1 ||
        iptables -S "$input" >/dev/null 2>&1 ||
        iptables -t nat -C PREROUTING -m mark --mark "$mark" -j ACCEPT >/dev/null 2>&1; then return 1; fi
    lan=$(nvram get lan_ifname)
    printf '%s\n' "$lan" > "$run/firewall" || return 1
    modprobe xt_TPROXY.ko >/dev/null 2>&1 || :
    apply_firewall "$@"
}
