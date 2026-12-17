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
    [ "$("$jq" -r .wan_snapshot "$run/dns.conf")" = "$(wan_dns_servers)" ]
}

write_dns_config() {
    local profile wan lan cn=$run/chn-domains gfw=$run/gfw-domains
    profile=$(xl_profile) || return 1
    wan=$(wan_dns_servers)
    lan=$(nvram get lan_domain)
    if [ -s "$run/black_domains" ] || [ -s "$run/white_domains" ]; then
        merge_dns_domains || return 1
        cn=$run/dns-chn-domains; gfw=$run/dns-gfw-domains
    fi
    if [ -x "$root/k3-helper" ]; then
        printf '%s\n' "$profile" | "$root/k3-helper" render-dns "$wan" "$lan" "$dns_port" "$socks_port" "${3:-0}" "$run/xl_dns.log" "$cn" "$gfw" "$default_china_dns" "$default_trust_dns" "${4:-$(rules_path)}/chnroute.txt" > "$run/dns.pending" &&
        "$root/xl_dns" --check -c "$run/dns.pending" > "$run/xl-check.log" 2>&1
        return $?
    fi
    "$jq" -cne --argjson p "$profile" --arg wan "$wan" --arg lan "$lan" --arg port "$dns_port" --arg socks "$socks_port" --argjson mark "${3:-0}" --arg log "$run/xl_dns.log" --arg cn "$cn" --arg gfw "$gfw" --arg dc "$default_china_dns" --arg dt "$default_trust_dns" --arg route "${4:-$(rules_path)}/chnroute.txt" '
      def fallback($x;$d): if $x=="" then $d else $x end;
      def china: fallback($p.china;$dc)|split(",") | map(if .=="wan" then ($wan|split(" ")[]|select(length>0)|"udp://"+.) elif contains("://") then . else "tcp://"+. end) | if length==0 then ["tcp://119.28.28.28"] else . end | map({url:.});
      def host: if IN("https://8.8.8.8/dns-query","https://8.8.4.4/dns-query") then "dns.google" elif IN("https://1.1.1.1/dns-query","https://1.0.0.1/dns-query") then "cloudflare-dns.com" elif IN("https://9.9.9.9/dns-query","https://149.112.112.112/dns-query") then "dns.quad9.net" else null end;
      def trust: fallback($p.trust;$dt)|split(",")|map({url:.,host:host,proxy:("socks5h://127.0.0.1:"+$socks)}+ (if $p.ecs=="" then {} else {ecs:$p.ecs} end));
      {wan_snapshot:$wan,mode:"split",listen:[("0.0.0.0:"+$port)],$mark,no_ipv6:true,default_tag:(if $p.dual then "none" else "gfw" end),chnlist_first:false,cache_size:$p.cache_size,cache_stale:$p.cache_stale,
       ipset_refresh_secs:600,log_file:$log,china_upstreams:china,trust_upstreams:trust,chnroute_file:(if $p.dual then $route else "" end),
       local_upstreams:[{url:"udp://127.0.0.1:53"}],local_domains:(["lan","local","localhost","home.arpa","in-addr.arpa","ip6.arpa"]+[$lan|select(test("^[A-Za-z0-9.-]+$"))]),
       lists:[{tag:"chn",file:$cn,ipset:"k3xr_cn"},{tag:"gfw",file:$gfw,ipset:"k3xr_gfw"}]}
    ' > "$run/dns.pending" && "$root/xl_dns" --check -c "$run/dns.pending" > "$run/xl-check.log" 2>&1
}

dns_probe() {
    local answer
    answer=$("$root/dnsclient" -4 -q -p "$dns_port" -t 4 -i 1 @127.0.0.1 example.com 2>/dev/null) && [ -n "$answer" ]
}
dns_running() {
    local birth
    [ -r "$run/dns.pid" ] && read -r dns_pid birth < "$run/dns.pid" &&
        process_is "$dns_pid" "$birth" "$root/xl_dns"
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
    nohup "$root/xl_dns" -c "$run/dns.conf" 7>&- 8>&- 9>&- </dev/null >"$run/dns.log" 2>&1 &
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
    if mv -f "$run/dns.pending" "$run/dns.conf" && launch_dns_process && wait_dns && { [ "${3:-}" != probe ] || dns_probe; }; then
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
