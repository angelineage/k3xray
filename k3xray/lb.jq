# 多节点负载均衡配置模板：输入为节点配置数组（按节点池顺序），输出一份完整
# 的 Xray 基础配置（inbounds + 多个出站 + observatory + balancer）。
# 参数：--argjson port / --arg network / --arg strategy
def nonempty($max): type == "string" and length > 0 and length <= $max;
def clean($max): type == "string" and length <= $max and test("[\\x00-\\x1f\\x7f]") == false;
def node:
  type == "object"
  and (.name | nonempty(96) and clean(96))
  and (.address | nonempty(253) and test("^[A-Za-z0-9._:-]+$"))
  and (.port | type == "number" and floor == . and . > 0 and . <= 65535)
  and (.credential | nonempty(256) and clean(256))
  and (.protocol == "vless" or .protocol == "trojan")
  and (if .protocol == "vless"
       then (.credential | test("^[a-fA-F0-9]{8}(-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$"))
       else true end)
  and (.transport == "ws" or .transport == "xhttp")
  and (.path | clean(1024) and startswith("/"))
  and (.host | clean(253))
  and (.sni | clean(253) and test("^[A-Za-z0-9._:-]*$"))
  and (.fp | test("^[A-Za-z0-9_-]{0,32}$"))
  and (.alpn | test("^([A-Za-z0-9./_-]+(,[A-Za-z0-9./_-]+)*)?$"))
  and (.ech | clean(1536))
  and (.pcs | clean(512))
  and (.vcn | clean(512))
  and (.encryption | clean(1536))
  and (.mode == "auto" or .mode == "packet-up" or .mode == "stream-up" or .mode == "stream-one")
  and (.extra | type == "object")
  and (all(.extra | to_entries[];
      (.key | IN("headers", "xPaddingBytes", "xPaddingObfsMode", "xPaddingKey",
        "xPaddingHeader", "xPaddingPlacement", "xPaddingMethod", "noGRPCHeader",
        "noSSEHeader", "scMaxEachPostBytes", "scMinPostsIntervalMs",
        "scMaxBufferedPosts", "scStreamUpServerSecs", "xmux"))));
def outbound($index):
  . as $n | {
    tag: ("lb-" + ($index | tostring)),
    protocol: $n.protocol,
    settings: (
      if $n.protocol == "vless" then {vnext: [{
        address: $n.address, port: $n.port, users: [{id: $n.credential, encryption: $n.encryption}]
      }]}
      else {servers: [{address: $n.address, port: $n.port, password: $n.credential}]} end
    ),
    streamSettings: (
      {
        network: (if $n.transport == "ws" then "websocket" else "xhttp" end),
        security: "tls",
        tlsSettings: (({
          serverName: $n.sni, fingerprint: $n.fp, echConfigList: $n.ech,
          pinnedPeerCertSha256: $n.pcs, verifyPeerCertByName: $n.vcn
        } | with_entries(select(.value != ""))) +
          (if $n.alpn == "" then {} else {alpn: ($n.alpn | split(","))} end))
      } + (
        if $n.transport == "ws" then {wsSettings: {path: $n.path, host: $n.host}}
        else {xhttpSettings: ({path: $n.path, host: $n.host, mode: $n.mode} +
          (if ($n.extra | length) == 0 then {} else {extra: $n.extra} end))}
        end
      )
    )
  };

if type == "array" and length >= 2 and length <= 8 and all(.[]; node) and
   (["leastPing", "leastLoad", "random", "roundRobin"] | index($strategy)) != null then
  . as $nodes |
  [range(0; ($nodes | length)) | "lb-" + tostring] as $tags |
  {
    log: {loglevel: "warning", access: "none"},
    inbounds: [{
      tag: "k3-lan", listen: "0.0.0.0", port: $port,
      protocol: "dokodemo-door",
      settings: {network: $network, followRedirect: true},
      streamSettings: {sockopt: {tproxy: "tproxy"}}
    }],
    outbounds: [range(0; ($nodes | length)) as $i | ($nodes[$i] | outbound($i))],
    observatory: {
      subjectSelector: $tags,
      probeUrl: "https://www.gstatic.com/generate_204",
      probeInterval: "60s",
      probeTimeout: "10s",
      enableConcurrency: true
    },
    routing: {
      balancers: [{tag: "lb", selector: $tags, strategy: {type: $strategy}}],
      rules: [{type: "field", network: "tcp,udp", balancerTag: "lb"}]
    }
  }
else error("invalid load balance pool") end
