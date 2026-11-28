#!/bin/sh
umask 077
export PATH=/koolshare/bin:/sbin:/usr/sbin:/bin:/usr/bin
# RAM-resident toolchain: 9 HTTPS probes per sweep, each exec'ing curl. Without
# this every probe re-reads curl's libs and the CA bundle from squashfs.
[ -f /koolshare/k3xray/memcache.sh ] && . /koolshare/k3xray/memcache.sh
root=/koolshare/k3xray
run=/tmp/k3xray
jq=$root/jq
[ -x /tmp/k3xray-mem/bin/jq ] && jq=/tmp/k3xray-mem/bin/jq
sites=$root/latency-sites.json
cache=$run/site-latency.json

case "$1" in
    latency-sites) "$jq" -c '{ok:true,sites:.}' "$sites"; exit $? ;;
    latency-probe) ;;
    *) exit 1 ;;
esac

cached_result() {
    [ -s "$cache" ] || return 1
    local checked now
    checked=$("$jq" -er '.checkedAt | numbers' "$cache") || return 1
    now=$(date +%s)
    [ "$now" -ge "$checked" ] && [ "$((now - checked))" -lt 15 ] && cat "$cache"
}

mkdir -p "$run" || exit 1
cached_result && exit 0
exec 8>"$run/site-latency.lock" || exit 1
if ! flock -n 8; then
    echo '{"ok":true,"pending":true}'
    exit 0
fi
cached_result && exit 0

stage=$run/site-latency-$$
stamp=$(date +%s)-$$
mkdir "$stage" || exit 1
trap 'rm -f "$stage/"*; rmdir "$stage"' EXIT
"$jq" -r '.[] | [.id,.url] | join(" ")' "$sites" > "$stage/targets" || exit 1

# One curl process for all sites. Previously each site was its own curl: nine
# execs of a dynamically linked binary, each re-reading the loader, libs and CA
# bundle from squashfs (~500 sectors apiece). curl 7.84 can run them in the same
# process with --parallel, so the whole sweep costs one exec.
# Each URL carries its own k3_probe=<stamp>-<id> so the -w output can be mapped
# back to a site without relying on redirect-normalised URLs.
{
    printf 'curl -q -sS --noproxy "*" --proto "=https" --connect-timeout 4 --max-time 6 --range 0-0 --max-filesize 65536 '
    while read -r id url; do
        printf -- '-o /dev/null --url "%s?k3_probe=%s-%s" ' "$url" "$stamp" "$id"
    done < "$stage/targets"
    printf -- '--parallel --parallel-max 3 -w "%%{url_effective} %%{http_code} %%{time_starttransfer}\\n"\n'
} > "$stage/probe.sh"
sh "$stage/probe.sh" > "$stage/raw" 2>/dev/null

while read -r id url; do
    awk -v id="$id" -v key="k3_probe=$stamp-$id " '
        index($0, key) { code = $(NF-1); t = $NF }
        END {
            if (code ~ /^[2-5][0-9][0-9]$/ && t > 0) ms = int(t * 1000 + 0.5)
            printf "%s\t%s\n", id, (ms == "" ? "null" : ms)
        }
    ' "$stage/raw" > "$stage/$id"
done < "$stage/targets"

while read -r id url; do
    cat "$stage/$id" || exit 1
done < "$stage/targets" > "$stage/results"
"$jq" -Rnc --argjson checkedAt "$(date +%s)" \
    '{ok:true,$checkedAt,values:([inputs | split("\t") | {key:.[0],value:(.[1] | fromjson)}] | from_entries)}' \
    < "$stage/results" > "$stage/response" &&
    mv -f "$stage/response" "$cache" &&
    cat "$cache"
