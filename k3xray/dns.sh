dns_china_set=k3xr_cn
dns_trust_set=k3xr_gfw
default_trust_dns=https://8.8.8.8/dns-query,https://1.0.0.1/dns-query
default_china_dns=wan,119.28.28.28

wan_dns_servers() {
    local unit=0
    if [ "$(nvram get wan1_primary)" = 1 ]; then unit=1; fi
    nvram get "wan${unit}_dns" | awk '{
        for (i=1; i<=NF; i++) {
            if (split($i, octet, /[.]/) != 4 || seen[$i]++) continue
            if (octet[1] < 1 || octet[1] == 127 || octet[1] >= 224) continue
            for (n=1; n<=4; n++) if (octet[n] !~ /^[0-9][0-9]?[0-9]?$/ || octet[n]>255) break
            if (n == 5) { printf "%s%s", separator, $i; separator=" " }
        }
    } END { print "" }'
}

dns_upstream_current() {
    local china=${china_dns:-$default_china_dns} configured
    case ",$china," in
        *,wan,*)
            read -r configured < "$run/dns.conf" && [ "$configured" = "# WAN DNS=$(wan_dns_servers)" ] ;;
        *) return 0 ;;
    esac
}

write_servers() {
    local group=$1 list=$2 bypass=${3:-0} wan_servers=${4:-} server addresses address scheme tls_name first=1
    local old_ifs=$IFS
    IFS=,
    set -- $list
    IFS=$old_ifs
    for server do
        case "$server" in
            wan) scheme=server; addresses=$wan_servers ;;
            https://*) scheme=server-https; addresses=$server ;;
            tcp://*) scheme=server-tcp; addresses=${server#tcp://} ;;
            udp://*) scheme=server; addresses=${server#udp://} ;;
            *) scheme=server-tcp; addresses=$server ;;
        esac
        for address in $addresses; do
            printf '%s %s -group %s -exclude-default-group' "$scheme" "$address" "$group"
            if [ "$group" = k3trust ]; then
                printf ' -proxy k3node'
                case "$address" in
                    https://1.0.0.1/dns-query|https://1.1.1.1/dns-query) tls_name=cloudflare-dns.com ;;
                    https://8.8.8.8/dns-query|https://8.8.4.4/dns-query) tls_name=dns.google ;;
                    https://9.9.9.9/dns-query|https://149.112.112.112/dns-query) tls_name=dns.quad9.net ;;
                    *) tls_name= ;;
                esac
                if [ -n "$tls_name" ]; then
                    printf ' -host-name %s -http-host %s -tls-host-verify %s' "$tls_name" "$tls_name" "$tls_name"
                fi
            fi
            if [ "$bypass" != 0 ]; then printf ' -set-mark %s' "$bypass"; fi
            if [ "$first" = 0 ]; then printf ' -fallback'; fi
            printf '\n'
        done
        if [ -n "$addresses" ]; then first=0; fi
    done
}

# 只保留可识别的上游（wan 关键字、点分 IPv4、带协议的地址）。
# 历史设置里可能残留 "auto" 之类的脏值，直接写进配置会变成无效上游（如 server-tcp auto）。
clean_upstreams() {
    local token cleaned= old_ifs=$IFS
    IFS=,
    for token in $1; do
        case "$token" in
            wan|http://*|https://*|tcp://*|udp://*) cleaned="$cleaned$token," ;;
            '') ;;
            *)
                case "$token" in
                    *[!0-9.]*) ;;
                    *) printf '%s\n' "$token" | grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$' &&
                        cleaned="$cleaned$token," ;;
                esac ;;
        esac
    done
    IFS=$old_ifs
    printf '%s' "${cleaned%,}"
}

write_dns_config() {
    local trust=${1:-$default_trust_dns}
    local china=${2:-$default_china_dns} lan_domain china_domains=$run/chn-domains trust_domains=$run/gfw-domains
    local wan_servers=
    trust=$(clean_upstreams "$trust")
    [ -n "$trust" ] || trust=$default_trust_dns
    china=$(clean_upstreams "$china")
    [ -n "$china" ] || china=$default_china_dns
    if [ -s "$run/black_domains" ] || [ -s "$run/white_domains" ]; then
        merge_dns_domains || return 1
        china_domains=$run/dns-chn-domains
        trust_domains=$run/dns-gfw-domains
    fi
    case ",$china," in *,wan,*) wan_servers=$(wan_dns_servers) ;; esac
    # A configuration with only automatic DNS still needs a server when the WAN has no DNS addresses.
    case "$china:$wan_servers" in wan:|wan,wan:) china=${default_china_dns#*,} ;; esac
    lan_domain=$(nvram get lan_domain)
    {
        printf '# WAN DNS=%s\n' "$wan_servers"
        printf 'bind 0.0.0.0:%s -group k3trust\nbind-tcp 0.0.0.0:%s -group k3trust\n' "$dns_port" "$dns_port"
        printf 'proxy-server socks5://127.0.0.1:%s -name k3node\n' "$socks_port"
        printf '%s\n' 'speed-check-mode none' 'dualstack-ip-selection no' 'force-AAAA-SOA yes' \
            'cache-size 8192' 'cache-persist no' 'prefetch-domain yes' 'serve-expired yes' \
            'serve-expired-ttl 60' \
            'log-level warn' 'log-console yes' 'ca-file /etc/ssl/certs/ca-certificates.crt'
        write_servers k3china "$china" "${3:-0}" "$wan_servers"
        write_servers k3trust "$trust"
        write_servers k3local "$china" "${3:-0}" "$wan_servers"
        printf 'domain-set -name k3china -file %s\n' "$china_domains"
        printf 'domain-set -name k3trust -file %s\n' "$trust_domains"
        printf 'domain-rules /domain-set:k3china/ -n k3china -p #4:%s\n' "$dns_china_set"
        printf 'domain-rules /domain-set:k3trust/ -n k3trust -p #4:%s\n' "$dns_trust_set"
        printf 'nameserver /%s/k3local\n' lan local localhost home.arpa in-addr.arpa ip6.arpa
        case "$lan_domain" in ''|*[!A-Za-z0-9.-]*) ;; *) printf 'nameserver /%s/k3local\n' "$lan_domain";; esac
    } > "$run/dns.pending"
}

dns_running() {
    local birth
    [ -r "$run/dns.pid" ] && read -r dns_pid birth < "$run/dns.pid" &&
        process_is "$dns_pid" "$birth" "$root/smartdns"
}

dns_sets_ready() {
    local names
    names=$(ipset list -n) || return 1
    printf '%s\n' "$names" | grep -Fxq "$dns_china_set" &&
        printf '%s\n' "$names" | grep -Fxq "$dns_trust_set"
}

repair_dns_sets() {
    [ "$(cat "$run/dns-sets" 2>/dev/null)" = both ] || return 1
    ipset -exist create "$dns_china_set" hash:ip family inet timeout 1800 maxelem 16384 &&
        ipset -exist create "$dns_trust_set" hash:ip family inet timeout 1800 maxelem 16384
}

start_dns() {
    ipset create "$dns_china_set" hash:ip family inet timeout 1800 maxelem 16384 || return 1
    : > "$run/dns-sets"
    ipset create "$dns_trust_set" hash:ip family inet timeout 1800 maxelem 16384 || return 1
    printf '%s\n' both > "$run/dns-sets"
    mv -f "$run/dns.pending" "$run/dns.conf" || return 1
    launch_dns_process
}

launch_dns_process() {
    nohup "$root/smartdns" -f -p - -c "$run/dns.conf" 7>&- 8>&- 9>&- </dev/null >"$run/dns.log" 2>&1 &
    local started=$!
    if ! record_process "$run/dns.pid" "$started"; then kill "$started" 2>/dev/null || :; return 1; fi
}

stop_dns_process() {
    local attempt
    if dns_running; then
        kill "$dns_pid" 2>/dev/null || :
        # Allow the foreground resolver to release its listening sockets before a reload.
        attempt=0
        while [ "$attempt" -lt 30 ]; do
            dns_running || break
            usleep 100000 2>/dev/null || sleep 1
            attempt=$((attempt + 1))
        done
        if dns_running; then kill -KILL "$dns_pid" 2>/dev/null || :; fi
    fi
    rm -f "$run/dns.pid"
}

dns_ready() {
    dns_running && listeners_open "tcp:$(printf '%04X' "$dns_port") udp:$(printf '%04X' "$dns_port")"
}

wait_dns() {
    local attempt=0
    while [ "$attempt" -lt 30 ]; do
        dns_ready && return 0
        dns_running || return 1
        usleep 200000 2>/dev/null || sleep 1
        attempt=$((attempt + 1))
    done
    dns_ready
}

refresh_dns() {
    local bypass=0
    [ "$proxy_local" = 0 ] || bypass=$((bypass_mark))
    write_dns_config "$1" "$2" "$bypass" || return 1
    if dns_ready && cmp -s "$run/dns.conf" "$run/dns.pending"; then
        rm -f "$run/dns.pending"
        return 0
    fi
    # Keep the IP sets attached to the firewall while replacing just the resolver.
    if [ -s "$run/dns.conf" ]; then cp "$run/dns.conf" "$run/dns.previous" || return 1
    else rm -f "$run/dns.previous"; fi
    stop_dns_process
    if mv -f "$run/dns.pending" "$run/dns.conf" && launch_dns_process && wait_dns; then
        rm -f "$run/dns.previous"
        return 0
    fi
    stop_dns_process
    if [ -s "$run/dns.previous" ] && mv -f "$run/dns.previous" "$run/dns.conf"; then
        launch_dns_process && wait_dns && activity_note '已恢复此前的 DNS 设置'
    fi
    return 1
}

stop_dns() {
    stop_dns_process
    if [ -f "$run/dns-sets" ]; then
        ipset destroy "$dns_china_set" 2>/dev/null || :
        if [ "$(cat "$run/dns-sets")" = both ]; then ipset destroy "$dns_trust_set" 2>/dev/null || :; fi
    fi
    rm -f "$run/dns.pid" "$run/dns-sets" "$run/dns.conf"
}
