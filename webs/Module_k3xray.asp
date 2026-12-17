<!doctype html>
<html lang="zh-CN">
<head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <meta name="referrer" content="same-origin">
    <title>K3 Xray</title>
    <link rel="icon" href="/res/k3xray-logo.png">
    <link rel="stylesheet" href="/index_style.css">
    <link rel="stylesheet" href="/form_style.css">
    <style>
html { background-color: #21333e; }
body.k3-page { background-color: #21333e; }

/* 与 K3 Clash 一致的 998px 定宽居中卡片；本插件不挂软件中心侧栏，直接单列铺满卡片 */
.k3-layout {
    box-sizing: border-box;
    display: grid;
    grid-template-columns: minmax(0, 1fr);
    align-items: start;
    width: 998px;
    max-width: 100%;
    margin: 0 auto 20px;
}
.k3-gutter, .k3-sidebar { display: none; }
/* 工具页不要梅林的顶栏和页脚：顶栏（ASUS RT-K3 / 退出 / 重启 / 语言）会顶出 233px 空白，页脚再压一条 16px。
   与 K3 Clash 的清爽版式一致，只留「‹ 软件中心」返回 */
#TopBanner, #footer, #tabMenu { display: none !important; }
/* 梅林 general.js 会把 #tabMenu 与主面板包进一个匿名 div，并按顶栏高度写内联 margin-top（实测 -140px）；
   顶栏隐藏后这个负边距会把「‹ 软件中心」和标题推出视口，这里强制归零 */
.k3-workspace > div { margin-top: 0 !important; }
.k3-workspace { min-width: 0; }

.k3-panel {
    --surface: #34454e;
    --inset: #273941;
    --ink: #f3f7f8;
    --muted: #becdd3;
    --line: #516974;
    --accent: #82d9ef;
    --danger: #ffb6b3;
    --success: #8de8ac;
    --metric-value: #ffdc75;
    color-scheme: dark;
    box-sizing: border-box;
    color: var(--ink);
    font: 14px/1.5 "Microsoft YaHei", Arial, sans-serif;
    background: linear-gradient(152deg, #4b5c62, #3b4c55 40%, #35474f);
    border: 1px solid #5a6f7a;
    border-radius: 8px;
    padding: 16px;
    box-shadow: 0 8px 22px #101e274d;
}
.k3-panel *, .k3-panel *::before, .k3-panel *::after { box-sizing: border-box; }
.k3-panel a { color: var(--accent); text-decoration: none; }
.k3-panel a:hover { text-decoration: underline; }
.k3-panel h1 { margin: 0; font-size: 26px; line-height: 1.2; letter-spacing: -.35px; }
.k3-panel h2 { margin: 0; font-size: 16px; font-weight: 700; }
.k3-panel p { margin: 5px 0 0; }
.k3-panel .row, .k3-panel .actions, .k3-brand { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
.k3-panel .row { justify-content: space-between; }
.k3-back { font-size: 12px; }
.k3-header { margin: 10px 0 18px; padding: 4px 2px; }
.k3-tabs { display: flex; flex-wrap: wrap; gap: 6px; margin: 0 0 10px; }
.k3-tabs button[aria-selected="true"] { background: #195c75; border-color: var(--accent); }
#sub-dialog { width: min(545px, calc(100vw - 24px)); }
#sub-dialog::backdrop { background: #0d1a22ba; }
.k3-brand img { border-radius: 8px; }
.k3-versions { display: flex; flex-wrap: wrap; gap: 6px; }
.k3-panel .k3-versions p {
    margin: 0;
    padding: 4px 9px;
    border-radius: 5px;
    border: 1px solid #627984;
    background: #30434c;
    color: #d1e2e9;
    font: 12px/1.45 Consolas, monospace;
}
.k3-panel section {
    margin: 0 0 11px;
    padding: 12px 14px;
    background: var(--surface);
    border: 1px solid var(--line);
    border-radius: 6px;
}
.k3-panel section:last-child { margin-bottom: 0; }
.k3-panel .hint, .k3-panel .endpoint, .k3-panel label { color: var(--muted); font-size: 12px; }
.k3-panel .service-state { display: flex; align-items: baseline; gap: 7px; color: var(--muted); font-size: 12px; }
.k3-panel .service-state::before { content: ""; flex: 0 0 7px; height: 7px; border-radius: 50%; background: #9eafb5; }
.k3-panel .service-state[data-state="running"]::before { background: #8de8ac; }
.k3-panel .service-state[data-state="waiting"]::before { background: #ffe097; }
.k3-panel #status { flex-wrap: wrap; margin: 0; }
/* 标题、运行状态、节点延迟、当前模式合并成一行，省下的高度留给趋势图 */
.service-title-row { align-items: baseline; justify-content: flex-start; gap: 12px; }
.service-title-row #status { margin: 0; }
.service-mode { margin: 0 0 0 auto; color: var(--muted); font-size: 12px; white-space: nowrap; }
.service-node {
    display: inline-flex; gap: 7px; align-items: baseline;
    min-width: 0; max-width: 100%; padding-inline-start: 8px; border-inline-start: 1px solid var(--line);
}
.service-node-name { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: var(--ink); }
.service-node-latency { flex: none; color: var(--muted); white-space: nowrap; font-variant-numeric: tabular-nums; }
.runtime-metrics {
    display: grid; gap: 8px; grid-template-columns: repeat(3, minmax(0, 1fr));
    margin: 10px 0 0; padding: 0;
}
.runtime-metric {
    min-width: 0; padding: 7px 9px; background: var(--inset);
    border: 1px solid var(--line); border-radius: 5px;
}
.runtime-metric dt { color: var(--muted); font-size: 12px; }
.runtime-metric dd {
    display: flex; flex-wrap: wrap; align-items: baseline; column-gap: 13px; row-gap: 2px;
    margin: 3px 0 0; color: var(--metric-value); font-size: 13px; font-weight: 700; font-variant-numeric: tabular-nums;
}
.runtime-metric dd > span { white-space: nowrap; }
.k3-panel .reading-unit { color: #fff; }
.runtime-resources b { color: var(--muted); font-size: 12px; font-weight: 400; }
@media (max-width: 560px) {
    .runtime-metrics { grid-template-columns: repeat(2, minmax(0, 1fr)); }
    .runtime-resources { grid-column: 1 / -1; }
}
.metric-up { color: var(--accent); }
.metric-down { color: var(--success); }
/* 3 分钟趋势（60 点 × 3 秒）：历史数据与绘制全在浏览器里完成，路由器每 3 秒出一个样本，且只在本标签打开时采样 */
.trend-panel { margin-top: 12px; }
.trend-head { display: flex; align-items: baseline; justify-content: space-between; column-gap: 10px; row-gap: 3px; flex-wrap: wrap; }
.trend-head h3 { margin: 0; font-size: 13px; }
/* DNS 预置下拉的自定义行：主/次两个框横跨整行 */
/* 主、次两槽并排一行 */
.dns-pair { display: flex; gap: 6px; }
/* DNS 主/次一排两槽；选「自定义…」时该槽的下拉原地换成输入框+↩；
   ↩ 与下拉做等高（覆盖 .k3-panel button 的 min-height:28px） */
.dns-slot { flex: 1; display: flex; min-width: 0; }
.dns-slot select, .dns-slot input { flex: 1; min-width: 0; }
.dns-slot .dns-slot-input[hidden], .dns-slot select[hidden] { display: none; }
.trend-grid { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 8px; margin-top: 8px; }
.trend-chart {
    min-width: 0; margin: 0; padding: 6px 9px 7px; background: var(--inset);
    border: 1px solid var(--line); border-radius: 5px;
}
.trend-chart figcaption {
    display: flex; align-items: baseline; justify-content: space-between; column-gap: 12px;
    margin-bottom: 4px; color: var(--muted); font-size: 11px;
}
.trend-legend { display: inline-flex; align-items: baseline; gap: 5px; min-width: 0; }
.trend-legend i {
    flex: none; width: 8px; height: 8px; border-radius: 2px;
    background: var(--series); align-self: center;
}
.trend-legend small { color: var(--muted); font-size: 10px; }
.trend-legend b {
    color: var(--metric-value); font-size: 12px; font-weight: 700;
    font-variant-numeric: tabular-nums; white-space: nowrap;
}
.trend-chart canvas { display: block; width: 100%; height: 104px; }
@media (max-width: 640px) { .trend-grid { grid-template-columns: 1fr; } }
.latency-panel { margin-top: 14px; padding-top: 12px; border-top: 1px solid var(--line); }
.latency-panel h3 { margin: 0; font-size: 13px; }
.latency-actions { display: flex; flex-wrap: wrap; gap: 6px; }
.k3-panel button.latency-control { display: inline-flex; padding: 2px; gap: 2px; background: var(--inset); }
.latency-chip { padding: 2px 9px; border-radius: 3px; color: var(--muted); white-space: nowrap; }
.latency-source[aria-pressed="false"] span:first-child,
.latency-source[aria-pressed="true"] span:last-child,
#stability-start:not(:disabled):hover .latency-chip { color: var(--ink); background: #396273; }
.latency-grid { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 8px; padding: 0; margin: 8px 0 0; list-style: none; }
.latency-card { display: flex; align-items: center; gap: 7px; min-width: 0; padding: 7px 8px; border: 1px solid var(--line); border-radius: 5px; background: var(--inset); }
.latency-icon { display: block; flex: 0 0 26px; width: 26px; height: 26px; padding: 3px; object-fit: contain;
    background: #354a54; border-radius: 5px; }
.latency-name { flex: 1; min-width: 0; font-size: 12px; font-weight: 700; }
.k3-panel .latency-name a:hover { color: var(--ink); }
.latency-name small { display: block; color: var(--muted); font-size: 11px; font-weight: 400; }
.latency-value { margin-left: auto; white-space: nowrap; color: var(--muted); font-size: 13px; font-weight: 700; font-variant-numeric: tabular-nums; }
:is(.latency-value, .service-node-latency)[data-state="fast"] { color: var(--success); }
:is(.latency-value, .service-node-latency)[data-state="medium"] { color: #ffd080; }
:is(.latency-value, .service-node-latency):is([data-state="slow"], [data-state="failed"]) { color: var(--danger); }
@media (max-width: 720px) { .latency-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); } }
@media (max-width: 420px) { .latency-grid { grid-template-columns: 1fr; } }
.stability-card {
    --status-color: var(--accent);
    margin-top: 8px;
    padding: 12px;
    background: linear-gradient(120deg, #2b434e, var(--inset) 62%);
    border: 1px solid var(--line);
    border-radius: 6px;
    box-shadow: inset 3px 0 var(--status-color);
}
.stability-card[data-state="passed"] { --status-color: var(--success); }
.stability-card[data-state="failed"] { --status-color: var(--danger); }
.stability-heading, .stability-status, .stability-footer {
    display: flex; flex-wrap: wrap; align-items: center; column-gap: 9px; row-gap: 5px;
}
.stability-heading { justify-content: space-between; }
.stability-heading strong { font-size: 13px; }
.stability-badge {
    padding: 2px 7px; border: 1px solid var(--status-color); border-radius: 4px;
    color: var(--status-color); font-size: 11px; font-weight: 700; white-space: nowrap;
}
.stability-steps {
    display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 6px;
    padding: 0; margin: 10px 0; list-style: none;
}
.stability-steps li {
    display: flex; align-items: center; justify-content: center; gap: 5px;
    padding: 5px 3px; border: 1px solid #47616e; border-radius: 4px; background: #23353e;
    color: var(--muted); font-size: 12px; text-align: center;
}
.stability-steps li span { display: grid; place-items: center; width: 14px; height: 14px; flex: none; border: 1px solid currentColor; border-radius: 50%; line-height: 1; }
.stability-steps li[data-state="active"] { color: var(--accent); border-color: currentColor; background: #294754; }
.stability-steps li[data-state="done"] { color: var(--success); }
.stability-steps li[data-state="failed"] { color: var(--danger); border-color: currentColor; }
.stability-steps li[data-state="done"] span::before { content: "✓"; }
.stability-steps li[data-state="active"] span::before { content: "•"; }
.stability-steps li[data-state="failed"] span::before { content: "×"; }
.stability-footer, #stability-duration { font-size: 12px; color: var(--muted); font-variant-numeric: tabular-nums; }
.stability-meter { display: grid; grid-template-columns: repeat(8, minmax(0, 1fr)); gap: 3px; flex: 1 0 90px; }
.stability-meter span { height: 5px; border-radius: 2px; background: #50636d; }
.stability-meter span[data-received] { background: var(--accent); }
.stability-card[data-state="passed"] .stability-meter span[data-received] { background: var(--success); }
#stability-finished { color: var(--muted); }
.k3-panel .activity-output {
    margin: 8px 0 0;
    padding: 8px 10px;
    border: 1px solid var(--line);
    border-radius: 5px;
    background: var(--inset);
    min-height: 4em;
    max-height: min(62vh, 36rem);
    overflow: auto;
    white-space: pre-wrap;
    overflow-wrap: anywhere;
    font: 12px/1.65 Consolas, "Microsoft YaHei", monospace;
}
#operation-dialog { width: min(570px, calc(100vw - 24px)); }
#operation-dialog::backdrop { background: #0d1a22ba; }
#operation-dialog .activity-output { max-height: min(38vh, 15rem); }
.k3-panel .operation-actions { margin-top: 8px; }
.k3-panel .service-state[data-state="failed"]::before { background: var(--danger); }
.k3-panel label { display: block; margin-top: 8px; }
.k3-panel .k3-brand .toggle {
    display: flex;
    align-items: center;
    gap: 6px;
    margin: 0 0 0 6px;
    white-space: nowrap;
}
.k3-panel .toggle input {
    appearance: none;
    width: 36px;
    height: 20px;
    margin: 0;
    flex: 0 0 36px;
    position: relative;
    cursor: pointer;
    border: 1px solid #8095a0;
    border-radius: 11px;
    background: #45575f;
}
.k3-panel .toggle input::before {
    content: "";
    position: absolute;
    top: 3px;
    left: 3px;
    width: 12px;
    height: 12px;
    background: #edf6f9;
    border-radius: 50%;
    transition: transform .15s ease;
}
.k3-panel .toggle input:checked { background: #19779a; border-color: #6698aa; }
.k3-panel .toggle input:checked::before { transform: translateX(16px); }
.k3-panel .toggle input:disabled, .k3-panel button:disabled { opacity: .57; cursor: default; }
.k3-panel :focus-visible { outline: 2px solid var(--accent); outline-offset: 2px; }
.node-table-wrap { margin-top: 8px; overflow-x: auto; }
.k3-panel .node-table { width: 100%; min-width: 615px; table-layout: fixed; border-collapse: collapse; font-size: 13px; }
.node-name-col { width: calc(10em + 3ch + 14px); }
.node-address-col { width: 12em; }
.node-protocol-col { width: 8em; }
.node-port-col { width: 5em; }
.node-latency-col { width: 6.5em; }
.node-table th, .node-table td { padding: 3px 7px; border-bottom: 1px solid var(--line); text-align: left; white-space: nowrap; }
.node-table thead th { color: var(--muted); font-size: 12px; font-weight: 600; vertical-align: bottom; }
.node-table th:last-child { text-align: right; }
.k3-panel .node-name-text { display: block; max-width: 100%; padding: 0; border: 0; background: transparent;
    color: var(--accent); font-weight: 600; text-align: left; overflow: hidden; text-overflow: ellipsis; }
.k3-panel .node-name-text:hover:not(:disabled) { background: transparent; text-decoration: underline; }
.node-address-text { display: block; overflow: hidden; text-overflow: ellipsis; font-variant-numeric: tabular-nums; }
.node-entry .endpoint { white-space: nowrap; }
.node-entry .actions { flex-wrap: nowrap; justify-content: flex-end; gap: 7px; }
.k3-panel .node-entry .actions button { padding: 2px 6px; white-space: nowrap; }
.node-select { margin: 0; width: 14px; height: 14px; accent-color: var(--accent); }
.node-table th:nth-child(4), .node-table th:nth-child(5), .node-table td:nth-child(4), .node-table td:nth-child(5) {
    text-align: right; font-variant-numeric: tabular-nums;
}
.node-test-value { font-size: 12px; color: var(--muted); }
.node-test-value[data-result="success"] { color: #8de8ac; }
.node-test-value[data-result="failed"] { color: var(--danger); }
.k3-panel .node-toolbar { gap: 5px; }
.k3-panel .node-toolbar > button { height: 28px; }
.nodes-pager { margin-top: 8px; }
.k3-panel .nodes-pager p { margin: 0; }
.k3-panel button, .k3-panel textarea, .k3-panel input, .k3-panel select { font: inherit; color: inherit; }
.k3-panel button {
    padding: 4px 10px;
    border: 1px solid #72868f;
    border-radius: 5px;
    background: linear-gradient(#4c626c, #374c56);
    cursor: pointer;
    font-size: 12px;
    min-height: 28px;
}
.k3-panel button:hover:not(:disabled) { background: #4b7081; border-color: #a1cad8; }
.k3-panel button.primary { background: linear-gradient(#257b9a, #195c75); border-color: #6e9eaf; }
.k3-panel button.node-active:disabled {
    background: #77dfc2;
    border-color: #a8f3df;
    color: #102d2b;
    font-weight: 700;
    opacity: 1;
}
.k3-panel .option-checkbox, .k3-panel .sub-kind label { display: flex; align-items: center; gap: 7px; }
.k3-panel .option-toggles { display: flex; flex-wrap: wrap; gap: 10px 22px; }
.k3-panel .option-checkbox input, .k3-panel .sub-kind input { margin: 0; accent-color: var(--accent); }
.k3-panel .sub-kind {
    display: flex;
    flex-wrap: wrap;
    gap: 5px 16px;
    margin: 10px 0 0;
    padding: 4px 8px 8px;
    border: 1px solid var(--line);
    border-radius: 5px;
}
.k3-panel .sub-kind legend { padding: 0 3px; color: var(--muted); font-size: 12px; }
.k3-panel select, .k3-panel textarea, .k3-panel .field-grid input {
    background: #25363f;
    border: 1px solid #667d88;
    border-radius: 5px;
    padding: 4px 7px;
}
.k3-panel select { max-width: 100%; }
.k3-panel select:disabled { opacity: .6; }
.k3-panel textarea { display: block; width: 100%; margin: 5px 0 9px; padding: 7px 8px; resize: vertical; }
.k3-panel textarea::placeholder, .k3-panel #options input::placeholder { color: #a1b5bf; opacity: 1; }
.k3-panel #options input[aria-invalid="true"] { border-color: var(--danger); }
.k3-panel .dns-error { display: block; margin-top: 3px; }
.k3-panel #rule-versions {
    display: grid;
    grid-template-columns: repeat(3, minmax(0, 1fr));
    gap: 6px;
    padding: 0;
    margin: 8px 0;
    list-style: none;
}
.k3-panel #rule-versions li { padding: 6px 8px; border-radius: 4px; background: var(--inset); border: 1px solid var(--line); }
.k3-panel #rule-versions span { display: block; color: var(--muted); font-size: 11px; }
.rules-heading { display: flex; flex-wrap: wrap; align-items: baseline; gap: 4px 10px; }
#rule-source { white-space: nowrap; font-size: 12px; }
#node-dialog, #custom-dialog { width: min(690px, calc(100vw - 24px)); max-height: 88vh; }
#node-dialog::backdrop, #custom-dialog::backdrop { background: #0d1a22ba; }
#lb-dialog { width: min(620px, calc(100vw - 24px)); max-height: 88vh; }
#lb-dialog::backdrop { background: #0d1a22ba; }
#lb-dialog .lb-members-field { margin: 10px 0 0; padding: 6px 10px 8px; border: 1px solid var(--line); border-radius: 6px; }
.k3-panel .lb-name-field { display: flex; align-items: stretch; margin-top: 4px; border: 1px solid #667d88; border-radius: 5px; background: #25363f; overflow: hidden; }
.k3-panel .lb-name-field .lb-name-prefix { display: flex; align-items: center; padding: 4px 0 4px 7px; color: var(--muted); white-space: nowrap; font-size: 12px; user-select: none; }
.k3-panel .field-grid .lb-name-field input { display: block; width: 100%; min-width: 0; margin: 0; padding: 4px 7px 4px 2px; border: 0; border-radius: 0; background: transparent; }
#lb-dialog .lb-members-field legend { padding: 0 4px; color: var(--muted); font-size: 12px; }
.k3-panel .lb-members { display: grid; grid-template-columns: repeat(auto-fill, minmax(150px, 1fr)); gap: 4px 10px; max-height: 220px; overflow: auto; margin-top: 4px; }
.k3-panel .lb-members label { display: flex; align-items: center; gap: 6px; margin: 0; font-size: 12px; cursor: pointer; }
.k3-panel .lb-members input { margin: 0; width: auto; accent-color: var(--accent); }
.k3-panel .subscription-name { display: block; width: 100%; min-width: 0; padding: 2px 0; border: 0;
    background: transparent; color: var(--accent); text-align: center; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.k3-panel .subscription-name:hover { text-decoration: underline; background: transparent; }
#sub-list { display: flex; flex-wrap: wrap; gap: 7px; margin-top: 8px; }
.subscription-row { display: grid; grid-template-columns: minmax(0, 4fr) repeat(2, minmax(0, 1fr)); place-items: center;
    flex: 0 1 166.5px; min-width: 0; max-width: 100%; min-height: 34px; padding: 4px 8px;
    border: 1px solid var(--line); border-radius: 4px; background: var(--inset); }
.k3-panel .icon-button { display: grid; place-items: center; flex: 0 0 24px; width: 24px; height: 24px; padding: 0; line-height: 1; font-size: 17px; font-weight: 700; }
.k3-panel .icon-test { color: #ffdb85; border-color: #8a7956; background: #4e493a; flex-basis: 28px; width: 28px; }
.k3-panel .icon-update { color: #a1f1af; border-color: #567b68; background: #314d43; }
.k3-panel .icon-remove { color: #ffc0bd; border-color: #8b656d; background: #543c47; }
.subscription-row .icon-update { width: 18px; height: 18px; min-height: 0;
    border-radius: 50%; background: transparent; font-size: 12px; }
.subscription-row .icon-remove { width: 17px; height: 17px; min-height: 0;
    font-size: 13px; border: 0; color: #ff9290; background: transparent; }
#sub-preview-dialog { width: min(690px, calc(100vw - 24px)); }
#sub-preview-dialog::backdrop { background: #0d1a22ba; }
.sub-preview-name { color: var(--accent); overflow-wrap: anywhere; }
.sub-preview-list {
    display: grid;
    grid-template-columns: repeat(2, minmax(0, 1fr));
    gap: 7px;
    overflow: auto;
    max-height: min(43vh, 340px);
    list-style: none;
    padding: 0;
    margin: 9px 0;
}
.sub-preview-card { display: flex; justify-content: space-between; align-items: center; gap: 7px; min-width: 0; padding: 6px 7px; border: 1px solid var(--line); border-radius: 5px; background: var(--inset); }
.sub-preview-card span { min-width: 0; overflow-wrap: anywhere; font-size: 12px; }
.k3-panel .sub-preview-actions { justify-content: flex-end; margin-top: 10px; }
@media (max-width: 470px) { .sub-preview-list { grid-template-columns: 1fr; } }
.k3-panel .field-grid { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 5px 12px; margin: 8px 0; }
.k3-panel .field-grid input, .k3-panel .field-grid select { display: block; width: 100%; margin-top: 4px; }
.k3-panel .workmode-row { grid-template-columns: auto minmax(0, 1fr); align-items: center; margin: 4px 0; }
.k3-panel .workmode-inline { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
.k3-panel .workmode-inline .mode-badge { margin-left: auto; }
/* 这行的标签要和按钮同字号，否则一灰一小显得脱节 */
.k3-panel .workmode-row > label, .k3-panel .workmode-row > .workmode-label { color: var(--ink); font-size: 14px; }
/* 三段式按钮：选中态高亮，未选中描边；总开关关闭时整体置灰不可点 */
.k3-panel .mode-segment { display: inline-flex; margin-top: 0; border: 1px solid var(--line); border-radius: 6px; overflow: hidden; background: var(--inset); }
.k3-panel .mode-segment button {
    margin: 0; padding: 5px 12px; border: 0; border-right: 1px solid var(--line);
    background: transparent; color: var(--muted); font-size: 12px; line-height: 1.4;
    cursor: pointer; white-space: nowrap;
}
.k3-panel .mode-segment button:last-child { border-right: 0; }
.k3-panel .mode-segment button:hover:not(:disabled) { background: #2b3c44; color: var(--ink); }
.k3-panel .mode-segment button[aria-pressed="true"] { background: #2f6b86; color: #eaf7ff; font-weight: 700; }
.k3-panel .mode-segment button:disabled { cursor: not-allowed; opacity: .45; }
.k3-panel .field-grid .wide { grid-column: 1 / -1; }
/* 操作列与同行表单控件底边对齐（工作模式等 标签+控件 两行结构） */
.k3-panel .field-grid > .actions { align-items: flex-end; }
.k3-panel .settings-controls select,
.k3-panel .settings-controls input:not([type="checkbox"]) {
    display: block; width: 100%; min-width: 0; height: 28px;
    box-sizing: border-box; margin-top: 4px; padding: 4px 7px;
    color: var(--muted); font: 400 12px/18px "Microsoft YaHei", Arial, sans-serif;
    background: #25363f; border: 1px solid #667d88; border-radius: 5px;
}
.k3-panel .settings-controls input::placeholder { color: #a1b5bf; opacity: 1; }
.k3-panel .settings-controls [hidden], .k3-panel #xl-result:empty { display: none !important; }
.k3-panel .settings-controls .xl-field { min-width: 0; }
.k3-panel .settings-controls .xl-field label[for] { display: block; }
.k3-panel .settings-controls .xl-field label[id] { display: block; margin-top: 5px; }
.k3-panel .settings-controls details { margin: 6px 0; color: var(--muted); font-size: 12px; }
.k3-panel .settings-controls summary { cursor: pointer; }
.k3-panel .settings-controls .xl-advanced-options { margin: 8px 0 0; }
.k3-panel .settings-controls .xl-advanced-options .option-checkbox { min-height: 22px; }
.k3-panel .settings-controls .xl-advanced-options input[type="checkbox"] { flex: 0 0 auto; width: auto; margin: 0; }
.k3-panel .settings-controls .xl-advanced-hint { margin: 4px 0 0; }
.k3-panel .settings-toolbar { margin-top: 8px; }
.k3-panel .settings-toolbar button { min-width: 96px; }
.k3-panel .settings-toolbar button:disabled { background: var(--inset); border-color: var(--line); }
.k3-panel .settings-dns-label { margin-top: 8px; color: var(--muted); font-size: 12px; }
.k3-panel #xl-result { margin: 5px 0 0; }

/* 工作模式模块 */
section[aria-labelledby="workmode-title"] { padding: 10px 12px; }
section[aria-labelledby="workmode-title"] .field-grid { margin: 6px 0; }
.k3-panel .workmode-head .mode-badge[data-state="off"] { display: none; }
.k3-panel .workmode-head { gap: 10px; }
.k3-panel .mode-badge {
    padding: 2px 8px; border: 1px solid var(--line); border-radius: 999px;
    background: var(--inset); color: var(--muted); font-size: 11px; font-weight: 700; white-space: nowrap;
}
.k3-panel .mode-badge[data-state="socks"] { border-color: #4d86a3; color: #9fdcf5; }
.k3-panel .mode-badge[data-state="gateway"] { border-color: #4d9a72; color: #a9ecc4; }
.k3-panel .mode-badge[data-state="off"] { border-color: #7a6a4d; color: #e8d4a4; }
.k3-panel .mode-guide { margin-top: 8px; padding: 8px 10px; border: 1px solid var(--line); border-radius: 6px; background: var(--inset); }
.k3-panel .mode-guide h3 { margin: 0 0 6px; font-size: 13px; color: var(--ink); }
.k3-panel .mode-endpoint { display: flex; flex-wrap: wrap; gap: 8px 22px; margin: 0 0 10px; }
.k3-panel .mode-endpoint div { display: flex; align-items: baseline; gap: 6px; }
.k3-panel .mode-endpoint dt { color: var(--muted); font-size: 12px; }
.k3-panel .mode-endpoint dd { margin: 0; }
.k3-panel .mode-steps { margin: 0; padding-left: 18px; font-size: 12px; line-height: 1.75; color: #c6d5db; }
.k3-panel .mode-steps li + li { margin-top: 2px; }
.k3-panel .mode-guide code {
    padding: 1px 5px; border: 1px solid #4d6270; border-radius: 4px; background: #22343d;
    color: #b7e6ff; font: 12px/1.5 Consolas, monospace;
}
.k3-panel .mode-guide .hint { margin: 8px 0 0; }
.k3-panel .mode-guide .error { margin: 8px 0 0; }
@media (max-width: 550px) { .k3-panel .mode-endpoint { gap: 4px 14px; } }
.k3-panel #save-options:disabled { background: #44545a; border-color: #64777d; color: #becdd3; opacity: .75; }
.k3-panel #feedback { white-space: pre-line; }
.k3-panel .error { color: var(--danger); }
.k3-panel [hidden] { display: none !important; }
@media (max-width: 740px) {
    .k3-layout { display: block; padding: 0 8px; }
    .k3-gutter, .k3-sidebar, #tabMenu { display: none; }
    .k3-panel { padding: 12px; }
}
@media (max-width: 550px) {
    .k3-panel .field-grid, .k3-panel #rule-versions { grid-template-columns: 1fr; }
    .k3-panel .settings-controls .field-grid { grid-template-columns: 1fr; }
}
@media (prefers-reduced-motion: reduce) { .k3-panel .toggle input::before { transition: none; } }

.k3-panel .k3-versions #core-version,
.k3-panel .k3-versions #plugin-version {
    padding: 4px 9px;
    border-radius: 5px;
    border: 1px solid #627984;
    color: var(--accent);
    background: #30434c;
    font: 12px/1.45 Consolas, monospace;
    cursor: pointer;
}
.k3-panel .k3-versions #core-version:hover:not(:disabled),
.k3-panel .k3-versions #plugin-version:hover:not(:disabled) { border-color: var(--accent); }
.k3-panel .k3-versions #plugin-version.update-available {
    border-color: #e6a23c;
    color: #ffd28a;
    animation: k3xray-update-pulse 1.6s ease-in-out infinite;
}
@keyframes k3xray-update-pulse {
    0%, 100% { box-shadow: 0 0 0 0 #e6a23c60; }
    50% { box-shadow: 0 0 0 4px #e6a23c30; }
}
#core-dialog {
    width: min(480px, calc(100vw - 24px));
    padding: 20px;
    background: radial-gradient(ellipse at 0 0, #426472, #31444e 58%);
    border-color: #64808d;
    box-shadow: 0 18px 46px #0a1724a0;
}
#core-dialog::backdrop { background: #0d1a22bf; }
.core-dialog-heading { display: flex; align-items: center; gap: 13px; }
#core-title { font-size: 21px; line-height: 1.3; }
.core-upload-icon {
    display: grid; place-items: center; flex: 0 0 44px; height: 44px;
    border-radius: 10px; border: 1px solid #6894a5; background: #294b5a;
    color: var(--accent); font-size: 25px; line-height: 1;
}
.k3-panel .core-current { margin: 2px 0 0; color: var(--muted); font-size: 12px; }
.core-current strong { margin-inline-start: 3px; color: var(--ink); font-variant-numeric: tabular-nums; }
.k3-panel .core-picker {
    position: relative; display: grid; gap: 5px;
    margin: 18px 0 9px; padding: 17px 14px;
    background: #263a44; border: 1px dashed #6b909e; border-radius: 8px;
    text-align: center;
}
.k3-panel .core-picker:hover, .k3-panel .core-picker:focus-within {
    background: #2a4653; border-color: var(--accent);
}
.k3-panel .core-picker:focus-within { outline: 2px solid var(--accent); outline-offset: 2px; }
#core-file {
    position: absolute; inset: 0; opacity: 0; width: 100%; height: 100%;
    cursor: pointer; margin: 0;
}
#core-file-name {
    overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: var(--accent); font-size: 14px;
}
#core-file-meta.error { color: var(--danger); }
.k3-panel .core-restart-note { margin: 7px 0 16px; }
.k3-panel .core-dialog-actions { justify-content: flex-end; }
/* 下载是另一个方向的出口，靠左放，与右侧的取消/替换分开 */
#core-download { margin-inline-end: auto; }
#operation-dialog[data-core-operation] { border-color: #64808d; }
#operation-dialog[data-core-operation] #operation-title { font-size: 20px; }
</style>
    <script src="/state.js"></script>
    <script src="/help.js"></script>
    <script src="/general.js"></script>
    <script src="/popup.js"></script>
    <script src="/js/jquery.js"></script>
    <script src="/form.js"></script>
    <script defer src="/res/k3xray-links.js?v=0.5.6"></script>
    <script defer src="/res/k3xray-ui.js?v=0.5.10&amp;rev=lb-node-2"></script>
</head>
<body class="k3-page">
<div id="TopBanner"></div>
<div id="Loading" class="popup_bg"></div>
<div class="k3-layout">
<div class="k3-gutter" aria-hidden="true"></div>
<aside class="k3-sidebar">
    <div id="mainMenu"></div>
    <div id="subMenu"></div>
</aside>
<div class="k3-workspace">
<div id="tabMenu" class="submenuBlock"></div>
<main class="k3-panel">
    <a class="k3-back" href="/Module_Softcenter.asp">‹ 软件中心</a>
    <header class="k3-header row">
        <div class="k3-brand">
            <img src="/res/k3xray-logo.png" width="48" height="48" alt="">
            <h1>K3 Xray</h1>
            <label class="toggle"><input type="checkbox" id="enabled" role="switch" disabled><span>启用代理</span></label>
        </div>
        <div class="k3-versions">
            <button type="button" id="plugin-version" title="检查新版本" disabled>插件 …</button>
            <button type="button" id="core-version" title="要不要换个大脑？" aria-haspopup="dialog" disabled>Xray …</button>
        </div>
    </header>
    <div class="k3-tabs" role="tablist" aria-label="K3 Xray">
        <button id="run-tab" type="button" role="tab" aria-selected="true" aria-controls="run-panel">运行状态</button>
        <button id="nodes-tab" type="button" role="tab" aria-selected="false" aria-controls="nodes-panel" tabindex="-1">节点管理</button>
        <button id="settings-tab" type="button" role="tab" aria-selected="false" aria-controls="settings-panel" tabindex="-1">插件设置</button>
        <button id="log-tab" type="button" role="tab" aria-selected="false" aria-controls="log-panel" tabindex="-1">运行日志</button>
    </div>
    <div id="run-panel" role="tabpanel" aria-labelledby="run-tab">
    <section aria-label="运行状态">
        <div class="row service-title-row">
            <p id="status" class="service-state">
                <span id="status-text" role="status">读取服务状态…</span>
                <span class="service-node" id="service-node" hidden>
                    <span id="service-node-name" class="service-node-name"></span>
                    <span id="metric-tcp" class="service-node-latency" title="路由器与当前节点端口建立 TCP 连接的时间">—</span>
                </span>
            </p>
            <p id="run-mode" class="service-mode mode-badge" role="status"></p>
        </div>
        <dl class="runtime-metrics" aria-label="插件运行指标">
            <div class="runtime-metric">
                <dt>Xray 上下行速率</dt>
                <dd>
                    <span><b class="metric-up" aria-label="上行">↑</b> <span id="metric-upload-rate">—</span></span>
                    <span><b class="metric-down" aria-label="下行">↓</b> <span id="metric-download-rate">—</span></span>
                </dd>
            </div>
            <div class="runtime-metric">
                <dt>内核累计流量</dt>
                <dd>
                    <span><b class="metric-up" aria-label="上行">↑</b> <span id="metric-upload-total">—</span></span>
                    <span><b class="metric-down" aria-label="下行">↓</b> <span id="metric-download-total">—</span></span>
                </dd>
            </div>
            <div class="runtime-metric runtime-resources">
                <dt>插件资源占用</dt>
                <dd>
                    <span title="Xray 内核 + SmartDNS + 常驻采样守护，占路由器全部 CPU 算力的比例"><b>CPU</b> <span id="metric-cpu">—</span></span>
                    <span title="整个插件（Xray + SmartDNS + 常驻采样守护）的驻留物理内存"><b>内存</b> <span id="metric-memory">—</span></span>
                </dd>
            </div>
        </dl>
        <div class="trend-panel" aria-label="最近 3 分钟趋势">
            <div class="trend-head">
                <h3>最近 3 分钟</h3>
            </div>
            <div class="trend-grid">
                <figure class="trend-chart">
                    <figcaption>
                        <span class="trend-legend" style="--series: #ffdc75"><i></i>CPU <small>峰值</small><b id="trend-label-cpu">—</b></span>
                        <span class="trend-legend" style="--series: #c9a7ff"><i></i>内存 <small>峰值</small><b id="trend-label-mem">—</b></span>
                    </figcaption>
                    <canvas id="trend-resource" role="img" aria-label="最近 3 分钟 CPU 与内存曲线"></canvas>
                </figure>
                <figure class="trend-chart">
                    <figcaption>
                        <span class="trend-legend" style="--series: #82d9ef"><i></i>上行 <small>峰值</small><b id="trend-label-up">—</b></span>
                        <span class="trend-legend" style="--series: #8de8ac"><i></i>下行 <small>峰值</small><b id="trend-label-down">—</b></span>
                    </figcaption>
                    <canvas id="trend-net" role="img" aria-label="最近 3 分钟上行与下行速率曲线"></canvas>
                </figure>
            </div>
        </div>
        <div class="latency-panel">
            <div class="row">
                <h3 id="latency-title">站点延迟</h3>
                <div class="latency-actions">
                    <button id="stability-start" class="latency-control" type="button" aria-controls="stability-card"
                        title="通过当前节点连接 www.gstatic.com，连续收发后空闲 30 秒再测">
                        <span class="latency-chip">长连接测试</span>
                    </button>
                    <button id="latency-source" class="latency-control latency-source" type="button" aria-label="路由器测试" aria-pressed="false">
                        <span class="latency-chip" aria-hidden="true">浏览器</span><span class="latency-chip" aria-hidden="true">路由器</span>
                    </button>
                </div>
            </div>
            <p id="latency-note" class="hint">从当前浏览器测量 HTTPS 响应时间。</p>
            <ul id="latency-sites" class="latency-grid" aria-labelledby="latency-title"></ul>
            <div id="stability-card" class="stability-card" hidden>
                <div class="stability-heading">
                    <div class="stability-status" role="status">
                        <span id="stability-badge" class="stability-badge"></span>
                        <strong id="stability-result"></strong>
                    </div>
                    <span id="stability-duration"></span>
                </div>
                <div id="stability-progress">
                    <ol id="stability-steps" class="stability-steps" aria-label="测试阶段">
                        <li><span aria-hidden="true"></span>建立连接</li>
                        <li><span aria-hidden="true"></span>持续收发</li>
                        <li><span aria-hidden="true"></span>空闲复测</li>
                    </ol>
                    <div class="stability-footer">
                        <div id="stability-meter" class="stability-meter" role="progressbar" aria-label="收到的回复数" aria-valuemin="0" aria-valuemax="8" aria-valuenow="0">
                            <span></span><span></span><span></span><span></span><span></span><span></span><span></span><span></span>
                        </div>
                        <span id="stability-count"></span>
                        <time id="stability-finished"></time>
                    </div>
                </div>
            </div>
        </div>
    </section>
    </div>
    <div id="nodes-panel" role="tabpanel" aria-labelledby="nodes-tab" hidden>
    <section aria-labelledby="sub-title">
        <div class="row">
            <h2 id="sub-title">链接订阅</h2>
            <button id="sub-add" class="primary" type="button">添加订阅</button>
        </div>
        <div id="sub-list"></div>
        <p id="sub-feedback" role="status" aria-live="polite"></p>
    </section>
    <section aria-labelledby="nodes-title">
        <div class="row">
            <h2 id="nodes-title">节点</h2>
            <div class="actions node-toolbar">
                <button id="test-nodes" class="icon-button icon-test" type="button" title="一键测试真连接" aria-label="一键测试真连接" disabled>⚡︎</button>
                <button id="select-all-nodes" type="button" disabled>全选</button>
                <button id="manual" type="button">手动添加</button>
                <button id="lb-create" type="button" disabled title="勾选 2–8 个普通节点后创建负载均衡节点">负载均衡</button>
                <button id="export-selected" type="button" disabled>导出</button>
                <button id="delete-selected" type="button" disabled>删除</button>
            </div>
        </div>
        <p id="node-test-feedback" class="hint" role="status" hidden></p>
        <div id="node-table-wrap" class="node-table-wrap" hidden>
            <table class="node-table" aria-labelledby="nodes-title">
                <colgroup>
                    <col class="node-name-col"><col class="node-address-col"><col class="node-protocol-col"><col class="node-port-col">
                    <col class="node-latency-col"><col>
                </colgroup>
                <thead>
                    <tr><th scope="col">节点名称</th><th scope="col">IP 地址</th><th scope="col">协议</th><th scope="col">端口</th>
                        <th scope="col">延迟</th><th scope="col">操作</th></tr>
                </thead>
                <tbody id="nodes"></tbody>
            </table>
        </div>
        <p id="nodes-empty" class="hint" hidden>暂无节点</p>
        <nav id="nodes-pager" class="row nodes-pager" aria-label="节点分页" hidden>
            <p id="nodes-page-label" class="hint" role="status"></p>
            <div class="actions">
                <button id="nodes-prev" type="button">上一页</button>
                <button id="nodes-next" type="button">下一页</button>
            </div>
        </nav>
    </section>
    <section id="export-panel" aria-labelledby="export-title" hidden>
        <div class="row">
            <h2 id="export-title">分享链接</h2>
            <button id="close-export" type="button">关闭</button>
        </div>
        <label for="exported">链接含节点凭据。选中后可复制。</label>
        <textarea id="exported" rows="4" readonly spellcheck="false"></textarea>
    </section>
    </div>
    <div id="settings-panel" role="tabpanel" aria-labelledby="settings-tab" hidden>
    <section aria-label="工作模式">
        <div class="field-grid workmode-row">
            <span class="workmode-label" title="自动：AP / 中继模式用 SOCKS，主路由模式用透明代理">工作模式</span>
            <div class="workmode-inline">
                <div id="proxy-mode" class="mode-segment" role="group" aria-label="工作模式">
                    <button type="button" data-value="auto" disabled>自动</button>
                    <button type="button" data-value="gateway" disabled>透明代理</button>
                    <button type="button" data-value="socks" disabled>SOCKS</button>
                </div>
                <span id="workmode-badge" class="mode-badge">—</span>
            </div>
        </div>
        <div id="workmode-guide" class="mode-guide">
            <div id="guide-socks" class="mode-guide-block" hidden>
                <dl class="mode-endpoint">
                    <div><dt>代理</dt><dd>SOCKS5 · 无认证</dd></div>
                    <div><dt>地址</dt><dd><code id="guide-socks-host">—</code> : <code id="guide-socks-port">7890</code></dd></div>
                </dl>
                <ol class="mode-steps">
                    <li>Windows / macOS / iOS / Android：系统网络设置里选 SOCKS5，填上面的地址与端口（手机在 Wi-Fi 高级设置里改）。</li>
                    <li>浏览器插件（SwitchyOmega 等）：选 SOCKS5，勾选“使用远程 DNS（socks5h）”避免 DNS 泄露。</li>
                </ol>
                <p class="hint">只有填了代理的设备走本机 Xray，其余设备仍经原网关上网。</p>
            </div>
            <div id="guide-gateway" class="mode-guide-block" hidden>
                <ol class="mode-steps">
                    <li>客户端默认网关指向本机 LAN 地址 <code id="guide-gw-host">—</code>；本机作主路由时保持 DHCP 自动获取即可。</li>
                    <li>流量由防火墙自动接管，客户端不用填代理；路由器自身的流量由「代理本机流量」决定。</li>
                </ol>
                <p id="guide-gateway-warn" class="error" hidden>当前路由器工作在 AP / 中继模式：二层桥接下客户端流量不经过本机三层转发，透明代理不会生效。请改用「SOCKS」，或把本机切回路由器模式后再用此模式。</p>
            </div>
            <div id="guide-off" class="mode-guide-block" hidden>
                <p class="hint">代理已关闭。启用后按所选工作模式生效：网关模式自动接管，SOCKS 模式在 <code>7890</code> 端口等待客户端连接。</p>
            </div>
        </div>
    </section>
    <section aria-labelledby="options-title">
        <h2 id="options-title">分流与 DNS 设置</h2>
        <form id="options" class="settings-controls">
            <div class="field-grid">
                <label>分流模式
                    <select id="mode" disabled>
                        <option value="global">全局</option>
                        <option value="blacklist">黑名单</option>
                        <option value="whitelist">白名单</option>
                    </select>
                </label>
                <label>代理接管端口
                    <select id="ports" disabled>
                        <option value="all">ALL</option>
                        <option value="web">80、443</option>
                    </select>
                </label>
                <div hidden style="display:none">
                <label>国内 DNS
                        <span class="dns-pair">
<span class="dns-slot" data-kind="china" data-slot="primary">
                            <select id="china-primary-sel" disabled>
                            <option value="auto" data-secondary="auto">自动（宽带下发）</option>
                            <option value="223.5.5.5" data-secondary="223.6.6.6">阿里公共 DNS</option>
                            <option value="119.29.29.29" data-secondary="119.28.28.28">腾讯 DNSPod</option>
                            <option value="114.114.114.114" data-secondary="114.114.115.115">114 DNS</option>
                            <option value="custom">自定义…</option>
                            </select>
                            <input id="china-primary" class="dns-slot-input" type="text" maxlength="190" autocomplete="off" spellcheck="false"
                                aria-describedby="china-dns-error" disabled placeholder="例如 223.5.5.5，或填 wan 用宽带 DNS；按 Esc 返回列表" hidden>
                        </span>
                        <span class="dns-slot" data-kind="china" data-slot="secondary">
                            <select id="china-secondary-sel" disabled>
                            <option value="auto">自动（119.28.28.28）</option>
                            <option value="223.6.6.6">阿里备选</option>
                            <option value="119.28.28.28">腾讯 DNSPod</option>
                            <option value="114.114.115.115">114 备选</option>
                            <option value="none">无备选</option>
                            <option value="custom">自定义…</option>
                            </select>
                            <input id="china-secondary" class="dns-slot-input" type="text" maxlength="190" autocomplete="off" spellcheck="false"
                                aria-describedby="china-dns-error" disabled placeholder="可选，例如 223.6.6.6；按 Esc 返回列表" hidden>
                        </span>
                        </span>
                    <small id="china-dns-hint" class="hint">自动＝优先宽带下发的 DNS，备选 119.28.28.28</small>
                    <small id="china-dns-error" class="dns-error error" hidden></small>
                </label>
                <label>可信 DNS
                        <span class="dns-pair">
<span class="dns-slot" data-kind="trust" data-slot="primary">
                            <select id="trust-primary-sel" disabled>
                            <option value="auto">自动（DoH 8.8.8.8 经节点）</option>
                            <option value="https://8.8.8.8/dns-query" data-secondary="https://8.8.4.4/dns-query">Google Public DNS（DoH）</option>
                            <option value="https://1.1.1.1/dns-query" data-secondary="https://1.0.0.1/dns-query">Cloudflare（DoH）</option>
                            <option value="https://9.9.9.9/dns-query" data-secondary="https://149.112.112.112/dns-query">Quad9（DoH）</option>
                            <option value="custom">自定义…</option>
                            </select>
                            <input id="trust-primary" class="dns-slot-input" type="text" maxlength="190" autocomplete="off" spellcheck="false"
                                aria-describedby="trust-dns-error" disabled placeholder="例如 https://8.8.8.8/dns-query；按 Esc 返回列表" hidden>
                        </span>
                        <span class="dns-slot" data-kind="trust" data-slot="secondary">
                            <select id="trust-secondary-sel" disabled>
                            <option value="auto">自动（DoH 1.0.0.1 经节点）</option>
                            <option value="https://1.0.0.1/dns-query">Cloudflare</option>
                            <option value="https://8.8.4.4/dns-query">Google 备选</option>
                            <option value="https://149.112.112.112/dns-query">Quad9 备选</option>
                            <option value="none">无备选</option>
                            <option value="custom">自定义…</option>
                            </select>
                            <input id="trust-secondary" class="dns-slot-input" type="text" maxlength="190" autocomplete="off" spellcheck="false"
                                aria-describedby="trust-dns-error" disabled placeholder="可选，例如 https://1.0.0.1/dns-query；按 Esc 返回列表" hidden>
                        </span>
                        </span>
                    <small id="trust-dns-hint" class="hint">自动＝默认 DoH：8.8.8.8、1.0.0.1（经节点查询）</small>
                    <small id="trust-dns-error" class="dns-error error" hidden></small>
                </label>
                </div>
            </div>
            <div class="option-toggles">
                <label class="option-checkbox"><input type="checkbox" id="udp" disabled>接管 UDP 流量</label>
                <label class="option-checkbox" title="勾选后路由器自身发出的流量也走代理，仅网关透明代理模式生效">
                    <input type="checkbox" id="proxy-local" disabled>代理本机流量</label>
            </div>
            <div class="actions settings-toolbar">
                <button class="primary" id="save-options" type="submit" disabled>保存分流设置</button>
            </div>
        </form>
        <div class="xl-subsection">
        <div class="row settings-dns-label"><span>DNS 上游</span><span id="xl-status" class="hint" role="status">正在读取状态…</span></div>
        <form id="xl-form" class="settings-controls">
          <div class="field-grid">
           <div class="xl-field">
            <label for="xl-china-preset">国内 DNS</label>
            <select id="xl-china-preset" disabled>
                <option value="">自动（宽带 DNS，备用 119.28.28.28）</option>
                <option value="223.5.5.5,223.6.6.6">阿里公共 DNS</option>
                <option value="119.29.29.29,119.28.28.28">腾讯 DNSPod</option>
                <option value="114.114.114.114,114.114.115.115">114 DNS</option>
                <option value="custom">自定义…</option>
            </select>
            <label id="xl-china-custom" hidden>自定义国内 DNS <input id="xl-china" type="text" maxlength="386" placeholder="例如 wan,119.28.28.28"></label>
           </div>
           <div class="xl-field">
            <label for="xl-trust-preset">可信 DoH</label>
            <select id="xl-trust-preset" disabled>
                <option value="">默认（Google 主用，Cloudflare 备用）</option>
                <option value="https://8.8.8.8/dns-query,https://8.8.4.4/dns-query">Google Public DNS</option>
                <option value="https://1.1.1.1/dns-query,https://1.0.0.1/dns-query">Cloudflare</option>
                <option value="https://9.9.9.9/dns-query,https://149.112.112.112/dns-query">Quad9</option>
                <option value="custom">自定义…</option>
            </select>
            <label id="xl-trust-custom" hidden>自定义可信 DoH <input id="xl-trust" type="text" maxlength="578" placeholder="例如 https://dns.google/dns-query"></label>
           </div>
          </div>
            <details>
                <summary>高级设置</summary>
                <div class="field-grid">
                <label class="xl-field">缓存条数 <input id="xl-cache" type="number" min="0" max="8192" required></label>
                <label class="xl-field">过期应答（秒） <input id="xl-stale" type="number" min="0" max="3600" required></label>
                <div class="xl-field wide">
                <label for="xl-ecs-preset">可信 DoH 的 ECS</label>
                    <select id="xl-ecs-preset" disabled>
                        <option value="">关闭（不发送客户端网段）</option>
                        <option value="custom">自定义网段…</option>
                    </select>
                <label id="xl-ecs-custom" hidden>自定义 ECS <input id="xl-ecs" type="text" maxlength="18" placeholder="填写 IPv4/CIDR"></label>
                </div>
                </div>
                <div class="option-toggles xl-advanced-options">
                    <label class="option-checkbox"><input id="xl-dual" type="checkbox"><span>未分类域名双查</span></label>
                </div>
                <p class="hint xl-advanced-hint">双查会同时查询国内和可信上游；ECS 会向可信上游发送指定网段。缓存参数填 0 表示关闭。</p>
            </details>
            <div class="actions settings-toolbar"><button id="xl-save" type="submit" class="primary" disabled>保存 DNS 设置</button></div>
            <p id="xl-result" role="status"></p>
        </form>
        </div>
    </section>
    <section aria-labelledby="rules-title">
        <div class="row">
            <div class="rules-heading">
                <h2 id="rules-title">规则数据库</h2>
                <a id="rule-source" href="#" target="_blank" rel="noopener" hidden>规则更新源</a>
            </div>
            <button id="update-rules" type="button" disabled>更新规则</button>
        </div>
        <ul id="rule-versions"></ul>
    </section>
    <section aria-labelledby="custom-title">
        <div class="row">
            <h2 id="custom-title">自定义黑白名单</h2>
            <button id="custom-edit" type="button">编辑名单</button>
        </div>
    </section>
    <section aria-labelledby="config-title">
        <div class="row">
            <h2 id="config-title">配置备份</h2>
            <div class="actions">
                <button id="export-config" type="button">导出配置</button>
                <button id="import-config" type="button">导入配置</button>
                <input id="config-file" type="file" accept=".json,application/json" hidden>
            </div>
        </div>
    </section>
    </div>
    <div id="log-panel" role="tabpanel" aria-labelledby="log-tab" hidden>
        <section aria-labelledby="activity-title">
            <div class="row">
                <h2 id="activity-title">运行日志</h2>
                <button id="clear-log" type="button" disabled>清空日志</button>
            </div>
            <pre id="activity-output" class="activity-output">暂无运行日志</pre>
        </section>
    </div>
    <p id="feedback" role="status" aria-live="polite"></p>
</main>
</div>
</div>
<div id="footer"></div>
<dialog class="k3-panel" id="core-dialog" aria-labelledby="core-title">
    <form id="core-form">
        <div class="core-dialog-heading">
            <span class="core-upload-icon" aria-hidden="true">↑</span>
            <div>
                <h2 id="core-title">换脑手术中...</h2>
                <p class="core-current">当前内核 <strong id="core-current"></strong></p>
            </div>
        </div>
        <label class="core-picker" for="core-file">
            <input id="core-file" type="file" aria-label="选择内核文件" aria-describedby="core-file-meta" required>
            <strong id="core-file-name">选择内核文件</strong>
            <span id="core-file-meta" class="hint" role="status">解压后的 Linux ARM 32 位文件 · 最大 48 MiB</span>
        </label>
        <p class="hint core-restart-note">代理运行时，替换内核会断开当前连接。</p>
        <div class="actions core-dialog-actions">
            <button type="button" id="core-download">下载当前内核</button>
            <button type="button" id="core-cancel">取消</button>
            <button class="primary" id="core-submit" type="submit" disabled>上传并替换</button>
        </div>
    </form>
</dialog>
<dialog class="k3-panel" id="operation-dialog" aria-labelledby="operation-title" aria-describedby="operation-status">
    <h2 id="operation-title">运行状态</h2>
    <p id="operation-status" class="service-state" role="status"></p>
    <pre id="operation-output" class="activity-output"></pre>
    <div class="row operation-actions">
        <p id="operation-countdown" class="hint"></p>
        <button id="operation-log" type="button">查看运行日志</button>
    </div>
</dialog>
<dialog class="k3-panel" id="custom-dialog" aria-labelledby="custom-dialog-title">
    <form id="custom-form">
        <div class="row">
            <h2 id="custom-dialog-title">自定义黑白名单</h2>
            <button id="custom-close" type="button">关闭</button>
        </div>
        <p class="hint">每行一条。黑名单走代理，白名单走直连。自定义 IP 先于域名规则，同类冲突时黑名单优先。</p>
        <div class="field-grid">
            <label>黑名单域名<textarea id="black_domains" spellcheck="false" rows="5" placeholder="example.com"></textarea></label>
            <label>白名单域名<textarea id="white_domains" spellcheck="false" rows="5" placeholder="example.cn"></textarea></label>
            <label>黑名单 IPv4 / CIDR<textarea id="black_ips" spellcheck="false" rows="5" placeholder="203.0.113.1"></textarea></label>
            <label>白名单 IPv4 / CIDR<textarea id="white_ips" spellcheck="false" rows="5" placeholder="198.51.100.0/24"></textarea></label>
        </div>
        <p id="custom-error" class="error" role="alert"></p>
        <button id="custom-save" type="submit" class="primary">保存名单</button>
    </form>
</dialog>
<dialog class="k3-panel" id="sub-dialog" aria-labelledby="sub-dialog-title">
    <form id="subscription">
        <div class="row">
            <h2 id="sub-dialog-title">添加订阅</h2>
            <button id="sub-close" type="button">关闭</button>
        </div>
        <fieldset id="sub-kind" class="sub-kind">
            <legend>添加方式</legend>
            <label><input type="radio" name="sub-kind" value="url" checked>订阅地址</label>
            <label><input type="radio" name="sub-kind" value="links">粘贴节点链接</label>
        </fieldset>
        <div id="sub-fields" class="field-grid">
            <label class="wide">订阅名称<input id="sub-name" type="text" maxlength="48" required></label>
            <label class="wide">HTTPS 订阅链接<input id="sub-url" type="url" maxlength="2048" autocomplete="off" spellcheck="false" required></label>
        </div>
        <label id="sub-links-field" hidden>分享链接，每行一条
            <textarea id="links" rows="6" disabled spellcheck="false" autocapitalize="off" placeholder="vless://… 或 trojan://…"></textarea>
        </label>
        <p id="sub-error" role="status" aria-live="polite"></p>
        <button id="sub-save" type="submit" class="primary">保存订阅</button>
    </form>
</dialog>
<dialog class="k3-panel" id="sub-preview-dialog" aria-labelledby="sub-preview-title">
    <form id="sub-preview-form">
        <h2 id="sub-preview-title">订阅详情</h2>
        <p id="sub-preview-name" class="sub-preview-name"></p>
        <p id="sub-preview-status" class="hint" role="status"></p>
        <ul id="sub-preview-list" class="sub-preview-list" aria-label="待加入的节点" hidden></ul>
        <p id="sub-preview-selection" class="hint" role="status" hidden></p>
        <p id="sub-preview-error" class="error" role="alert"></p>
        <div class="actions sub-preview-actions">
            <button id="sub-preview-cancel" type="button">取消</button>
            <button id="sub-preview-confirm" type="submit" class="primary" disabled>确认加入</button>
        </div>
    </form>
</dialog>
<dialog class="k3-panel" id="lb-dialog" aria-labelledby="lb-dialog-title">
    <form id="lb-form">
        <div class="row">
            <h2 id="lb-dialog-title">新建负载均衡节点</h2>
            <button id="lb-dialog-close" type="button">关闭</button>
        </div>
        <div class="field-grid">
            <label>节点名称
                <span class="lb-name-field">
                    <span class="lb-name-prefix">负载均衡-</span>
                    <input id="lb-name" type="text" maxlength="91" placeholder="自定义名称" autocomplete="off" spellcheck="false" required>
                </span>
            </label>
            <label>调度策略
                <select id="lb-strategy">
                    <option value="leastPing">最低延迟（推荐，自动避开故障节点）</option>
                    <option value="leastLoad">最低负载（自动避开故障节点）</option>
                    <option value="roundRobin">轮询（不探测健康状态）</option>
                    <option value="random">随机（不探测健康状态）</option>
                </select>
            </label>
        </div>
        <fieldset class="lb-members-field">
            <legend>成员节点（勾选 2–8 个普通节点）</legend>
            <div id="lb-members" class="lb-members"></div>
        </fieldset>
        <p class="hint">按新连接分配节点，同一条连接固定走一个节点，不会叠加单连接带宽。成员地区不同时同一网站会看到不同出口 IP，银行/支付等敏感站点请勿混用。</p>
        <p id="lb-error" class="error" role="alert"></p>
        <div class="actions">
            <button id="lb-save" class="primary" type="submit">保存节点</button>
        </div>
    </form>
</dialog>
<dialog class="k3-panel" id="node-dialog" aria-labelledby="node-title">
    <form id="node-form">
        <div class="row">
            <h2 id="node-title">编辑节点</h2>
            <button id="node-close" type="button">关闭</button>
        </div>
        <div id="node-fields" class="field-grid"></div>
        <p id="node-error" class="error" role="alert"></p>
        <div class="actions">
            <button id="node-save" class="primary" type="submit">保存节点</button>
        </div>
    </form>
</dialog>
</body>
</html>
