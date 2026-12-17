.inbounds += [{
    tag: "k3-dns-relay", listen: "127.0.0.1", port: $socks_port,
    protocol: "socks", settings: {auth:"noauth", udp:true}
}]
# M1/M2: SOCKS 工作模式下新增对 LAN 开放的入口，供客户端手动配置代理；网关模式不监听。
# 不注入强制 node 规则，沿用 config.jq/routing.jq 的既有分流；sniffing 使域名分流生效。
| if $lan_socks == 1 then .inbounds += [{
    tag: "k3-lan-socks", listen: "0.0.0.0", port: $lan_socks_port,
    protocol: "socks", settings: {auth:"noauth", udp:true},
    sniffing: {enabled:true, destOverride:["http","tls","quic"], routeOnly:false}
}] else . end
| .dns = {queryStrategy:"UseIPv4", servers:["tcp+local://127.0.0.1:" + ($dns_port | tostring)]}
| .routing = (.routing // {domainStrategy:"AsIs",rules:[]})
| .routing.rules = [{type:"field",inboundTag:["k3-dns-relay"]} +
    (if $lb then {balancerTag:"lb"} else {outboundTag:"node"} end)] + .routing.rules
| if ($ARGS.named.bypass // 0) != 0 then
    .outbounds[].streamSettings.sockopt.mark = $ARGS.named.bypass
else . end
| if $force then
    .inbounds += [(.inbounds[0] | .tag="k3-force" | .port=$forced_port | del(.sniffing))]
    | .routing = (.routing // {domainStrategy:"AsIs", rules:[]})
    | .routing.rules = [{type:"field",inboundTag:["k3-force"]} +
        (if $lb then {balancerTag:"lb"} else {outboundTag:"node"} end)] + .routing.rules
else . end

| .stats = {}
| .metrics = {listen:"127.0.0.1:10084"}
| .policy.system += {statsOutboundUplink:true, statsOutboundDownlink:true}
