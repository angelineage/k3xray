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

def node_config: if node then
  {
    log: {loglevel: "warning", access: "none"},
    inbounds: [{
      tag: "k3-lan", listen: "0.0.0.0", port: $port,
      protocol: "dokodemo-door",
      settings: {network: $network, followRedirect: true},
      streamSettings: {sockopt: {tproxy: "tproxy"}}
    }],
    outbounds: [{
      tag: "node", protocol,
      settings: (
        if .protocol == "vless" then {vnext: [{
          address, port, users: [{id: .credential, encryption: .encryption}]
        }]}
        else {servers: [{address, port, password: .credential}]} end
      ),
      streamSettings: (
        {
          network: (if .transport == "ws" then "websocket" else "xhttp" end),
          security: "tls",
          tlsSettings: (({
            serverName: .sni, fingerprint: .fp, echConfigList: .ech,
            pinnedPeerCertSha256: .pcs, verifyPeerCertByName: .vcn
          } | with_entries(select(.value != ""))) +
            (if .alpn == "" then {} else {alpn: (.alpn | split(","))} end))
        } + (
          if .transport == "ws" then {wsSettings: {path, host}}
          else {xhttpSettings: ({path, host, mode} +
            (if (.extra | length) == 0 then {} else {extra} end))}
          end
        )
      )
    }]
  }
else error("invalid node") end;

if type == "array" then map(try node_config catch null) else node_config end
