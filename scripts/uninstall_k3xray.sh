#!/bin/sh
set -eu
export PATH=/koolshare/bin:/koolshare/scripts:/sbin:/usr/sbin:/bin:/usr/bin
target=/koolshare/k3xray
[ ! -x "$target/control.sh" ] || "$target/control.sh" stop >/dev/null
cru d K3XrayWatch
rm -f /koolshare/init.d/V98k3xray.sh /koolshare/init.d/N98k3xray.sh \
    /koolshare/webs/Module_k3xray.asp /koolshare/res/k3xray.css \
    /koolshare/res/k3xray-links.js /koolshare/res/k3xray-ui.js /koolshare/res/icon-k3xray.png \
    /koolshare/res/k3xray-site-*.png \
    /koolshare/res/k3xray-logo.png /koolshare/scripts/k3xray_api.sh /koolshare/scripts/uninstall_k3xray.sh
rm -f "$target/control.sh" "$target/firewall.sh" "$target/hook.sh" "$target/config.jq" \
    "$target/jq" "$target/xray" "$target/version" "$target/activity.sh" \
    "$target/routing.jq" "$target/dns.jq" "$target/dns.sh" "$target/smartdns" "$target/dnsclient" \
    "$target/rules.sh" "$target/rules-url" "$target/subscription.sh" "$target/batch.sh" \
    "$target/custom.sh" "$target/custom.jq" "$target/latency.sh" "$target/stability.sh" "$target/runtime-metrics.sh" "$target/latency-sites.json" "$target/node-test.sh" "$target/backup.sh" "$target/core-upload.sh"
rm -f "$target/rules/gfwlist.gz" "$target/rules/chnlist.gz" \
    "$target/rules/chnroute.txt" "$target/rules/rules.json.js"
rmdir "$target/rules" 2>/dev/null || :
rm -f /tmp/k3xray/check.log /tmp/k3xray/service.log /tmp/k3xray/xray.new \
    /tmp/k3xray/start.log /tmp/k3xray/start.state /tmp/k3xray/dns.log /tmp/k3xray/dns.pending \
    /tmp/k3xray/activity.log /tmp/k3xray/activity.state /tmp/k3xray/activity-job-* /tmp/k3xray/site-latency.json \
    /tmp/k3xray/sub-body /tmp/k3xray/sub-id /tmp/k3xray/sub-body-* /tmp/k3xray/sub-lock /tmp/k3xray/draft-* \
    /tmp/k3xray/config-draft-* /tmp/k3xray/export-* \
    /tmp/k3xray/black_domains /tmp/k3xray/white_domains /tmp/k3xray/black_ips /tmp/k3xray/white_ips \
    /tmp/k3xray/dns-chn-domains /tmp/k3xray/dns-gfw-domains /tmp/k3xray/custom-domains
for key in name title description version install; do dbus remove "softcenter_module_k3xray_$key"; done
echo "K3 Xray uninstalled. Node profiles kept in $target/data/nodes."
