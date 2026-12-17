def entries: split("\n") | map(rtrimstr("\r") | select(length > 0));
def target($tag):
    if $tag == "node" then
        (if $lb then {balancerTag: "lb"} else {outboundTag: "node"} end)
    else {outboundTag: $tag} end;
def domain_rule($list; $tag): {
    type: "field", domain: ($list | entries | map("domain:" + .))
} + target($tag);

(.routing.balancers // []) as $balancers
| .inbounds[0].sniffing = {enabled:true, destOverride:["http","tls","quic"], routeOnly:false}
| .outbounds += [{tag:"direct", protocol:"freedom"}]
| .routing = ({
    domainStrategy:(if $mode == "whitelist" then "IPIfNonMatch" else "AsIs" end),
    rules: (([domain_rule($black; "node"), domain_rule($white; "direct")] | map(select(.domain | length > 0))) +
        (if $mode == "global" then [] else [domain_rule($gfw; "node")] end) +
        (if $mode == "whitelist" then [
            {type:"field", ip:($route | entries), outboundTag:"direct"}
        ] | (if $chn == "" then . else [domain_rule($chn;"direct")] + . end)
        elif $mode == "blacklist" then [
            {type:"field", network:"tcp,udp", outboundTag:"direct"}
        ] else [] end) +
        (if $lb then [{type:"field", network:"tcp,udp", balancerTag:"lb"}] else [] end))
} + (if $lb and ($balancers | length) > 0 then {balancers: $balancers} else {} end))
