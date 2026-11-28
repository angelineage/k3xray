(function () {
    "use strict";

    const tlsKeys = ["sni", "fp", "alpn", "ech", "pcs", "vcn"];
    const options = ["type", "security", "host", "path", "mode", "extra", "encryption", ...tlsKeys];

    function parse(link) {
        const parts = /^(vless|trojan):\/\/([^@/?#]+)@(\[[0-9a-f:.]+\]|[^:/?#]+):(\d+)\?([^#]*)(?:#(.*))?$/i.exec(link.trim());
        if (!parts) throw new Error("请输入含端口、传输方式和 TLS 参数的 VLESS 或 Trojan 链接。");
        const [, scheme, user, authority, portText, query, fragment] = parts;
        const protocol = scheme.toLowerCase();
        const params = new URLSearchParams(query);
        const keys = new Set();
        for (const [key, value] of params) {
            if (keys.has(key)) throw new Error("链接参数重复：" + key);
            keys.add(key);
            if (!options.includes(key) && value !== "" &&
                !(key === "allowInsecure" && ["0", "false"].includes(value))) {
                throw new Error("当前版本不支持链接参数：" + key);
            }
        }
        const transport = (params.get("type") || "").replace(/^websocket$/, "ws");
        if (!["ws", "xhttp"].includes(transport)) throw new Error("传输方式须为 WS 或 XHTTP。");
        if ((params.get("security") || (protocol === "trojan" ? "tls" : "")) !== "tls") {
            throw new Error("安全协议须为 TLS。");
        }
        const port = Number(portText);
        if (port < 1 || port > 65535) throw new Error("端口须在 1–65535 之间。");
        const address = new URL("https://" + authority).hostname.replace(/^\[|\]$/g, "");
        const credential = decodeURIComponent(user);
        if (!credential || (protocol === "vless" &&
            !/^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(credential))) {
            throw new Error(protocol === "vless" ? "VLESS 节点需要有效的 UUID。" : "Trojan 节点需要密码。");
        }
        const mode = params.get("mode") || "auto";
        const extra = JSON.parse(params.get("extra") || "{}");
        if (!extra || typeof extra !== "object" || Array.isArray(extra)) throw new Error("XHTTP extra 必须是 JSON 对象。");
        if (!["auto", "packet-up", "stream-up", "stream-one"].includes(mode) ||
            (transport === "ws" && (mode !== "auto" || Object.keys(extra).length))) {
            throw new Error("链接中的 XHTTP 参数与传输方式不匹配。");
        }
        const path = params.get("path") || "/";
        if (!path.startsWith("/")) throw new Error("路径须以 / 开头。");
        return {
            protocol, address, port, credential, transport, path, mode, extra,
            name: (fragment ? decodeURIComponent(fragment).trim() : "") || address,
            host: params.get("host") || "",
            encryption: protocol === "vless" ? params.get("encryption") || "none" : "",
            ...Object.fromEntries(tlsKeys.map(key => [key, params.get(key) || ""]))
        };
    }

    function format(node) {
        const params = new URLSearchParams({ type: node.transport, security: "tls", path: node.path });
        for (const key of ["host", ...tlsKeys]) if (node[key]) params.set(key, node[key]);
        if (node.protocol === "vless") params.set("encryption", node.encryption);
        if (node.transport === "xhttp") {
            params.set("mode", node.mode);
            if (Object.keys(node.extra).length) params.set("extra", JSON.stringify(node.extra));
        }
        const address = node.address.includes(":") ? "[" + node.address + "]" : node.address;
        return node.protocol + "://" + encodeURIComponent(node.credential) + "@" + address + ":" +
            node.port + "?" + params.toString().replace(/\+/g, "%20") + "#" + encodeURIComponent(node.name);
    }

    function parseSubscription(text) {
        let list = text.replace(/^\uFEFF/, "").trim();
        if (!list.includes("://")) {
            const encoded = list.replace(/\s+/g, "").replace(/-/g, "+").replace(/_/g, "/");
            list = new TextDecoder().decode(Uint8Array.from(atob(encoded), char => char.charCodeAt(0)));
        }
        const nodes = [];
        let skipped = 0;
        for (const line of list.split(/\r?\n/).map(value => value.trim()).filter(Boolean)) {
            try { nodes.push(parse(line)); } catch { skipped++; }
        }
        return { nodes, skipped };
    }

    const links = { parse, format, parseSubscription };
    if (typeof module === "object") module.exports = links;
    else window.K3XrayLinks = links;
}());
