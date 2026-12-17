(function () {
    "use strict";

    const element = id => document.getElementById(id);
    const { format, parseSubscription } = window.K3XrayLinks;
    const messages = {
        conflict: "K3 Clash / fancyss 等代理插件正在运行，请先关闭后再启动。",
        firewall: "透明代理规则加载失败，已撤销本次规则。",
        config: "Xray 配置校验失败，请检查链接参数。",
        core: "核心启动失败，请查看 /tmp/k3xray/service.log。",
        port: "透明代理端口 10082 已被占用。",
        missing: "节点已不存在。",
        active: "请先关闭代理或选用其他节点，再删除此节点。",
        lb_pool: "负载均衡节点需要 2–8 个不同的普通节点。",
        lb_member: "该节点正被负载均衡节点使用，请先编辑或删除对应的均衡节点。",
        lb_export: "负载均衡节点不能导出为分享链接，请只选择普通节点。",
        lb_name: "负载均衡节点名称必须为「负载均衡-*」格式。",
        storage: "无法写入配置，请检查 JFFS 空间。",
        limit: "节点数已达到 128 个。",
        size: "节点链接过长。",
        dns: "DNS 格式无效。支持 IPv4、udp://IPv4、tcp://IPv4 和 HTTPS DoH。国内 DNS 可用 wan。",
        dns_start: "DNS 服务启动失败，请查看运行日志。",
        busy: "已有运行操作正在处理，请稍后再试。",
        cleanup: "代理规则撤除未完成，请查看运行日志。",
        rules_fetch: "规则下载失败，继续使用现有规则。",
        rules_verify: "规则校验失败，继续使用现有规则。",
        sub_url: "请填写有效的 HTTPS 订阅链接。",
        sub_name: "请填写 1–48 字的订阅名称。",
        sub_limit: "最多保存 16 条订阅。",
        sub_duplicate: "这个订阅链接已添加。",
        sub_dns: "路由器无法解析订阅服务器的公网地址。",
        sub_fetch: "订阅读取失败，请检查链接、访问权限和路由器连通性。",
        sub_expired: "订阅已删除或获取结果已被更新，请刷新后重试。",
        node_test_start: "真连接测试启动失败，请稍后重试。",
        node_test_expired: "测试结果已过期，请重新测试。",
        backup_format: "配置文件格式无效，或包含不兼容的节点、订阅或名单。",
        core_upload: "上传文件不完整或超过 48 MiB。",
        core_format: "请选择能在 K3 上运行的 Linux ARM 32 位 Xray 文件。",
        core_config: "新内核无法加载当前配置，原内核继续使用。",
        core_replace: "替换失败，已恢复原内核。",
        core_restore: "内核恢复未完成，请查看运行日志。",
        draft: "暂存数据已过期或传输不完整，请重新操作。",
        custom: "请检查域名、IPv4 和 CIDR 格式，最多保存 512 条规则。",
        internal: "路由器未返回有效结果。"
    };
    const workModeLabels = { auto: "自动", gateway: "透明代理", socks: "SOCKS" };
    const routerModeLabels = { gateway: "路由器（网关）模式", ap: "AP / 中继模式", unknown: "未知模式" };
    // 运行状态首行右侧只放一句摘要，详细说明在「插件设置」里，这里不重复。
    function workModeSummary() {
        const router = status.router_mode || "unknown";
        const effective = status.effective_mode || (status.proxy_mode === "gateway" ? "gateway" : "socks");
        const routerShort = {gateway: "网关模式", ap: "AP 模式", unknown: "模式未知"};
        const target = effective === "socks"
            ? "SOCKS " + (status.lan_socks_port || 7890)
            : "透明代理";
        return (routerShort[router] || router) + " · " + target;
    }
    let nodes = [];
    let nodePage = 1;
    let nodePages = 1;
    let nodeTotal = 0;
    let firstNode = "";
    let activeNode;
    const selectedNodes = new Set();
    const lbStrategyLabels = { leastPing: "最低延迟", leastLoad: "最低负载", roundRobin: "轮询", random: "随机" };
    const lbNamePrefix = "负载均衡-";
    let editingLb = "";
    const configLimit = 2 * 1024 * 1024;
    let testingNodes = false;
    let nodeTestJob = "";
    const obsoleteTests = new Set();
    const testValues = new Map();
    const nameSegments = typeof Intl.Segmenter === "function" ? new Intl.Segmenter("zh", { granularity: "grapheme" }) : null;
    let status = {};
    let editing = "";
    let busy = false;
    let optionsDirty = false;
    let ruleTimer;
    let activityTimer;
    let monitoring = false;
    let lastActivity;
    let closeOperationTimer;
    const activityLabels = {
        "core-replace": "正在替换 Xray 内核…", start: "正在启动代理…", stop: "正在关闭代理…", options: "正在应用设置…",
        udp: "正在切换 UDP 代理…", mode: "正在切换代理模式…", select: "正在切换节点…",
        "lb-save": "正在保存负载均衡节点…",
        "rules-update": "正在更新规则数据库…", "rules-apply": "正在应用分流规则…",
        "custom-save": "正在应用自定义名单…", "config-import": "正在导入配置…",
        "config-export": "正在导出配置…", watch: "正在恢复代理…", update: "正在更新插件…"
    };
    const nodeFields = [
        ["name", "节点名称", "text", true],
        ["protocol", "协议", [["vless", "VLESS"], ["trojan", "Trojan"]]],
        ["address", "服务器地址", "text", true],
        ["port", "端口", "number", true],
        ["credential", "UUID / 密码", "text", true],
        ["transport", "传输方式", [["ws", "WebSocket"], ["xhttp", "XHTTP"]]],
        ["host", "传输 Host", "text"],
        ["path", "传输路径", "text", true],
        ["sni", "TLS SNI", "text"],
        ["fp", "TLS 指纹", "text"],
        ["alpn", "TLS ALPN（逗号分隔）", "text"],
        ["ech", "TLS ECH", "text"],
        ["pcs", "TLS 证书 SHA-256（pcs）", "text"],
        ["vcn", "TLS 校验证书名称（vcn）", "text"],
        ["encryption", "VLESS Encryption", "text"],
        ["mode", "XHTTP 模式", ["auto", "packet-up", "stream-up", "stream-one"].map(value => [value, value])],
        ["extra", "XHTTP extra（JSON）", "textarea"]
    ];

    async function rpc(action, ...args) {
        const request = {
            id: Math.floor(Math.random() * 900000) + 100000,
            method: "k3xray_api.sh",
            params: [action, ...args],
            fields: {}
        };
        const controller = new AbortController();
        const timeout = setTimeout(() => controller.abort(), ["save", "lb-save", "batch-import", "batch-preview"].includes(action) ? 95000 : 25000);
        try {
            const response = await fetch("/_api/", {
                method: "POST", cache: "no-store", credentials: "same-origin",
                headers: { "Content-Type": "application/x-www-form-urlencoded; charset=UTF-8" },
                body: JSON.stringify(request), signal: controller.signal
            });
            if (!response.ok) throw new Error("软件中心请求失败，请刷新页面或重新登录。");
            const { result } = await response.json();
            if (typeof result !== "string") throw new Error(messages.internal);
            const data = JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(result), char => char.charCodeAt(0))));
            if (!data.ok) throw new Error(messages[data.error] || messages.internal);
            return data;
        } catch (error) {
            // 标记来源：服务端失败的操作若在运行日志有记录，界面只提示指引
            if (error instanceof Error) { error.server = true; error.action = action; }
            throw error;
        } finally {
            clearTimeout(timeout);
        }
    }

    // 运行日志包装的操作（start/stop/options/mode/select/rules/custom/save/
    // sub-import/batch 等）失败原因后端已写入运行日志，界面不再抛详情；
    // 其余快速表单动作（订阅增删改、节点测试等）保留行内详情。
    const LOGGED_OPERATIONS = new Set(["start", "stop", "udp", "options", "mode",
        "work-mode", "proxy-mode", "select", "save", "sub-import", "batch-import",
        "nodes-delete", "config-import", "custom-save", "rules-update", "rules-apply",
        "core-replace", "watch"]);

    function uiError(error) {
        return error.server && LOGGED_OPERATIONS.has(error.action) ? "操作失败，详见运行日志。" : error.message;
    }

    function feedback(message, error = false) {
        element("feedback").textContent = message;
        element("feedback").classList.toggle("error", error);
    }

    function button(label, handler, disabled = false) {
        const control = document.createElement("button");
        control.type = "button";
        control.textContent = label;
        control.disabled = disabled;
        control.addEventListener("click", handler);
        return control;
    }

    // DNS：国内/可信各有「主」「次」两个下拉。auto=后端默认（主的自动在
    // 存储里是关键字 wan / 默认 DoH），none=不用备选，custom=行内输入框。
    // 存储格式不变：逗号分隔（主在前）；主次都为自动时存空串交给后端。
    const dnsKinds = {
        trust: { selP: "trust-primary-sel", selS: "trust-secondary-sel",
                 inP: "trust-primary", inS: "trust-secondary",
                 err: "trust-dns-error", allowWan: false,
                 autoP: "https://8.8.8.8/dns-query", autoS: "https://1.0.0.1/dns-query" },
        china: { selP: "china-primary-sel", selS: "china-secondary-sel",
                 inP: "china-primary", inS: "china-secondary",
                 err: "china-dns-error", allowWan: true,
                 autoP: "wan", autoS: "119.28.28.28" }
    };

    // 自定义槽：下拉换输入框，↩ 按钮随时回到选择列表
    function dnsSlotMode(selId, inputId, custom) {
        element(selId).hidden = custom;
        element(inputId).hidden = !custom;
    }

    function dnsSlotValue(selectId, inputId) {
        const chosen = element(selectId).value;
        if (chosen === "custom") return element(inputId).value.trim();
        if (chosen === "none") return "";
        if (chosen === "auto") return null; // 自动：由调用方落到默认值
        return chosen;
    }

    function dnsEffective(kind) {
        const c = dnsKinds[kind];
        const p = dnsSlotValue(c.selP, c.inP);
        const s = dnsSlotValue(c.selS, c.inS);
        // 主次都是自动 => 存空串，交给后端的默认（宽带动态解析也保留）
        if (p === null && s === null) return "";
        return [p === null ? c.autoP : p, s === null ? c.autoS : s].filter(Boolean).join(",");
    }

    function dnsSetSlot(selectId, inputId, value, autoCanonical, missing) {
        const select = element(selectId);
        let matched;
        if (value === undefined) matched = missing;
        else if (value === autoCanonical) matched = "auto";
        else {
            matched = "custom";
            for (const option of select.options) {
                if (option.value === value) { matched = value; break; }
            }
        }
        select.value = matched;
        element(inputId).value = matched === "custom" ? value : "";
        dnsSlotMode(selectId, inputId, matched === "custom");
    }

    function dnsSet(kind, value) {
        const c = dnsKinds[kind];
        if (!value) {
            // 空串 = 后端默认，主、次都落在「自动」
            dnsSetSlot(c.selP, c.inP, undefined, c.autoP, "auto");
            dnsSetSlot(c.selS, c.inS, undefined, c.autoS, "auto");
            return;
        }
        const entries = value.split(",").map(v => v.trim()).filter(Boolean);
        dnsSetSlot(c.selP, c.inP, entries[0], c.autoP, "auto");
        // 存储里只有一个值说明没有备选，次档落到「无」而不是自动
        dnsSetSlot(c.selS, c.inS, entries[1], c.autoS, "none");
    }

    function optionValues() {
        return [element("ports").value, element("udp").checked ? "1" : "0",
            dnsEffective("trust"), dnsEffective("china"),
            element("proxy-local").checked ? "1" : "0", element("mode").value];
    }

    function workModeButtons() {
        const group = element("proxy-mode");
        return group ? Array.from(group.querySelectorAll("button[data-value]")) : [];
    }

    function savedWorkMode() {
        return status.proxy_mode || "auto";
    }

    function validDnsAddress(value, allowWan) {
        if (value === "wan") return allowWan;
        const ipv4 = host => /^\d{1,3}(\.\d{1,3}){3}$/.test(host) && host.split(".").every(part => Number(part) < 256);
        if (ipv4(value)) return true;
        const endpoint = /^(https|tcp|udp):\/\/([A-Za-z0-9.-]+)(?::(\d{1,5}))?(\/[A-Za-z0-9._/-]*)?$/.exec(value);
        if (!endpoint || value.length > 192) return false;
        const [, scheme, host, port, path] = endpoint;
        if (port && (Number(port) === 0 || Number(port) > 65535)) return false;
        if (scheme !== "https") return !path && ipv4(host);
        return /^[0-9.]+$/.test(host) ? ipv4(host) : host.replace(/\.$/, "").split(".")
            .every(label => /^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$/.test(label));
    }

    function checkDns(kind) {
        const c = dnsKinds[kind];
        let message = "";
        for (const [sel, input] of [[c.selP, c.inP], [c.selS, c.inS]]) {
            if (element(sel).value !== "custom") continue;
            const value = element(input).value.trim();
            if (!value) { message = "自定义地址不能留空，或改回预置方案。"; break; }
            if (!validDnsAddress(value, c.allowWan)) {
                message = c.allowWan ? "请输入有效地址，例如 119.28.28.28。填 wan 会使用宽带自动下发的地址。" :
                    "请输入有效地址，例如 8.8.8.8 或 https://1.0.0.1/dns-query。";
                break;
            }
        }
        element(c.selP).setAttribute("aria-invalid", !!message);
        const error = element(c.err);
        error.textContent = message;
        error.hidden = !message;
        return !message;
    }

    function updateOptionsButton() {
        const values = optionValues();
        const saved = [status.ports || "all", status.udp === false ? "0" : "1",
            status.dns || "", status.china_dns || "", status.proxy_local ? "1" : "0", status.mode || "global"];
        const validTrust = checkDns("trust");
        const validChina = checkDns("china");
        optionsDirty = values.some((value, index) => value !== saved[index]);
        element("save-options").disabled = busy || !status.ok || !optionsDirty || !validTrust || !validChina ||
            !!(status.enabled && status.conflict);
    }

    function updateWorkModeButtons() {
        // 总开关最高权限：关闭时按钮组整体锁死，连设置都不写。
        const blocked = busy || !status.ok || !status.enabled || !!status.conflict;
        const saved = savedWorkMode();
        for (const button of workModeButtons()) {
            button.disabled = blocked;
            button.setAttribute("aria-pressed", button.dataset.value === saved ? "true" : "false");
        }
        const badge = element("workmode-badge");
        if (badge) badge.title = !status.enabled ? "请先打开总开关再切换工作模式" : "";
    }

    function lanAddress() {
        return location.hostname || "路由器地址";
    }

    // ---- 插件自更新 -----------------------------------------------
    // 检查与下载都在路由器端执行：进入页面时向后端要一次即时检查结果，
    // hook 巡检在总开关开启期间每 2 小时复查一次；下载经透明代理拉取
    // release 资产（github 域名在分流名单内），完成后 update-apply 校验
    // 解包并在后台跑包内 install.sh。总开关关闭时一切检查停止。
    const githubRepo = "angelineage/k3xray";
    let updateInfo;
    let updateChecking;

    function compareVersion(a, b) {
        const pa = String(a || "").replace(/^v/, "").split(".");
        const pb = String(b || "").replace(/^v/, "").split(".");
        for (let i = 0; i < 3; i++) {
            const na = parseInt(pa[i], 10) || 0;
            const nb = parseInt(pb[i], 10) || 0;
            if (na !== nb) return na - nb;
        }
        return 0;
    }

    async function checkUpdate(force = false) {
        if (busy || updateChecking) return;
        updateChecking = true;
        const button = element("plugin-version");
        try {
            const result = await rpc("update-check", force ? "1" : "0");
            updateInfo = undefined;
            if (result.ok && compareVersion(result.version, status.plugin_version) > 0) {
                updateInfo = {version: result.version, url: result.url, size: result.size};
                renderService();
            } else if (result.ok) {
                button.title = "已是最新版本 v" + (status.plugin_version || "");
            } else {
                throw new Error(result.error || "check failed");
            }
        } catch {
            button.title = "检查更新失败，稍后再点这里重试";
        } finally {
            updateChecking = false;
        }
    }

    function uploadUpdate(blob) {
        const id = String(Math.floor(Math.random() * 900000) + 100000);
        const filename = "k3xray-update-" + id + ".tar.gz";
        const data = new FormData();
        data.append(filename, blob, filename);
        return new Promise((resolve, reject) => {
            const request = new XMLHttpRequest();
            request.open("POST", "/_upload");
            request.timeout = 300000;
            request.upload.addEventListener("progress", event => {
                if (event.lengthComputable) {
                    appendOperationNote("已上传 " + Math.floor(event.loaded * 100 / event.total) + "%");
                }
            });
            request.addEventListener("load", () => request.status === 200 ? resolve(id)
                : reject(new Error("更新包上传失败（" + request.status + "）")));
            request.addEventListener("error", () => reject(new Error("更新包上传失败")));
            request.addEventListener("timeout", () => reject(new Error("更新包上传超时")));
            request.send(data);
        });
    }

    element("plugin-version").addEventListener("click", () => {
        if (busy) return;
        if (!updateInfo) { void checkUpdate(true); return; }
        trigger(runSelfUpdate, false, () => {});
    });

    function runSelfUpdate() {
        const info = updateInfo;
        beginOperation("update");
        void (async () => {
            try {
                // 路由器本机 curl 未编译代理支持，且本机出站不走透明代理，
                // 因此改由浏览器下载 release 资产再经 /_upload 交给路由器。
                appendOperationNote("浏览器正在下载 v" + info.version + " 更新包…");
                const dlResponse = await fetch(info.url, {cache: "no-store"});
                if (!dlResponse.ok) throw new Error("下载失败（HTTP " + dlResponse.status + "）");
                const blob = await dlResponse.blob();
                if (blob.size < 1024) throw new Error("下载内容异常，请重试");
                if (info.size && Math.abs(blob.size - Number(info.size)) > 4096) {
                    throw new Error("包大小不符（" + blob.size + " / " + info.size + "）");
                }
                appendOperationNote("下载完成（" + (blob.size / 1048576).toFixed(1) + " MB），上传到路由器…");
                const pkgId = await uploadUpdate(blob);
                await rpc("update-apply", pkgId, String(blob.size));
                const deadline = Date.now() + 240000;
                for (;;) {
                    await new Promise(resolve => setTimeout(resolve, 2500));
                    let state;
                    try { state = await rpc("update-status"); } catch { continue; }
                    if (state.version && compareVersion(state.version, info.version) === 0) {
                        appendOperationNote("已更新到 v" + info.version + "，正在刷新页面…");
                        finishOperation("更新完成，页面即将刷新");
                        await new Promise(resolve => setTimeout(resolve, 1500));
                        location.reload();
                        return;
                    }
                    if (state.running === false) {
                        throw new Error("安装失败：" + (state.log || "安装器异常退出，见运行日志"));
                    }
                    if (Date.now() > deadline) throw new Error("更新超时，请检查运行日志或改用离线安装。");
                    appendOperationNote("安装中… " + (state.log || ""));
                }
            } catch (error) {
                appendOperationNote(error.message);
                finishOperation("更新失败：" + error.message, true);
                updateInfo = undefined;
            }
        })();
    }

    // 按当前生效的模式渲染使用说明：自动模式下按路由器实际模式预览。
    function renderWorkModeGuide() {
        if (!element("workmode-guide")) return;
        const router = status.router_mode || "unknown";
        const chosen = savedWorkMode();
        const effective = status.effective_mode || (router === "gateway" ? "gateway" : "socks");
        const preview = chosen === "auto" ? (router === "gateway" ? "gateway" : "socks") : chosen;
        const host = lanAddress();
        const port = status.lan_socks_port || 7890;

        // 徽标一次说清「路由器是什么模式 + 现在怎么用」，下面就不再单独写一行摘要。
        const routerShort = {gateway: "网关模式", ap: "AP 模式", unknown: "模式未知"};
        const badge = element("workmode-badge");
        badge.textContent = status.enabled === false ? "已关闭" :
            (routerShort[router] || router) + " · " + (workModeLabels[effective] || effective);
        badge.dataset.state = status.enabled === false ? "off" : effective;


        element("guide-socks-host").textContent = host;
        element("guide-socks-port").textContent = String(port);
        element("guide-gw-host").textContent = host;
        element("guide-gateway-warn").hidden = router === "gateway";
        element("guide-socks").hidden = !(status.enabled !== false && preview === "socks");
        element("guide-gateway").hidden = !(status.enabled !== false && preview === "gateway");
        element("guide-off").hidden = status.enabled !== false;
    }

    function renderService() {
        const active = activeNode?.id === status.active ? activeNode : null;
        const state = status.running ? "运行中" : status.enabled ? "待恢复" : "已关闭";
        element("status-text").textContent = state +
            (status.conflict ? " · " + (status.conflict_by === "k3clash" ? "K3 Clash" : "fancyss") + " 已启用" : "");
        const name = element("service-node-name");
        if (name.dataset.node !== (active?.id || "")) {
            displayLatency(element("metric-tcp"));
            name.dataset.node = active?.id || "";
        }
        const lbNode = active?.kind === "lb";
        name.textContent = active ? nodeName(active) : "";
        name.title = lbNode ? "负载均衡节点 · " + active.member_count + " 个节点" : name.textContent;
        element("metric-tcp").hidden = lbNode;
        element("service-node").hidden = !active;
        element("status").title = messages[status.error] || "";
        element("status").dataset.state = status.running ? "running" : status.enabled ? "waiting" : "off";
        element("plugin-version").textContent = "插件 v" + (status.plugin_version || "—");
        element("plugin-version").disabled = busy;
        if (updateInfo && compareVersion(updateInfo.version, status.plugin_version || "") > 0) {
            element("plugin-version").classList.add("update-available");
            element("plugin-version").title = "发现新版本 v" + updateInfo.version + "，点击立即更新";
        }
        element("core-version").textContent = "Xray " + status.version;
        element("core-version").disabled = !status.version || busy;
        element("enabled").checked = !!status.enabled;
        // 互斥只在开启阶段实时检测一次：总开关始终可按，冲突时后端返回错误
        element("enabled").disabled = !nodeTotal;
        element("enabled").closest("label").title = "";
        updateWorkModeButtons();
        if (!optionsDirty) {
            element("mode").value = status.mode || "global";
            element("udp").checked = status.udp !== false;
            element("proxy-local").checked = status.proxy_local === true;
            element("ports").value = status.ports || "all";
            dnsSet("china", status.china_dns || "");
            dnsSet("trust", status.dns || "");
        }
        const summary = status.enabled ? workModeSummary() : "代理已关闭";
        if (element("run-mode")) {
            const runMode = element("run-mode");
            runMode.textContent = summary;
            // 与插件设置里的工作模式徽章同款：off 黄 / socks 蓝 / gateway 绿
            runMode.dataset.state = !status.enabled ? "off"
                : ((status.effective_mode || (status.router_mode === "gateway" ? "gateway" : "socks")) === "socks" ? "socks" : "gateway");
        }
        renderWorkModeGuide();
        if (status.dns_defaults) {
            for (const group of ["china", "trust"]) {
                const [primary, backup] = status.dns_defaults[group].split(",").map(address =>
                    address === "wan" ? "宽带自动下发" : address.replace(/^https:\/\/(.+)\/dns-query$/, "$1"));
                element(group + "-dns-hint").textContent =
                    "自动＝" + primary + (backup ? "，备选 " + backup : "");
            }
        }
        for (const id of ["mode", "ports", "udp", "proxy-local",
                "china-primary-sel", "china-primary", "china-secondary-sel", "china-secondary",
                "trust-primary-sel", "trust-primary", "trust-secondary-sel", "trust-secondary"]) {
            element(id).disabled = status.enabled && status.conflict;
        }
        // SOCKS 模式不劫持任何流量（没有 iptables OUTPUT 规则），「代理本机流量」
        // 在那里根本没有落点。留一个能勾却不生效的开关只会让人看不懂，置灰更诚实。
        const socksNow = (status.effective_mode || "socks") === "socks";
        const localToggle = element("proxy-local");
        if (socksNow) {
            localToggle.disabled = true;
            localToggle.parentElement.title = "仅网关透明代理模式可用：SOCKS 模式不接管路由器自身的流量";
        } else {
            localToggle.parentElement.title = "勾选后路由器自身发出的流量也走代理";
        }
        updateOptionsButton();
        updateWorkModeButtons();
    }

    function nodeName(node) {
        return node.name === node.address || node.name === "[" + node.address + "]" ? "未命名节点" : node.name;
    }

    function shortNodeName(name) {
        const characters = nameSegments ? Array.from(nameSegments.segment(name), item => item.segment) : Array.from(name);
        return characters.length > 10 ? characters.slice(0, 10).join("") + "..." : name;
    }

    function renderNodeTest(id, value) {
        const tested = testValues.has(id);
        const timing = testValues.get(id);
        const pending = testingNodes && !obsoleteTests.has(id);
        value.dataset.result = tested ? (timing === null ? "failed" : "success") : "";
        value.textContent = tested ? (timing === null ? "失败" : timing + " ms") : (pending ? "待测" : "—");
        value.title = tested && timing === null ? "未收到测试站点的 HTTPS 204 响应" : "真连接测试";
    }

    function forgetNodeTest(id) {
        obsoleteTests.add(id);
        testValues.delete(id);
    }

    function renderNodeSelection() {
        const count = selectedNodes.size;
        element("export-selected").disabled = !count;
        element("delete-selected").disabled = !count;
        element("lb-create").disabled = count < 2;
        element("select-all-nodes").disabled = !nodeTotal;
        element("select-all-nodes").textContent = nodeTotal && count === nodeTotal ? "取消全选" : "全选";
        element("nodes-page-label").textContent = "第 " + nodePage + " / " + nodePages + " 页 · 共 " + nodeTotal + " 条" +
            (count ? " · 已选 " + count + " 条" : "");
    }

    function renderNodePage() {
        element("test-nodes").disabled = testingNodes || !nodeTotal;
        element("node-table-wrap").hidden = !nodeTotal;
        element("nodes-empty").hidden = !!nodeTotal;
        element("nodes-pager").hidden = !nodeTotal;
        renderNodeSelection();
        element("nodes-prev").disabled = nodePage <= 1;
        element("nodes-next").disabled = nodePage >= nodePages;
        const list = element("nodes");
        list.replaceChildren();
        for (const node of nodes) {
            const row = document.createElement("tr");
            row.className = "node-entry";
            const lbNode = node.kind === "lb";
            const info = document.createElement("th");
            info.scope = "row";
            const name = nodeName(node);
            const title = button(shortNodeName(name), () => trigger(async () => {
                const data = await rpc("get", node.id);
                if (lbNode) await openLbDialog(node.id, data.node);
                else openEditor(node.id, data.node);
            }));
            title.className = "node-name-text";
            title.title = lbNode ? name + "（" + (lbStrategyLabels[node.strategy] || node.strategy) + " · " + node.member_count + " 个节点）" : name;
            title.setAttribute("aria-label", "编辑" + (lbNode ? "负载均衡节点 " : "节点 ") + name);
            info.append(title);
            const address = document.createElement("td");
            const addressText = document.createElement("span");
            addressText.className = "node-address-text endpoint";
            addressText.textContent = lbNode ? node.member_count + " 个节点" : node.address;
            addressText.title = lbNode ? "策略：" + (lbStrategyLabels[node.strategy] || node.strategy) + " · 成员 " + node.member_count + " 个" : node.address;
            address.append(addressText);
            const protocol = document.createElement("td");
            protocol.className = "endpoint";
            protocol.textContent = lbNode ? "负载均衡" : node.protocol + "/" + node.transport;
            const port = document.createElement("td");
            port.className = "endpoint";
            port.textContent = lbNode ? "—" : node.port;
            const test = document.createElement("td");
            test.className = "node-test-value";
            if (lbNode) {
                test.textContent = "—";
                test.title = "负载均衡节点不参与单节点测速";
            } else {
                test.id = "node-test-" + node.id;
                renderNodeTest(node.id, test);
            }
            const actions = document.createElement("div");
            actions.className = "actions";
            const selected = status.active === node.id;
            const selectButton = button(selected ? "启用" : "选用", () => trigger(async () => {
                await applyActivity("select", node.id);
            }, true), selected);
            if (selected) {
                selectButton.className = "node-active";
                selectButton.setAttribute("aria-current", "true");
                selectButton.title = lbNode ? "当前启用的负载均衡节点" : "当前选用的节点";
            }
            const checkbox = document.createElement("input");
            checkbox.type = "checkbox";
            checkbox.className = "node-select";
            checkbox.checked = selectedNodes.has(node.id);
            checkbox.setAttribute("aria-label", "勾选节点 " + name);
            checkbox.addEventListener("change", () => {
                if (checkbox.checked) selectedNodes.add(node.id);
                else selectedNodes.delete(node.id);
                renderNodeSelection();
            });
            actions.append(selectButton, checkbox);
            const actionCell = document.createElement("td");
            actionCell.append(actions);
            row.append(info, address, protocol, port, test, actionCell);
            list.append(row);
        }
    }

    function renderNodeTestResults() {
        for (const node of nodes) {
            const output = element("node-test-" + node.id);
            if (output) renderNodeTest(node.id, output);
        }
    }

    async function readNodeTestResults(job) {
        return rpc("node-test-status", job, "-");
    }

    async function loadSavedNodeTest() {
        const pageIds = nodes.map(node => node.id).join(",") || "-";
        const result = await rpc("node-test-status", "latest", pageIds);
        if ((nodes.map(node => node.id).join(",") || "-") !== pageIds) return;
        for (const node of nodes) testValues.delete(node.id);
        for (const [nodeId, ms] of Object.entries(result.values)) testValues.set(nodeId, ms);
        renderNodeTestResults();
        if (!testingNodes && result.at && Object.keys(result.values).length) {
            const message = element("node-test-feedback");
            message.textContent = "上次测速：" + new Date(result.at * 1000).toLocaleString();
            message.hidden = false;
        }
    }

    async function loadNodePage(page = nodePage) {
        const result = await rpc("list-page", String(page));
        nodes = result.nodes;
        nodePage = result.page;
        nodePages = result.pages;
        nodeTotal = result.total;
        firstNode = result.first;
        activeNode = result.active_node;
        renderNodePage();
        void loadSavedNodeTest().catch(() => {});
    }

    async function testAllNodes() {
        if (testingNodes || !nodeTotal) return;
        const message = element("node-test-feedback");
        const button = element("test-nodes");
        obsoleteTests.clear();
        nodeTestJob = "";
        testingNodes = true;
        const count = nodeTotal;
        button.disabled = true;
        message.hidden = false;
        message.textContent = "正在准备真连接测试…";
        renderNodeTestResults();
        try {
            const { id } = await rpc("node-test-start");
            nodeTestJob = id;
            const until = Date.now() + 360000;
            for (;;) {
                const result = await readNodeTestResults(id);
                if (id !== nodeTestJob) return;
                if (result.state === "failed") throw new Error(messages[result.error] || messages.node_test_start);
                if (result.state === "done") {
                    await loadSavedNodeTest();
                    message.textContent = "测试完成，" + result.success + " 条连通，" + (result.count - result.success) + " 条失败。";
                    break;
                }
                message.textContent = "正在测试 " + result.count + " / " + count + " 条节点…";
                if (Date.now() > until) throw new Error("测试仍在运行，稍后可重新查看。");
                await new Promise(resolve => setTimeout(resolve, 1000));
            }
        } catch (error) {
            message.textContent = error.message;
        } finally {
            testingNodes = false;
            button.disabled = !nodeTotal;
            renderNodeTestResults();
        }
    }

    async function refresh() {
        // status 与节点列表并行拉取，但必须等两者都回来后再重绘节点表：
        // 切换节点后若用旧 status.active 渲染，选用/启用按钮会停留在旧节点上。
        const pending = rpc("status").then(result => {
            status = result;
            renderService();
        }).catch(() => {});
        await loadNodePage();
        await pending;
        renderNodePage();
        renderService();
    }

    function displayActivityLog(log) {
        return log.replaceAll("更新 XWT 规则", "更新规则数据库")
            .replaceAll("下载 XWT 规则清单", "下载规则数据库清单")
            .replaceAll("准备 XWT Xray", "准备 Xray");
    }

    function showActivity(info) {
        const output = element("activity-output");
        const text = info.log ? displayActivityLog(info.log).split("\n").reverse().join("\n") : "暂无运行日志";
        if (output.textContent !== text) {
            output.textContent = text;
            output.scrollTop = 0;
        }
        element("clear-log").disabled = info.state === "running" || !info.log;
        if (info.state === "running") {
            element("status-text").textContent = activityLabels[info.operation] || "正在应用更改…";
            element("service-node").hidden = true;
            element("status").dataset.state = "waiting";
        }
        lastActivity = info;
    }

    function beginOperation(action) {
        clearTimeout(closeOperationTimer);
        const state = element("operation-status");
        state.textContent = activityLabels[action] || "正在应用更改…";
        state.dataset.state = "waiting";
        element("operation-output").textContent = "等待路由器返回进度…";
        element("operation-countdown").textContent = "";
        const dialog = element("operation-dialog");
        const replacingCore = action === "core-replace";
        dialog.toggleAttribute("data-core-operation", replacingCore);
        element("operation-title").textContent = replacingCore ? element("core-title").textContent : "运行状态";
        if (!dialog.open) dialog.showModal();
    }

    function showOperationLog(log, anchor) {
        if (!log) return;
        const lines = log.split("\n");
        const start = anchor ? lines.lastIndexOf(anchor) + 1 : 0;
        const current = displayActivityLog(lines.slice(start || -12)
            .filter(line => !/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}  当前节点已切换为 /.test(line))
            .join("\n"));
        if (!current) return;
        const output = element("operation-output");
        if (output.textContent !== current) {
            output.textContent = current;
            output.scrollTop = output.scrollHeight;
        }
    }

    function appendOperationNote(message) {
        const output = element("operation-output");
        const time = new Date().toLocaleString("sv-SE");
        const line = time + "  " + message;
        if (output.textContent === "等待路由器返回进度…") output.textContent = line;
        else output.textContent += "\n" + line;
        output.scrollTop = output.scrollHeight;
    }

    function finishOperation(message, failed = false) {
        const dialog = element("operation-dialog");
        if (!dialog.open) return;
        const state = element("operation-status");
        state.textContent = message;
        state.dataset.state = failed ? "failed" : "running";
        const output = element("operation-output");
        if (output.textContent === "等待路由器返回进度…") output.textContent = message;
        const closeAt = Date.now() + 3000;
        function tick() {
            if (!dialog.open) return;
            const remaining = closeAt - Date.now();
            if (remaining <= 0) {
                dialog.close();
                return;
            }
            const seconds = Math.ceil(remaining / 1000);
            element("operation-countdown").textContent = seconds + " 秒后自动关闭";
            closeOperationTimer = setTimeout(tick, remaining - (seconds - 1) * 1000);
        }
        tick();
    }

    async function waitForOperation(job, action, view) {
        const deadline = Date.now() + (["rules-update", "config-import"].includes(action) ? 150000 : 90000);
        let failures = 0;
        for (;;) {
            let info;
            try {
                info = await rpc("progress", job);
                failures = 0;
            } catch (error) {
                if (++failures === 3) throw error;
            }
            if (info) {
                if (info.runtime && !view.visible) {
                    view.visible = true;
                    beginOperation(action);
                }
                if (view.visible) {
                    showActivity(info);
                    showOperationLog(info.log, view.anchor);
                }
                if (info.result) {
                    if (!info.result.ok) throw new Error(messages[info.result.error] || "操作失败，请查看运行日志。");
                    return info.result;
                }
                if (info.state === "interrupted") throw new Error("后台操作已中断，请查看运行日志。");
            }
            if (Date.now() > deadline) throw new Error("后台仍在处理，请查看运行日志。");
            await new Promise(resolve => setTimeout(resolve, 850));
        }
    }

    async function applyActivity(action, ...args) {
        const view = {
            visible: action === "options" ? Boolean(status.enabled && (
                args[1] !== (status.udp ? "1" : "0") || args[4] !== (status.proxy_local ? "1" : "0") ||
                args[5] !== status.mode)) : action !== "custom-save",
            anchor: (lastActivity?.log || "").split("\n").at(-1)
        };
        if (view.visible) beginOperation(action);
        try {
            if (action === "config-import") appendOperationNote("正在上传备份文件");
            const values = await Promise.all(args);
            const { job } = await rpc("queue", action, ...values);
            for (const id of ["enabled", "udp", "proxy-local", "mode", "ports",
                "china-primary-sel", "china-primary", "china-secondary-sel", "china-secondary",
                "trust-primary-sel", "trust-primary", "trust-secondary-sel", "trust-secondary", "save-options"]) {
                element(id).disabled = true;
            }
            for (const button of workModeButtons()) button.disabled = true;
            const result = await waitForOperation(job, action, view);
            if (view.visible) {
                const message = action === "options" ? "设置已保存" : action === "config-import" ? "配置已导入" :
                    action === "core-replace" ? "内核替换完成" :
                    action === "rules-update" ? (result.result === "current" ? "三项规则均为最新" : "规则数据库已更新") : "操作完成";
                finishOperation(message);
            }
            return result;
        } catch (error) {
            if (view.visible) {
                if (action === "config-import") appendOperationNote(error.message);
                finishOperation(error.message, true);
            }
            throw error;
        }
    }

    async function monitorActivity() {
        if (monitoring) return;
        monitoring = true;
        clearTimeout(activityTimer);
        try {
            if (busy || document.hidden) return;
            const info = await rpc("progress");
            if (busy) return;
            const changed = lastActivity?.state !== info.state || lastActivity?.log !== info.log;
            showActivity(info);
            if (changed && info.state !== "running") {
                const snapshot = await rpc("status");
                if (!busy) {
                    status = snapshot;
                    if (!element("nodes-panel").hidden) await loadNodePage();
                    renderService();
                }
            }
        } catch {
            // A later poll can reconnect after the router changes its rules.
        } finally {
            monitoring = false;
            activityTimer = setTimeout(monitorActivity, element("log-panel").hidden ? 7000 : 2000);
        }
    }

    async function trigger(operation, refreshAfter = false, onError = error => feedback(uiError(error), true)) {
        if (busy) return;
        busy = true;
        element("core-version").disabled = true;
        element("plugin-version").disabled = true;
        element("save-options").disabled = true;
        element("node-save").disabled = true;
        feedback("");
        try {
            await operation();
        } catch (error) {
            onError(error);
        } finally {
            try {
                if (refreshAfter) await refresh();
            } catch (error) {
                feedback(error.message, true);
            } finally {
                busy = false;
                element("core-version").disabled = !status.version;
                element("node-save").disabled = false;
                updateOptionsButton();
                updateWorkModeButtons();
            }
        }
    }

    function payload(node) {
        const bytes = new TextEncoder().encode(JSON.stringify(node));
        if (bytes.length > 6144) throw new Error(messages.size);
        return btoa(String.fromCharCode(...bytes));
    }

    const stabilityLabels = {
        idle: "", connecting: "正在通过当前节点连接 www.gstatic.com…", traffic: "正在同一条连接上连续收发…",
        "idle-wait": "等待 30 秒，再用原连接收发…", passed: "连续收发及空闲复测成功",
        "connect-failed": "连接测试站点失败", "traffic-failed": "连续收发中断",
        "idle-failed": "空闲后原连接未能收到回复", "core-changed": "测试期间 Xray 已重新启动",
        off: "请先启用代理", interrupted: "上次测试已中断", failed: "无法启动测试"
    };
    const stabilitySteps = Array.from(element("stability-steps").children);
    const stabilityMeter = element("stability-meter");
    const stabilityReplies = Array.from(stabilityMeter.children);
    const stabilityStages = {
        connecting: 0, "connect-failed": 0, traffic: 1, "traffic-failed": 1, "idle-wait": 2, "idle-failed": 2, passed: 3
    };

    function renderStability(info, message) {
        const card = element("stability-card");
        card.hidden = info.phase === "idle";
        if (card.hidden) return;
        const passed = info.phase === "passed";
        const state = passed ? "passed" : stabilityActive ? "active" : "failed";
        card.dataset.state = state;
        element("stability-badge").textContent = passed ? "已通过" : stabilityActive ? "测试中" : "未通过";
        element("stability-result").textContent = message;
        const finiteRun = Boolean(info.start && info.stamp);
        const seconds = finiteRun ? Math.max(0, info.stamp - info.start) : 0;
        element("stability-duration").textContent = finiteRun ?
            (stabilityActive ? "已用时 " : "耗时 ") + seconds + " 秒" : "";
        element("stability-progress").hidden = !finiteRun;
        const completed = element("stability-finished");
        if (finiteRun && !stabilityActive) {
            const date = new Date(info.stamp * 1000);
            completed.dateTime = date.toISOString();
            completed.textContent = date.toLocaleString("zh-CN", {hour12: false});
        } else {
            completed.removeAttribute("datetime");
            completed.textContent = "";
        }
        const count = info.replies || 0;
        const stage = stabilityStages[info.phase] ?? (count >= 7 ? 2 : count >= 1 ? 1 : 0);
        stabilitySteps.forEach((step, index) => {
            step.dataset.state = index < stage ? "done" : index === stage ? state : "queued";
            step.removeAttribute("aria-current");
            if (index === stage && stabilityActive) step.setAttribute("aria-current", "step");
            const description = {done: "已完成", active: "进行中", failed: "未通过", queued: "待开始"};
            step.setAttribute("aria-label", step.textContent.trim() + "，" + description[step.dataset.state]);
        });
        stabilityMeter.setAttribute("aria-valuenow", count);
        stabilityReplies.forEach((reply, index) => reply.toggleAttribute("data-received", index < count));
        element("stability-count").textContent = count + "/8 次回复";
    }

    let stabilityTimer;
    let stabilityPending = false;
    let stabilityActive = false;
    async function showStability(start = false) {
        if (stabilityPending || document.hidden || element("run-panel").hidden) return;
        stabilityPending = true;
        clearTimeout(stabilityTimer);
        const button = element("stability-start");
        button.disabled = true;
        try {
            const info = await rpc(start ? "stability-start" : "stability-status");
            stabilityActive = ["connecting", "traffic", "idle-wait"].includes(info.phase);
            renderStability(info, stabilityLabels[info.phase] || "");
        } catch (error) {
            const card = element("stability-card");
            if (stabilityActive && !card.hidden) element("stability-result").textContent = "正在重新读取测试状态…";
            else renderStability({phase:"failed"}, error.message);
        } finally {
            stabilityPending = false;
            button.disabled = stabilityActive;
            if (stabilityActive) stabilityTimer = setTimeout(() => showStability(), 2500);
        }
    }
    element("stability-start").addEventListener("click", () => showStability(true));
    document.addEventListener("visibilitychange", () => showStability());

    let previousMetrics;

    function renderReading(target, value, unit, separator = " ") {
        if (!unit) {
            target.textContent = value;
            return;
        }
        const suffix = document.createElement("span");
        suffix.className = "reading-unit";
        suffix.textContent = unit;
        target.replaceChildren(value + separator, suffix);
    }

    function renderTraffic(target, value, units, base) {
        if (!Number.isFinite(value) || value < 0) {
            renderReading(target, "—");
            return;
        }
        let unit = 0;
        while (value >= base && unit < units.length - 1) {
            value /= base;
            unit++;
        }
        renderReading(target, value.toLocaleString("zh-CN", {maximumFractionDigits: unit ? 1 : 0}), units[unit]);
    }

    const rateUnits = ["bps", "kbps", "Mbps", "Gbps", "Tbps", "Pbps"];
    const totalUnits = ["B", "KiB", "MiB", "GiB", "TiB", "PiB"];

    // ---- 最近 3 分钟趋势（仿 Windows 任务管理器） -------------------------
    // The router produces one sample every 3 s; the 60-point history and every
    // pixel of these charts live in this browser, so keeping the panel open
    // costs the router nothing beyond a poll it was already serving.
    const trendSpan = 60; // 60 samples x 3 s = 3 minutes
    const trends = [
        {
            id: "trend-resource",
            // Two different units on one chart: CPU stays pinned to 0-100%,
            // memory follows its own window because a 0-based axis would draw
            // a flat line for a value that barely moves.
            series: [
                {key: "cpu", label: "trend-label-cpu", kind: "percent", color: "#ffdc75", fixedMax: 100, data: []},
                {key: "mem", label: "trend-label-mem", kind: "bytes", color: "#c9a7ff", adaptive: true, data: []},
            ],
        },
        {
            id: "trend-net",
            // Up and down are the same unit, so they share one scale and can be
            // compared directly.
            shared: true,
            series: [
                {key: "up", label: "trend-label-up", kind: "rate", color: "#82d9ef", data: []},
                {key: "down", label: "trend-label-down", kind: "rate", color: "#8de8ac", data: []},
            ],
        },
    ];
    const trendSeries = {};
    for (const chart of trends) {
        for (const series of chart.series) trendSeries[series.key] = {chart, series};
    }

    function formatScale(value, units, base) {
        if (!Number.isFinite(value) || value < 0) return "—";
        let unit = 0;
        while (value >= base && unit < units.length - 1) {
            value /= base;
            unit++;
        }
        return value.toLocaleString("zh-CN", {maximumFractionDigits: unit ? 1 : 0}) + " " + units[unit];
    }

    function trendText(series, value) {
        if (!Number.isFinite(value)) return "—";
        if (series.kind === "percent") return value.toFixed(1) + "%";
        return formatScale(value, series.kind === "bytes" ? totalUnits : rateUnits,
            series.kind === "bytes" ? 1024 : 1000);
    }

    // Round a peak up to a 1/2/5×10^n bound so the axis stays readable and does
    // not twitch every time a single sample lands.
    function niceMax(value) {
        if (!Number.isFinite(value) || value <= 0) return 1;
        const exp = Math.pow(10, Math.floor(Math.log10(value)));
        const n = value / exp;
        return (n <= 1 ? 1 : n <= 2 ? 2 : n <= 5 ? 5 : 10) * exp;
    }

    function seriesRange(chart, series) {
        if (series.fixedMax) return {min: 0, max: series.fixedMax};
        if (chart.shared) {
            let peak = 0;
            for (const item of chart.series) {
                for (const value of item.data) if (value > peak) peak = value;
            }
            if (!peak) return {min: 0, max: 1};
            const target = niceMax(peak * 1.2);
            let max = chart.max || 0;
            if (!max || target > max || target < max * 0.5) max = target;
            chart.max = max;
            return {min: 0, max};
        }
        const data = series.data;
        if (!data.length) return {min: 0, max: series.kind === "bytes" ? 8 * 1048576 : 1};
        const peak = Math.max.apply(null, data);
        if (series.adaptive) {
            const low = Math.min.apply(null, data);
            const meg = 1048576;
            const pad = Math.max((peak - low) * 0.4, meg / 2);
            const min = Math.max(0, Math.floor((low - pad) / meg) * meg);
            let max = Math.ceil((peak + pad) / meg) * meg;
            if (max - min < 4 * meg) max = min + 4 * meg;
            return {min, max};
        }
        const target = niceMax(peak * 1.2);
        let max = series.max || 0;
        if (!max || target > max || target < max * 0.5) max = target;
        series.max = max;
        return {min: 0, max};
    }

    function withAlpha(hex, alpha) {
        const n = parseInt(hex.slice(1), 16);
        return "rgba(" + (n >> 16 & 255) + "," + (n >> 8 & 255) + "," + (n & 255) + "," + alpha + ")";
    }

    function drawTrend(chart) {
        const canvas = element(chart.id);
        if (!canvas) return;
        const width = canvas.clientWidth;
        const height = canvas.clientHeight;
        if (!width || !height) return; // panel hidden: clientWidth is 0
        const ratio = Math.min(window.devicePixelRatio || 1, 2);
        const pixelWidth = Math.round(width * ratio);
        const pixelHeight = Math.round(height * ratio);
        if (canvas.width !== pixelWidth || canvas.height !== pixelHeight) {
            canvas.width = pixelWidth;
            canvas.height = pixelHeight;
        }
        const ctx = canvas.getContext("2d");
        if (!ctx) return;
        ctx.setTransform(ratio, 0, 0, ratio, 0, 0);
        ctx.clearRect(0, 0, width, height);

        // 参照任务管理器的四等分横向网格
        ctx.strokeStyle = "rgba(147,173,184,.20)";
        ctx.lineWidth = 1;
        for (let i = 1; i < 4; i++) {
            const line = Math.round(height * i / 4) + 0.5;
            ctx.beginPath();
            ctx.moveTo(0, line);
            ctx.lineTo(width, line);
            ctx.stroke();
        }

        // Right-aligned: the newest sample sits at the right edge and the line
        // grows leftwards, exactly like a scrolling performance graph.
        const step = width / (trendSpan - 1);

        for (const series of chart.series) {
            const data = series.data;
            if (data.length < 2) continue;
            const range = seriesRange(chart, series);
            const span = (range.max - range.min) || 1;
            const y = value => height - 1 - ((value - range.min) / span) * (height - 2);
            const left = width - step * (data.length - 1);
            const x = index => left + step * index;

            const gradient = ctx.createLinearGradient(0, 0, 0, height);
            gradient.addColorStop(0, withAlpha(series.color, 0.30));
            gradient.addColorStop(1, withAlpha(series.color, 0.02));
            ctx.beginPath();
            ctx.moveTo(x(0), y(data[0]));
            for (let i = 1; i < data.length; i++) ctx.lineTo(x(i), y(data[i]));
            ctx.lineTo(x(data.length - 1), height);
            ctx.lineTo(x(0), height);
            ctx.closePath();
            ctx.fillStyle = gradient;
            ctx.fill();

            ctx.beginPath();
            ctx.moveTo(x(0), y(data[0]));
            for (let i = 1; i < data.length; i++) ctx.lineTo(x(i), y(data[i]));
            ctx.strokeStyle = series.color;
            ctx.lineWidth = 1.5;
            ctx.lineJoin = "round";
            ctx.stroke();

            const lastX = x(data.length - 1);
            const lastY = y(data[data.length - 1]);
            ctx.beginPath();
            ctx.moveTo(lastX + 0.5, 0);
            ctx.lineTo(lastX + 0.5, height);
            ctx.strokeStyle = withAlpha(series.color, 0.26);
            ctx.lineWidth = 1;
            ctx.stroke();
            ctx.beginPath();
            ctx.arc(lastX, lastY, 2, 0, Math.PI * 2);
            ctx.fillStyle = series.color;
            ctx.fill();
        }
    }

    function pushTrend(key, value) {
        const entry = trendSeries[key];
        if (!entry || !Number.isFinite(value)) return;
        const {chart, series} = entry;
        series.data.push(value);
        if (series.data.length > trendSpan) series.data.shift();
        drawTrend(chart);
        // The cards above already show the live value, so the legend reports
        // the peak of the visible window instead of repeating it.
        const caption = element(series.label);
        if (caption) caption.textContent = trendText(series, Math.max.apply(null, series.data));
    }

    let trendResize;
    window.addEventListener("resize", () => {
        clearTimeout(trendResize);
        trendResize = setTimeout(() => trends.forEach(drawTrend), 150);
    });


    // Xray's counters occasionally jump: a config reload or a socket teardown
    // moves the cumulative total by far more than a second of traffic, and the
    // difference turns into a one-frame spike (478 Mbps while the link is doing
    // 5) that then sticks to the peak label for minutes. Comparing a
    // sample against the previous one alone cannot tell that spike apart from a
    // real burst, so the last three observations (accepted or not) are kept and
    // a point further than 3x their median is treated as an artefact. A real
    // burst survives one rejected frame and is accepted from the next sample
    // on, while a lone counter jump is dropped and never becomes the peak.
    // Rates here are in bits per second, not megabits.
    const rateCeiling = 1e9; // above any 1 Gbit link
    const rateHistory = {up: [], down: []};
    function saneRate(key, value) {
        if (!Number.isFinite(value) || value < 0) return NaN;
        if (value > rateCeiling) return NaN;
        const history = rateHistory[key];
        history.push(value);
        if (history.length > 3) history.shift();
        if (history.length < 3) return value;
        const sorted = history.slice().sort((a, b) => a - b);
        // 50 Mbit/s of headroom keeps an idle link (median ~0) from rejecting
        // the first real transfer of the session.
        if (value > Math.max(sorted[1] * 3, 50e6)) return NaN;
        return value;
    }

    function showLiveMetrics(sample) {
        const available = sample?.available === true;
        const sameProcess = available && previousMetrics?.epoch === sample.epoch;
        const elapsed = sameProcess ? sample.t - previousMetrics.t : 0;
        const cpuDisplay = element("metric-cpu");
        if (!available) {
            // Genuinely unavailable (proxy stopped / daemon restarting): say so.
            renderReading(cpuDisplay, "—");
            renderTraffic(element("metric-upload-rate"), NaN, rateUnits, 1000);
            renderTraffic(element("metric-download-rate"), NaN, rateUnits, 1000);
            previousMetrics = undefined;
            return;
        }
        // The daemon rewrites its sample roughly once a second and this poll
        // also runs once a second, so every few polls re-reads the *same*
        // sample: elapsed would be 0 and the rate/CPU would flash to "—" for a
        // tick. A zero delta carries no information, so keep the last reading
        // instead of blanking it.
        // delta/elapsed is correct for any gap: both sides cover the same
        // interval. The floor only skips the float noise of two samples a few
        // milliseconds apart (that used to divide by ~0), and the ceiling drops
        // the absurd jump after a throttled background tab. Requiring a full
        // 0.5 s made the readout freeze on every other poll, because the 1 s
        // writer and the 1 s poll drift in and out of phase.
        const saneGap = elapsed >= 0.15 && elapsed <= 10;
        if (saneGap) {
            const rate = key => (sample[key] - previousMetrics[key]) * 8 / elapsed;
            const upRate = saneRate("up", rate("up"));
            const downRate = saneRate("down", rate("down"));
            if (Number.isFinite(upRate)) {
                renderTraffic(element("metric-upload-rate"), upRate, rateUnits, 1000);
                pushTrend("up", upRate);
            }
            if (Number.isFinite(downRate)) {
                renderTraffic(element("metric-download-rate"), downRate, rateUnits, 1000);
                pushTrend("down", downRate);
            }
            const systemTicks = sample.systemTicks - previousMetrics.systemTicks;
            const cpu = systemTicks > 0 ? (sample.cpuTicks - previousMetrics.cpuTicks) / systemTicks : NaN;
            if (Number.isFinite(cpu) && cpu >= 0 && cpu <= 1) {
                renderReading(cpuDisplay, (cpu * 100).toLocaleString("zh-CN", {maximumFractionDigits:1}), "%", "");
                pushTrend("cpu", cpu * 100);
            }
            // Memory is a level, not a delta: one point per real sample keeps
            // the trend window an actual 3 minutes.
            if (Number.isFinite(sample.rss)) pushTrend("mem", sample.rss);
        }
        previousMetrics = sample;
    }

    function showMetricsDetails(sample) {
        renderTraffic(element("metric-memory"), sample?.rss, totalUnits, 1024);
        // A null tcp means "no probe result yet", not a failed connection —
        // show "—" rather than the red "无响应".
        displayLatency(element("metric-tcp"), typeof sample?.tcp === "number" ? sample.tcp : undefined, 10);
        renderTraffic(element("metric-upload-total"), sample?.up, totalUnits, 1024);
        renderTraffic(element("metric-download-total"), sample?.down, totalUnits, 1024);
    }

    function metricsPoll(action, render, interval, fetcher) {
        let timer;
        let run;
        async function measure() {
            if (document.hidden || element("run-panel").hidden || run) return;
            const request = new AbortController();
            run = request;
            const started = performance.now();
            try {
                const sample = fetcher ? await fetcher() : await rpc(action);
                if (!request.signal.aborted) render(sample);
            } catch {
                if (!request.signal.aborted) render();
            } finally {
                if (run === request) {
                    run = undefined;
                    timer = setTimeout(measure, Math.max(0, interval() - (performance.now() - started)));
                }
            }
        }
        return () => {
            clearTimeout(timer);
            run?.abort();
            run = undefined;
            void measure();
        };
    }

    // The live sample is read straight from the RAM daemon's file, which
    // httpd serves as a static path (/www/res pins to tmpfs). Going through the
    // Softcenter /_api dispatcher instead costs ~276 flash sectors per poll,
    // because that layer runs its own shell/JSON handling on the squashfs root.
    async function fetchLiveSample() {
        for (let attempt = 0; ; attempt++) {
            const response = await fetch("/res/k3xray-live.js?t=" + Date.now(),
                {cache: "no-store", credentials: "same-origin"});
            if (!response.ok) throw new Error("live sample unavailable");
            try {
                return await response.json();
            } catch (error) {
                // The daemon overwrites the file in place, so a poll that lands
                // inside that ~170 byte write can read half a line. One quick
                // retry covers it; giving up instead would blank the panel.
                if (attempt) throw error;
                await new Promise(resolve => setTimeout(resolve, 150));
            }
        }
    }

    // Sampling is demand driven. The router keeps no sampling loop alive for a
    // page nobody has open (~29% CPU on this hardware); the daemon is started
    // when this tab becomes visible, kept alive by a ping while it is polled,
    // and stopped the moment the tab is left or the page goes to background.
    const liveInterval = 3000;
    let liveWanted;
    function liveControl(on) {
        if (liveWanted === on) return;
        liveWanted = on;
        void rpc(on ? "live-start" : "live-stop").catch(() => { liveWanted = undefined; });
    }

    let liveTicks = 0;
    const refreshLiveMetrics = metricsPoll("runtime-sample", sample => {
        showLiveMetrics(sample);
        // Memory, cumulative totals and the node TCP delay now ride along in
        // the same RAM sample, so the panel needs no second request. The old
        // 3s runtime-metrics call went through the Softcenter dispatcher, which
        // cost ~276 flash sectors per poll (~300/s while the panel was open).
        if (sample) showMetricsDetails(sample);
    }, () => liveInterval, async () => {
        // No explicit heartbeat: every rpc() the page makes lands in the API's
        // progress handler, which refreshes the sampling daemon's beat, and
        // monitorActivity polls progress every few seconds for as long as the
        // page is open. The daemon exits on its own when the beats stop, so a
        // crashed or closed browser leaves nothing running.
        try {
            const sample = await fetchLiveSample();
            // 站点延迟与采样共用一个节拍：每 5 个样本（15 秒）测一轮，
            // 不再单独跑 3 秒的定时器链。
            if (++liveTicks % 5 === 0) void measureLatency();
            return sample;
        } catch {
            return await rpc("runtime-sample");
        }
    });

    function refreshMetrics() {
        const visible = !document.hidden && !element("run-panel").hidden;
        liveControl(visible);
        if (!visible) previousMetrics = undefined;
        // The canvases had zero width while another tab was showing, so the
        // history has to be repainted once the panel is visible again.
        if (visible) trends.forEach(drawTrend);
        refreshLiveMetrics();
    }

    let latencySites;
    let latencyRun;
    let useRouterLatency = false;

    function renderLatencySites(sites) {
        const list = element("latency-sites");
        list.replaceChildren(...sites.map(site => {
            const card = document.createElement("li");
            const icon = document.createElement("img");
            const name = document.createElement("span");
            const link = document.createElement("a");
            const region = document.createElement("small");
            const value = document.createElement("span");
            card.className = "latency-card";
            card.dataset.site = site.id;
            icon.className = "latency-icon";
            icon.src = "/res/k3xray-site-" + encodeURIComponent(site.id) + ".png";
            icon.alt = "";
            icon.width = 26;
            icon.height = 26;
            name.className = "latency-name";
            link.textContent = site.name;
            link.href = site.website || site.url;
            link.target = "_blank";
            link.rel = "noopener noreferrer";
            region.textContent = site.region;
            name.append(link, region);
            value.id = "latency-value-" + site.id;
            value.className = "latency-value";
            value.textContent = "检测中";
            card.append(icon, name, value);
            return card;
        }));
        return sites;
    }

    function displayLatency(value, milliseconds, resolution = 0) {
        if (milliseconds === undefined) {
            value.textContent = "—";
            value.removeAttribute("data-state");
            return;
        }
        if (typeof milliseconds !== "number" || !Number.isFinite(milliseconds)) {
            value.textContent = "无响应";
            value.dataset.state = "failed";
            return;
        }
        value.textContent = (milliseconds < resolution ? "< " + resolution : milliseconds) + " ms";
        value.dataset.state = milliseconds < 200 ? "fast" : milliseconds < 500 ? "medium" : "slow";
    }

    async function browserLatency(site, run) {
        const probe = new AbortController();
        const abort = () => probe.abort();
        run.signal.addEventListener("abort", abort, { once: true });
        const deadline = setTimeout(abort, 8000);
        const started = performance.now();
        try {
            await fetch((site.browserUrl || site.url) + "?k3_probe=" + Date.now(), {
                mode: "no-cors", cache: "no-store", credentials: "omit",
                referrerPolicy: "no-referrer", signal: probe.signal
            });
            if (!run.signal.aborted) displayLatency(element("latency-value-" + site.id), Math.round(performance.now() - started));
        } catch {
            if (!run.signal.aborted) displayLatency(element("latency-value-" + site.id), null);
        } finally {
            clearTimeout(deadline);
            run.signal.removeEventListener("abort", abort);
            abort();
        }
    }

    // 不再自排程：由运行状态的采样节拍驱动（liveTicks 每 5 拍一次），
    // 只剩路由器探测还在后台跑时用 1.5 秒的短补拍拿结果。
    async function measureLatency() {
        if (document.hidden || element("run-panel").hidden || latencyRun) return;
        const run = new AbortController();
        latencyRun = run;
        const router = useRouterLatency;
        const note = element("latency-note");
        try {
            latencySites ||= rpc("latency-sites").then(info => renderLatencySites(info.sites)).catch(error => {
                latencySites = undefined;
                throw error;
            });
            const sites = await latencySites;
            if (run.signal.aborted) return;
            if (router) {
                note.textContent = "从路由器测量 HTTPS 首响应时间，使用当前出站路由。";
                const result = await rpc("latency-probe");
                if (run.signal.aborted) return;
                if (result.pending) {
                    setTimeout(() => {
                        if (latencyRun === run) {
                            latencyRun = undefined;
                            void measureLatency();
                        }
                    }, 1500);
                    return;
                }
                for (const site of sites) displayLatency(element("latency-value-" + site.id), result.values[site.id]);
            } else {
                note.textContent = "从当前浏览器测量 HTTPS 响应时间。";
                await Promise.all(sites.map(site => browserLatency(site, run)));
            }
        } catch {
            if (!run.signal.aborted) {
                note.textContent = "暂时无法读取延迟，稍后重试。";
                for (const value of element("latency-sites").querySelectorAll(".latency-value")) {
                    value.textContent = "—";
                    value.removeAttribute("data-state");
                }
            }
        } finally {
            if (latencyRun === run) latencyRun = undefined;
        }
    }

    function refreshLatency(reset = false) {
        refreshMetrics();
        latencyRun?.abort();
        latencyRun = undefined;
        if (reset) {
            for (const value of element("latency-sites").querySelectorAll(".latency-value")) {
                value.textContent = "检测中";
                value.removeAttribute("data-state");
            }
        }
        void measureLatency();
    }

    element("latency-source").addEventListener("click", () => {
        useRouterLatency = !useRouterLatency;
        element("latency-source").setAttribute("aria-pressed", useRouterLatency);
        refreshLatency(true);
    });
    document.addEventListener("visibilitychange", () => refreshLatency());

    const tabs = [element("run-tab"), element("nodes-tab"), element("settings-tab"), element("log-tab")];
    for (const tab of tabs) {
        tab.addEventListener("click", () => {
            const wasVisible = !element("run-panel").hidden;
            for (const item of tabs) {
                const selected = item === tab;
                item.setAttribute("aria-selected", selected);
                item.tabIndex = selected ? 0 : -1;
                element(item.getAttribute("aria-controls")).hidden = !selected;
            }
            if (wasVisible !== !element("run-panel").hidden) { refreshLatency(); void showStability(); }
            if (tab.id === "nodes-tab") trigger(() => loadNodePage());
            if (tab.id === "log-tab") monitorActivity();
        });
        tab.addEventListener("keydown", event => {
            if (!["ArrowLeft", "ArrowRight", "Home", "End"].includes(event.key)) return;
            event.preventDefault();
            const index = tabs.indexOf(tab);
            const step = event.key === "ArrowLeft" ? -1 : 1;
            const next = event.key === "Home" ? tabs[0] : event.key === "End" ? tabs.at(-1) :
                tabs[(index + step + tabs.length) % tabs.length];
            next.focus();
            next.click();
        });
    }

    function subFeedback(message, error = false) {
        element("sub-feedback").textContent = message;
        element("sub-feedback").classList.toggle("error", error);
    }

    function encode(value) {
        return btoa(String.fromCharCode(...new TextEncoder().encode(value)));
    }

    async function uploadDraft(value, configuration = false) {
        const bytes = new TextEncoder().encode(JSON.stringify(value));
        if (bytes.length > (configuration ? configLimit : 131072)) {
            throw new Error(configuration ? "配置文件超过 2 MiB。" : "内容超过 128 KiB，请减少条目后重试。");
        }
        const { id } = await rpc(configuration ? "config-draft-new" : "draft-new");
        // The software-center API has a smaller request limit than its response limit.
        const chunkSize = 1344;
        for (let offset = 0; offset < bytes.length; offset += chunkSize) {
            const chunk = btoa(String.fromCharCode(...bytes.subarray(offset, offset + chunkSize)));
            await rpc(configuration ? "config-draft-put" : "draft-put", id, String(offset), chunk);
        }
        return id;
    }

    async function readPages(size, getPage) {
        const bytes = new Uint8Array(size);
        for (let offset = 0; offset < size; offset += 2048) {
            const { page } = await getPage(String(offset / 2048));
            const chunk = Uint8Array.from(atob(page), char => char.charCodeAt(0));
            if (chunk.length !== Math.min(2048, size - offset)) throw new Error(messages.draft);
            bytes.set(chunk, offset);
        }
        return new TextDecoder().decode(bytes);
    }

    function readSubscriptionLinks(content) {
        let parsed;
        try { parsed = parseSubscription(content); }
        catch { throw new Error("链接格式无效，支持明文和 Base64 分享链接列表。"); }
        if (!parsed.nodes.length) throw new Error("没有兼容的 VLESS / Trojan + WS / XHTTP + TLS 节点。");
        return parsed;
    }

    async function importLinks(content, progress) {
        const parsed = readSubscriptionLinks(content);
        progress("正在批量校验和导入 " + parsed.nodes.length + " 条节点…");
        const { added, duplicate, full, invalid } = await rpc("batch-import", await uploadDraft(parsed.nodes));
        const skipped = parsed.skipped + invalid;
        return {
            message: "新增 " + added + " 条，重复 " + duplicate + " 条" +
                (skipped ? "，跳过 " + skipped + " 条" : "") +
                (full ? "，容量已满 " + full + " 条" : "") + "。",
            incomplete: !!(skipped || full),
            failed: !!(invalid || full)
        };
    }

    const previewDialog = element("sub-preview-dialog");
    let subscriptionPreview;

    function iconButton(symbol, label, tone, handler) {
        const control = button(symbol, handler);
        control.className = "icon-button icon-" + tone;
        control.title = label;
        control.setAttribute("aria-label", label);
        return control;
    }

    function updatePreviewSelection(preview) {
        const count = preview.selected.size;
        const selection = element("sub-preview-selection");
        selection.hidden = false;
        selection.textContent = "已保留 " + count + " 条，节点列表可加入 " + preview.available + " 条。" +
            (count > preview.available ? "请移除多余的候选节点。" : "");
        element("sub-preview-confirm").disabled = !count || count > preview.available || preview.committing;
    }

    async function updateSubscription(subscription) {
        const preview = { draft: "", selected: new Set(), available: 0, committing: false };
        subscriptionPreview = preview;
        const summary = element("sub-preview-status");
        const cards = element("sub-preview-list");
        element("sub-preview-name").textContent = subscription.name;
        element("sub-preview-error").textContent = "";
        element("sub-preview-selection").hidden = true;
        element("sub-preview-confirm").disabled = true;
        element("sub-preview-cancel").disabled = false;
        cards.hidden = true;
        cards.replaceChildren();
        summary.textContent = "正在下载订阅…";
        previewDialog.showModal();
        const open = () => previewDialog.open && subscriptionPreview === preview;
        try {
            const result = await rpc("sub-update", subscription.id);
            if (!open()) return;
            const content = await readPages(result.size, page => rpc("sub-page", result.id, page));
            if (!open()) return;
            const parsed = readSubscriptionLinks(content);
            summary.textContent = "正在校验并排除重复节点…";
            const draft = await uploadDraft(parsed.nodes);
            if (!open()) {
                void rpc("draft-drop", draft).catch(() => {});
                return;
            }
            preview.draft = draft;
            const { indices, duplicate, available, invalid } = await rpc("batch-preview", draft);
            if (!open()) return;
            preview.available = available;
            preview.selected = new Set(indices);
            const skipped = invalid + parsed.skipped;
            summary.textContent = (indices.length ? "找到 " + indices.length + " 条新增节点" : "暂无可加入的新节点") +
                (duplicate ? "，跳过 " + duplicate + " 条重复节点" : "") +
                (skipped ? "、" + skipped + " 条不兼容节点" : "") + "。";
            cards.replaceChildren(...indices.map(index => {
                const card = document.createElement("li");
                const name = document.createElement("span");
                name.textContent = nodeName(parsed.nodes[index]);
                card.className = "sub-preview-card";
                card.append(name, iconButton("×", "移除候选节点 " + name.textContent, "remove", () => {
                    preview.selected.delete(index);
                    card.remove();
                    updatePreviewSelection(preview);
                }));
                return card;
            }));
            cards.hidden = !indices.length;
            if (indices.length) updatePreviewSelection(preview);
        } catch (error) {
            if (open()) {
                summary.textContent = "订阅更新失败。";
                element("sub-preview-error").textContent = uiError(error);
            }
        }
    }

    element("sub-preview-cancel").addEventListener("click", () => previewDialog.close());
    previewDialog.addEventListener("cancel", event => {
        if (subscriptionPreview?.committing) event.preventDefault();
    });
    previewDialog.addEventListener("close", () => {
        const draft = subscriptionPreview?.draft;
        subscriptionPreview = undefined;
        if (draft) void rpc("draft-drop", draft).catch(() => {});
    });
    element("sub-preview-form").addEventListener("submit", event => {
        event.preventDefault();
        const preview = subscriptionPreview;
        if (!preview?.draft || !preview.selected.size || preview.selected.size > preview.available) return;
        trigger(async () => {
            preview.committing = true;
            const list = element("sub-preview-list");
            const cancel = element("sub-preview-cancel");
            cancel.disabled = true;
            for (const button of list.querySelectorAll("button")) button.disabled = true;
            updatePreviewSelection(preview);
            element("sub-preview-error").textContent = "";
            try {
                const { added, duplicate, invalid } = await rpc("batch-import", preview.draft, [...preview.selected].join(","));
                preview.draft = "";
                previewDialog.close();
                subFeedback("已加入 " + added + " 条节点" +
                    (duplicate ? "，跳过 " + duplicate + " 条重复节点" : "") +
                    (invalid ? "，" + invalid + " 条未通过核心校验" : "") + "。", !!invalid);
            } catch (error) {
                element("sub-preview-error").textContent = error.message;
            } finally {
                preview.committing = false;
                cancel.disabled = false;
                for (const button of list.querySelectorAll("button")) button.disabled = false;
                updatePreviewSelection(preview);
            }
        }, true);
    });

    async function refreshSubscriptions() {
        const { subscriptions } = await rpc("sub-list");
        const list = element("sub-list");
        list.replaceChildren();
        if (!subscriptions.length) {
            list.textContent = "暂无订阅";
            return;
        }
        for (const subscription of subscriptions) {
            const row = document.createElement("div");
            row.className = "subscription-row";
            const name = button(subscription.name, () => trigger(async () => {
                const detail = await rpc("sub-get", subscription.id);
                openSubscription(detail.subscription);
            }, false, error => subFeedback(error.message, true)));
            name.className = "subscription-name";
            name.title = "编辑订阅「" + subscription.name + "」";
            const onError = error => subFeedback(uiError(error), true);
            row.append(
                name,
                iconButton("↻", "更新订阅「" + subscription.name + "」", "update", () => trigger(() => updateSubscription(subscription), false, onError)),
                iconButton("×", "删除订阅「" + subscription.name + "」", "remove", () => trigger(async () => {
                    await rpc("sub-delete", subscription.id);
                    await refreshSubscriptions();
                    subFeedback("订阅地址已删除。");
                }, false, onError))
            );
            list.append(row);
        }
    }

    let editingSubscription = "";
    function subDialogFeedback(message, error = false) {
        element("sub-error").textContent = message;
        element("sub-error").classList.toggle("error", error);
    }

    function importingLinks() {
        return !editingSubscription && element("subscription").elements["sub-kind"].value === "links";
    }

    function renderSubKind() {
        const importing = importingLinks();
        element("sub-fields").hidden = importing;
        element("sub-name").disabled = importing;
        element("sub-url").disabled = importing;
        element("sub-links-field").hidden = !importing;
        element("links").disabled = !importing;
        element("links").required = importing;
        element("sub-save").textContent = importing ? "导入链接" : "保存订阅";
        subDialogFeedback("");
    }

    function openSubscription(subscription = {}) {
        editingSubscription = subscription.id || "";
        element("sub-dialog-title").textContent = editingSubscription ? "编辑订阅" : "添加订阅";
        element("sub-kind").hidden = !!editingSubscription;
        element("subscription").elements["sub-kind"].value = "url";
        element("sub-name").value = subscription.name || "";
        element("sub-url").value = subscription.url || "";
        renderSubKind();
        element("sub-dialog").showModal();
    }
    element("sub-add").addEventListener("click", () => {
        if (!busy) openSubscription();
    });
    element("sub-kind").addEventListener("change", renderSubKind);
    element("sub-close").addEventListener("click", () => element("sub-dialog").close());
    element("subscription").addEventListener("submit", event => {
        event.preventDefault();
        trigger(async () => {
            subDialogFeedback("");
            element("sub-save").disabled = true;
            element("sub-kind").disabled = true;
            try {
                if (importingLinks()) {
                    const outcome = await importLinks(element("links").value, subDialogFeedback);
                    await refresh();
                    if (outcome.incomplete) subDialogFeedback(outcome.message, true);
                    else {
                        element("links").value = "";
                        element("sub-dialog").close();
                        subFeedback(outcome.message);
                    }
                    return;
                }
                const name = element("sub-name").value.trim();
                const url = element("sub-url").value.trim();
                const values = { name, url };
                let entry = encode(JSON.stringify(values));
                if (entry.length > 1792) entry = "draft-" + await uploadDraft(values);
                if (editingSubscription) await rpc("sub-save", editingSubscription, entry);
                else await rpc("sub-add", entry);
                element("sub-dialog").close();
                await refreshSubscriptions();
                subFeedback(editingSubscription ? "订阅已保存。" : "订阅已添加。");
            } finally {
                element("sub-save").disabled = false;
                element("sub-kind").disabled = false;
            }
        }, false, error => {
            if (element("sub-dialog").open) subDialogFeedback(error.message, true);
            else subFeedback(error.message, true);
        });
    });
    refreshSubscriptions().catch(error => subFeedback(error.message, true));

    const customFields = ["black_domains", "white_domains", "black_ips", "white_ips"];
    element("custom-edit").addEventListener("click", () => trigger(async () => {
        const first = await rpc("custom-get", "0");
        const content = first.size ? JSON.parse(await readPages(first.size, page =>
            page === "0" ? first : rpc("custom-get", page))) : {};
        for (const key of customFields) element(key).value = (content[key] || []).join("\n");
        element("custom-error").textContent = "";
        element("custom-dialog").showModal();
    }));
    element("custom-close").addEventListener("click", () => element("custom-dialog").close());
    element("custom-form").addEventListener("submit", event => {
        event.preventDefault();
        trigger(async () => {
            element("custom-error").textContent = "";
            element("custom-save").disabled = true;
            try {
                const rules = Object.fromEntries(customFields.map(key => [key, element(key).value]));
                await applyActivity("custom-save", await uploadDraft(rules));
                element("custom-dialog").close();
                feedback("自定义黑白名单已保存。");
            } finally {
                element("custom-save").disabled = false;
            }
        }, true, error => { element("custom-error").textContent = uiError(error); });
    });

    function nodeControl(key) {
        return element("node-" + key);
    }

    function showRelevantFields() {
        for (const [key, visible] of [
            ["encryption", nodeControl("protocol").value === "vless"],
            ["mode", nodeControl("transport").value === "xhttp"],
            ["extra", nodeControl("transport").value === "xhttp"]
        ]) {
            nodeControl(key).parentNode.hidden = !visible;
        }
    }

    async function openLbDialog(id, node) {
        const result = await rpc("list");
        const all = result.nodes || [];
        const normalNodes = all.filter(item => item.kind !== "lb");
        const existing = all.filter(item => item.kind === "lb");
        if (id === "new") {
            const chosen = normalNodes.filter(item => selectedNodes.has(item.id));
            if (chosen.length < 2 || chosen.length > 8) {
                feedback("请先勾选 2–8 个普通节点，再点击「负载均衡」。", true);
                return;
            }
        }
        editingLb = id;
        element("lb-dialog-title").textContent = id === "new" ? "新建负载均衡节点" : "编辑负载均衡节点";
        element("lb-error").textContent = "";
        const checked = new Set(id === "new" ? [...selectedNodes] : (node.members || []));
        const fullName = id === "new" ? "" : (node.name || "");
        const suffix = fullName.startsWith(lbNamePrefix) ? fullName.slice(lbNamePrefix.length)
            : fullName.startsWith("负载均衡") ? fullName.slice("负载均衡".length) : fullName;
        element("lb-name").value = id === "new" ? String(existing.length + 1) : suffix;
        element("lb-strategy").value = node?.strategy || "leastPing";
        const box = element("lb-members");
        box.replaceChildren();
        for (const item of normalNodes) {
            const label = document.createElement("label");
            const checkbox = document.createElement("input");
            checkbox.type = "checkbox";
            checkbox.value = item.id;
            checkbox.checked = checked.has(item.id);
            const text = document.createElement("span");
            text.textContent = nodeName(item);
            text.title = item.address || item.name;
            label.append(checkbox, text);
            box.append(label);
        }
        element("lb-dialog").showModal();
        element("lb-name").focus();
        element("lb-name").select();
    }

    function openEditor(id, node) {
        editing = id;
        element("node-title").textContent = id === "new" ? "手动添加节点" : "编辑节点";
        element("node-error").textContent = "";
        for (const [key] of nodeFields) {
            nodeControl(key).value = key === "extra" ? JSON.stringify(node.extra || {}, null, 2) : node[key] ?? "";
        }
        showRelevantFields();
        element("node-dialog").showModal();
    }

    for (const [key, title, type, required] of nodeFields) {
        const label = document.createElement("label");
        const control = document.createElement(Array.isArray(type) ? "select" : type === "textarea" ? "textarea" : "input");
        label.textContent = title;
        control.id = "node-" + key;
        control.required = !!required;
        control.spellcheck = false;
        if (Array.isArray(type)) {
            for (const [value, name] of type) control.add(new Option(name, value));
        } else if (type === "textarea") {
            label.className = "wide";
            control.rows = 4;
        } else {
            control.type = type;
        }
        if (key === "port") { control.min = 1; control.max = 65535; }
        if (key === "protocol" || key === "transport") control.addEventListener("change", showRelevantFields);
        label.append(control);
        element("node-fields").append(label);
    }

    function readEditor() {
        const node = Object.fromEntries(nodeFields.map(([key]) => [key, nodeControl(key).value]));
        node.address = node.address.trim().replace(/^\[|\]$/g, "");
        node.name = node.name.trim();
        node.port = Number(node.port);
        node.mode = node.transport === "xhttp" ? node.mode : "auto";
        try {
            node.extra = node.transport === "xhttp" ? JSON.parse(node.extra || "{}") : {};
        } catch {
            throw new Error("XHTTP extra 必须是有效的 JSON 对象。");
        }
        if (!node.extra || typeof node.extra !== "object" || Array.isArray(node.extra)) {
            throw new Error("XHTTP extra 必须是 JSON 对象。");
        }
        node.encryption = node.protocol === "vless" ? node.encryption.trim() || "none" : "";
        return node;
    }

    async function refreshRules() {
        clearTimeout(ruleTimer);
        const update = element("update-rules");
        let info;
        try {
            info = await rpc("rules-status");
        } catch {
            update.disabled = false;
            return;
        }
        const list = element("rule-versions");
        list.replaceChildren();
        for (const [name, rule] of Object.entries(info.rules)) {
            const item = document.createElement("li");
            const label = document.createElement("strong");
            label.textContent = name;
            const detail = document.createElement("span");
            detail.textContent = rule.date + " · " + rule.count + " 条";
            item.append(label, detail);
            list.append(item);
        }
        const source = element("rule-source");
        if (info.source.startsWith("https://")) {
            source.href = info.source + "/rules.json.js";
            source.hidden = false;
        }
        update.disabled = info.result === "downloading";
        if (info.result === "downloading") ruleTimer = setTimeout(refreshRules, 1800);
    }

    async function downloadExport(action, ...args) {
        const { id, size } = await rpc(action, ...args);
        return readPages(size, page => rpc("export-page", id, page));
    }

    async function exportSelected() {
        const draft = await uploadDraft([...selectedNodes]);
        const profiles = JSON.parse(await downloadExport("nodes-export", draft));
        element("exported").value = profiles.map(format).join("\n");
        element("export-panel").hidden = false;
        element("exported").select();
        element("export-panel").scrollIntoView({ block: "nearest" });
    }

    element("manual").addEventListener("click", () => {
        if (!busy) openEditor("new", {
            name: "", protocol: "vless", address: "", port: 443, transport: "ws", path: "/", mode: "auto", encryption: "none"
        });
    });
    element("lb-create").addEventListener("click", () => {
        if (busy || element("lb-create").disabled) return;
        trigger(() => openLbDialog("new", null));
    });
    element("lb-dialog-close").addEventListener("click", () => element("lb-dialog").close());
    element("lb-form").addEventListener("submit", event => {
        event.preventDefault();
        const error = element("lb-error");
        error.textContent = "";
        const suffix = element("lb-name").value.trim();
        const name = lbNamePrefix + suffix;
        const strategy = element("lb-strategy").value;
        const members = [...element("lb-members").querySelectorAll("input:checked")].map(input => input.value);
        if (!suffix) {
            error.textContent = "请填写「负载均衡-」后面的名称。";
            return;
        }
        if ([...name].length > 96) {
            error.textContent = messages.lb_name;
            return;
        }
        if (members.length < 2 || members.length > 8) {
            error.textContent = messages.lb_pool;
            return;
        }
        const id = editingLb;
        const save = element("lb-save");
        const label = save.textContent;
        trigger(async () => {
            save.textContent = "保存中…";
            try {
                const result = await rpc("lb-save", id, encode(name), strategy, members.join(","));
                element("lb-dialog").close();
                if (id === "new") selectedNodes.clear();
                feedback(id === "new" ? "负载均衡节点已创建。" : "负载均衡节点已保存。");
                if (result.runtime) await refresh();
                else {
                    await loadNodePage();
                    renderService();
                }
            } finally {
                save.textContent = label;
            }
        }, false, err => { error.textContent = uiError(err); });
    });
    element("test-nodes").addEventListener("click", testAllNodes);
    element("node-close").addEventListener("click", () => element("node-dialog").close());
    element("node-form").addEventListener("submit", event => {
        event.preventDefault();
        trigger(async () => {
            const save = element("node-save");
            const error = element("node-error");
            const label = save.textContent;
            const id = editing;
            error.textContent = "";
            save.textContent = "保存中…";
            let result;
            try {
                result = await rpc("save", id, payload(readEditor()));
            } finally {
                save.textContent = label;
            }
            if (result.connection_changed !== false) forgetNodeTest(id);
            element("node-dialog").close();
            feedback("节点已保存。");
            try {
                if (result.runtime) await refresh();
                else {
                    await loadNodePage();
                    renderService();
                }
            } catch {
                feedback("节点已保存，暂时无法刷新列表。", true);
            }
        }, false, error => { element("node-error").textContent = uiError(error); });
    });
    function uploadCore(file, id) {
        const filename = "k3xray-core-" + id + ".bin";
        const data = new FormData();
        data.append(filename, file, filename);
        return new Promise((resolve, reject) => {
            const request = new XMLHttpRequest();
            request.open("POST", "/_upload");
            request.timeout = 120000;
            request.upload.addEventListener("progress", event => {
                if (event.lengthComputable) {
                    element("operation-output").textContent = "正在上传内核 " + Math.floor(event.loaded * 100 / event.total) + "%";
                }
            });
            request.addEventListener("load", () => {
                if (request.status === 200) resolve(id);
                else reject(new Error(messages.core_upload));
            });
            request.addEventListener("error", () => reject(new Error(messages.core_upload)));
            request.addEventListener("timeout", () => reject(new Error(messages.core_upload)));
            request.send(data);
        });
    }

    const coreDialog = element("core-dialog");
    const coreFile = element("core-file");
    const coreFileName = element("core-file-name");
    const coreFileMeta = element("core-file-meta");
    const coreSubmit = element("core-submit");
    const coreFileLimit = 48 * 1024 * 1024;
    const coreFilePrompt = coreFileMeta.textContent;

    function updateCoreFile() {
        const file = coreFile.files[0];
        const valid = !!file && file.size > 0 && file.size <= coreFileLimit;
        coreSubmit.disabled = !valid;
        coreFileName.textContent = file?.name || "选择内核文件";
        coreFileName.title = file?.name || "";
        coreFileMeta.classList.toggle("error", !!file && !valid);
        if (!file) coreFileMeta.textContent = coreFilePrompt;
        else if (!valid) coreFileMeta.textContent = messages.core_upload;
        else renderTraffic(coreFileMeta, file.size, totalUnits, 1024);
    }

    element("core-version").addEventListener("click", () => {
        if (busy) return;
        coreFile.value = "";
        element("core-current").textContent = "Xray " + status.version;
        updateCoreFile();
        coreDialog.showModal();
    });
    coreFile.addEventListener("change", updateCoreFile);
    element("core-cancel").addEventListener("click", () => coreDialog.close());
    // 换内核之前先留个底：把当前内核拷到可写的 /www/res，交给浏览器下载，
    // 一分钟后再删掉那份副本（6.7MB，不留在 JFFS 里）。
    element("core-download").addEventListener("click", async () => {
        const button = element("core-download");
        const label = button.textContent;
        button.disabled = true;
        button.textContent = "准备中…";
        try {
            const result = await rpc("core-export");
            const link = document.createElement("a");
            link.href = result.url;
            link.download = "xray-" + result.version + "-armv7.bin";
            document.body.append(link);
            link.click();
            link.remove();
            setTimeout(() => { void rpc("core-export-clear").catch(() => {}); }, 60000);
        } catch (error) {
            button.textContent = "导出失败";
            setTimeout(() => { button.textContent = label; }, 2500);
            return;
        } finally {
            button.disabled = false;
        }
        button.textContent = label;
    });
    element("core-form").addEventListener("submit", event => {
        event.preventDefault();
        const file = coreFile.files[0];
        if (busy || !file || file.size === 0 || file.size > coreFileLimit) return;
        coreDialog.close();
        const id = Array.from(crypto.getRandomValues(new Uint8Array(16)), byte => byte.toString(16).padStart(2, "0")).join("");
        trigger(async () => {
            try {
                const result = await applyActivity("core-replace", uploadCore(file, id), String(file.size));
                status.version = result.version;
                renderService();
            } finally {
                void rpc("core-drop", id).catch(() => {});
            }
        });
    });

    element("enabled").addEventListener("change", event => {
        const enable = event.target.checked;
        event.target.checked = !!status.enabled;
        trigger(async () => {
            if (enable && !status.active && firstNode) await applyActivity("select", firstNode);
            await applyActivity(enable ? "start" : "stop");
        }, true);
    });
    for (const button of workModeButtons()) {
        button.addEventListener("click", () => {
            if (button.disabled) return;
            const value = button.dataset.value;
            if (value === savedWorkMode()) return;
            trigger(async () => {
                await applyActivity("work-mode", value);
                status = await rpc("status");
                renderService();
            }, true, error => feedback(uiError(error), true));
        });
    }
    const xlPresetFields = ["china", "trust", "ecs"];
    function xlPresetMode(id) {
        const box = element(`xl-${id}`), custom = element(`xl-${id}-preset`).value === "custom";
        element(`xl-${id}-custom`).hidden = !custom;
        box.disabled = !custom;
        box.required = custom;
    }
    function xlPresetValue(id) {
        const value = element(`xl-${id}-preset`).value;
        return value === "custom" ? element(`xl-${id}`).value.trim() : value;
    }
    for (const id of xlPresetFields) {
        element(`xl-${id}-preset`).addEventListener("change", () => {
            xlPresetMode(id);
            if (!element(`xl-${id}`).disabled) element(`xl-${id}`).focus();
        });
    }
    function showXl(data) {
        const p = data.profile;
        element("xl-status").textContent = data.running ? "xl_dns 正在运行" : data.enabled ? "xl_dns 未就绪" : "代理已关闭，xl_dns 未运行";
        for (const id of xlPresetFields) {
            const menu = element(`xl-${id}-preset`), value = p[id] || "";
            const preset = Array.from(menu.options).some(option => option.value !== "custom" && option.value === value);
            menu.value = preset ? value : "custom";
            element(`xl-${id}`).value = preset ? "" : value;
            menu.disabled = false;
            xlPresetMode(id);
        }
        element("xl-cache").value = p.cache_size;
        element("xl-stale").value = p.cache_stale;
        element("xl-dual").checked = p.dual;
    }
    async function loadXl() {
        element("xl-save").disabled = true;
        try { showXl(await rpc("xl-dns-get")); element("xl-save").disabled = false; }
        catch (e) { element("xl-status").textContent = "无法读取 xl_dns 设置"; }
    }
    element("settings-tab").addEventListener("click", loadXl);
    element("xl-form").addEventListener("submit", async event => {
        event.preventDefault();
        const btn = element("xl-save"), result = element("xl-result");
        if (btn.disabled) return;
        const val = id => element(`xl-${id}`).value.trim();
        const list = id => xlPresetValue(id).split(",").map(x => x.trim()).join(",");
        const trust = list("trust");
        if (trust && !trust.split(",").every(x => x.startsWith("https://"))) { result.textContent = "可信上游只支持 HTTPS DoH。"; return; }
        btn.disabled = true; result.textContent = "正在应用…";
        try {
            showXl(await rpc("xl-dns-save", list("china") || "-", trust || "-", val("cache"), val("stale"), String(element("xl-dual").checked), xlPresetValue("ecs") || "-"));
            result.textContent = "DNS 设置已保存。";
        } catch (e) { result.textContent = "未保存：请检查上游地址、参数和 DNS 连通性。"; }
        finally { btn.disabled = false; }
    });
    element("options").addEventListener("input", updateOptionsButton);
    element("options").addEventListener("change", updateOptionsButton);
    // 四个 DNS 槽位：选「自定义…」该槽变成输入框+↩（点 ↩ 或按 Esc 回到
    // 选择列表）；主档选中预置方案（选项带 data-secondary）时联动次档。
    for (const kind of ["china", "trust"]) {
        const c = dnsKinds[kind];
        for (const [sel, input] of [[c.selP, c.inP], [c.selS, c.inS]]) {
            element(sel).addEventListener("change", () => {
                dnsSlotMode(sel, input, element(sel).value === "custom");
                if (sel === c.selP) {
                    const option = element(sel).selectedOptions[0];
                    const secondary = option?.dataset.secondary;
                    if (secondary) {
                        element(c.selS).value = secondary;
                        dnsSlotMode(c.selS, c.inS, secondary === "custom");
                    }
                }
                updateOptionsButton();
            });
            element(input).addEventListener("change", () => updateOptionsButton());
            element(input).addEventListener("keydown", event => {
                if (event.key !== "Escape") return;
                element(sel).value = sel === c.selP ? "auto" : "none";
                dnsSlotMode(sel, input, false);
                updateOptionsButton();
            });
        }
    }
    element("options").addEventListener("submit", event => {
        event.preventDefault();
        updateOptionsButton();
        if (element("save-options").disabled) return;
        const [ports, udp, trusted, china, proxyLocal, mode] = optionValues();
        trigger(async () => {
            // The software center can omit empty arguments when launching its API script.
            await applyActivity("options", ports, udp, trusted || "-", china || "-", proxyLocal, mode);
            optionsDirty = false;
        }, true, error => feedback(uiError(error), true));
    });
    element("update-rules").addEventListener("click", () => trigger(async () => {
        const button = element("update-rules");
        button.disabled = true;
        try {
            await applyActivity("rules-update");
        } finally {
            try {
                await Promise.all([refreshRules(), rpc("status").then(snapshot => { status = snapshot; })]);
            } finally {
                renderService();
            }
        }
    }, false, () => {}));
    element("nodes-prev").addEventListener("click", () => trigger(() => loadNodePage(nodePage - 1)));
    element("nodes-next").addEventListener("click", () => trigger(() => loadNodePage(nodePage + 1)));
    element("select-all-nodes").addEventListener("click", () => trigger(async () => {
        if (selectedNodes.size === nodeTotal) selectedNodes.clear();
        else {
            const { ids } = await rpc("nodes-ids");
            selectedNodes.clear();
            for (const id of ids) selectedNodes.add(id);
        }
        renderNodePage();
    }));
    element("export-selected").addEventListener("click", () => trigger(exportSelected));
    element("delete-selected").addEventListener("click", () => {
        if (busy || !selectedNodes.size || !window.confirm("删除已勾选的 " + selectedNodes.size + " 条节点？")) return;
        trigger(async () => {
            const ids = [...selectedNodes];
            const { deleted, protected: inUse, failed } = await rpc("nodes-delete", await uploadDraft(ids));
            for (const id of ids) {
                if (id !== status.active || !status.enabled) forgetNodeTest(id);
            }
            selectedNodes.clear();
            feedback("已删除 " + deleted + " 条节点" +
                (inUse ? "，已保留正在使用的节点" : "") + (failed ? "，" + failed + " 条删除失败" : "") + "。", !!failed);
        }, true);
    });
    element("export-config").addEventListener("click", () => trigger(async () => {
        beginOperation("config-export");
        appendOperationNote("正在整理配置备份");
        const content = await downloadExport("config-export");
        const url = URL.createObjectURL(new Blob([content], { type: "application/json" }));
        const link = document.createElement("a");
        link.href = url;
        link.download = "k3xray-config-" + new Date().toISOString().slice(0, 10) + ".json";
        document.body.append(link);
        link.click();
        link.remove();
        setTimeout(() => URL.revokeObjectURL(url), 1000);
        appendOperationNote("已生成配置文件，开始下载");
        finishOperation("配置已导出");
    }, false, error => {
        appendOperationNote(error.message);
        finishOperation(error.message, true);
    }));
    element("import-config").addEventListener("click", () => {
        if (!busy) element("config-file").click();
    });
    element("config-file").addEventListener("change", event => {
        const file = event.target.files[0];
        event.target.value = "";
        if (!file) return;
        trigger(async () => {
            if (file.size > configLimit) throw new Error("配置文件超过 2 MiB。");
            let backup;
            try { backup = JSON.parse(await file.text()); }
            catch { throw new Error(messages.backup_format); }
            if (backup?.format !== "k3xray" || backup.version !== 1) throw new Error(messages.backup_format);
            if (!window.confirm("导入会覆盖当前节点、订阅、自定义名单和运行设置。确认导入？")) return;
            await applyActivity("config-import", uploadDraft(backup, true));
            selectedNodes.clear();
            obsoleteTests.clear();
            testValues.clear();
            nodeTestJob = "";
            nodePage = 1;
            element("node-test-feedback").hidden = true;
            await refreshSubscriptions();
        }, true, error => {
            if (!element("operation-dialog").open) beginOperation("config-import");
            if (element("operation-status").dataset.state !== "failed") {
                appendOperationNote(error.message);
                finishOperation(error.message, true);
            }
        });
    });
    element("close-export").addEventListener("click", () => {
        element("exported").value = "";
        element("export-panel").hidden = true;
    });
    element("operation-dialog").addEventListener("close", () => {
        if (!element("operation-dialog").open) clearTimeout(closeOperationTimer);
    });
    element("operation-log").addEventListener("click", () => {
        element("operation-dialog").close();
        element("log-tab").click();
        element("log-tab").focus();
    });
    element("clear-log").addEventListener("click", () => trigger(async () => {
        await rpc("activity-clear");
        showActivity(await rpc("progress"));
        feedback("运行日志已清空。");
    }));
    trigger(refresh).finally(() => { monitorActivity(); void checkUpdate(); });
    void showStability();
    refreshMetrics();
    void measureLatency();
    void refreshRules();
    if (typeof window.show_menu === "function") {
        window.show_menu(() => {
            if (!window.tabtitle?.length || !window.tablink?.length) return;
            window.tabtitle[window.tabtitle.length - 1] = ["", "软件中心", "离线安装", "K3 Xray"];
            window.tablink[window.tablink.length - 1] = ["", "Module_Softcenter.asp", "Module_Softsetting.asp", "Module_k3xray.asp"];
        });
        if (typeof window.require === "function" && typeof window.showMenuTree === "function") {
            window.require(["/require/modules/menuTree.js"], menuTree => {
                const menus = menuTree.list.map(menu => menu.index === "menu_Softcenter"
                    ? { ...menu, tab: [...(menu.tab || []), { url: "Module_k3xray.asp", tabName: "K3 Xray" }] }
                    : menu);
                window.showMenuTree(menus, { menus: menuTree.exclude.menus(), tabs: menuTree.exclude.tabs() });
            });
        }
    }
}());
