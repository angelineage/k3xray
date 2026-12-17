#!/bin/sh
umask 077
export PATH=/koolshare/bin:/sbin:/usr/sbin:/bin:/usr/bin
root=/koolshare/k3xray
run=/tmp/k3xray
jq=$root/jq
test_host=www.gstatic.com

fail() { printf '{"ok":false,"error":"%s"}\n' "$1"; exit 1; }
valid_id() {
    case "$1" in ''|*[!0-9a-f]*) return 1;; esac
    [ "${#1}" -eq 32 ]
}

start_test() {
    exec 8>"$run/node-test.lock" || fail storage
    if ! flock -n 8; then
        id=$(cat "$run/node-test.current" 2>/dev/null)
        valid_id "$id" && [ -d "$run/node-test-$id" ] || fail busy
    else
        id=$(tr -d '-' < /proc/sys/kernel/random/uuid)
        valid_id "$id" || fail storage
        stage=$run/node-test-$id
        mkdir "$stage" && : > "$stage/results" &&
            printf '%s\n' "$id" > "$run/node-test.current.new" &&
            mv -f "$run/node-test.current.new" "$run/node-test.current" || fail storage
        ls -td "$run"/node-test-[0-9a-f]* 2>/dev/null | tail -n +5 | while IFS= read -r old; do
            rm -f "$old/results" "$old/done" "$old/done.new" "$old/config.json" "$old/core.log" \
                "$old/ports" "$old/ids" "$old/profiles" "$old/outbounds" "$old/tasks" "$old/nodes/"*.json
            rmdir "$old/nodes" 2>/dev/null || :
            rmdir "$old" 2>/dev/null || :
        done
        nohup "$0" worker "$id" </dev/null >/dev/null 2>&1 &
    fi
    printf '{"ok":true,"id":"%s"}\n' "$id"
}

test_status() {
    if [ "$1" = latest ]; then
        if [ -s "$root/data/node-test-latest.json" ]; then
            local id hash scope=
            local old_ifs=$IFS
            IFS=,
            for id in ${2-}; do
                valid_id "$id" || continue
                hash=$(sha256sum "$root/data/nodes/$id.json" 2>/dev/null) || continue
                scope="$scope$id ${hash%% *}
"
            done
            IFS=$old_ifs
            "$jq" -ce --arg scope "$scope" '
                ($scope | split("\n") | map(split(" ") | select(length==2) | {key:.[0],value:.[1]}) | from_entries) as $current |
                .fingerprints as $saved |
                .values |= with_entries(select(.key as $k | $current[$k]!=null and $current[$k]==$saved[$k])) |
                del(.fingerprints)
            ' "$root/data/node-test-latest.json" || fail storage
        else
            echo '{"ok":true,"state":"empty","values":{}}'
        fi
        return
    fi
    valid_id "$1" || fail node_test_expired
    stage=$run/node-test-$1
    [ -d "$stage" ] || fail node_test_expired
    local state=running error=
    if [ -f "$stage/done" ]; then
        read -r state error < "$stage/done"
    elif (flock -n 8) 8>"$run/node-test.lock"; then
        if [ -f "$stage/done" ]; then read -r state error < "$stage/done"
        else state=failed; error=node_test_start; fi
    fi
    "$jq" -Rnc --arg state "$state" --arg error "$error" --arg scope "${2-}" '
        ($scope | split(",")) as $ids |
        [inputs | split(" ") | select(length==2) |
            {key:.[0],value:(.[1] | fromjson)}] as $results |
        {ok:true,$state,$error,count:($results|length),
         success:([$results[] | select(.value != null)]|length),
         values:([$results[] | select(.key as $key | $scope=="" or ($ids|index($key))!=null)] | from_entries)}
    ' < "$stage/results"
}

snapshot_nodes() (
    exec 9>"$run/lock" && flock -x 9 || exit 1
    set -- "$root/data/nodes/"*.json
    [ -f "$1" ] || exit 0
    cp "$@" "$stage/nodes/"
)

make_test_config() {
    # Only a loopback TCP listener is needed for each profile.
    set -- /proc/net/tcp
    if [ -r /proc/net/tcp6 ]; then set -- "$@" /proc/net/tcp6; fi
    awk 'FNR>1 {split($2,a,":"); used[a[2]]=1}
        END {for (p=12000; p<12256; p++) if (!used[sprintf("%04X",p)]) print p}' \
        "$@" > "$stage/ports" || return 1
    [ "$(wc -l < "$stage/ports")" -ge "$(wc -l < "$stage/ids")" ] || return 1
    "$jq" -ca --argjson port 1 --arg network tcp -f "$root/config.jq" "$stage/profiles" > "$stage/outbounds" ||
        return 1
    "$jq" -cn --arg host "$test_host" --argjson bypass "$((bypass_mark))" --rawfile ids "$stage/ids" \
        --rawfile ports "$stage/ports" --slurpfile outbounds "$stage/outbounds" '
        ($ids | split("\n")) as $ids | ($ports | split("\n")) as $ports |
        [$outbounds[0] | to_entries[] | select(.value != null) |
            {id:$ids[.key],port:($ports[.key] | tonumber),outbound:.value.outbounds[0]}] as $items |
        {log:{loglevel:"warning",access:"none"},
         inbounds:[$items[] | {tag:.id,listen:"127.0.0.1",port,protocol:"dokodemo-door",
            settings:{address:$host,port:443,network:"tcp",followRedirect:false}}],
         outbounds:[$items[] | .id as $id | .outbound |
            .tag=$id | .streamSettings.sockopt.mark=$bypass],
         routing:{rules:[$items[] | {type:"field",inboundTag:[.id],outboundTag:.id}]}}
    ' > "$stage/config.json" &&
        "$jq" -r '.inbounds[] | [.tag,.port] | join(" ")' "$stage/config.json" > "$stage/tasks"
}

test_node() {
    local timing
    timing=$(LC_ALL=C curl -q -sS --noproxy '*' --proto '=https' --connect-timeout 4 --max-time 7 \
        --connect-to "$test_host:443:127.0.0.1:$2" -o /dev/null -w '%{http_code} %{time_starttransfer}' \
        -- "https://$test_host/generate_204" 2>/dev/null) || timing=
    printf '%s\n' "$timing" | awk -v id="$1" '
        $1 == "204" && $2 > 0 {ms=int($2*1000+0.5)}
        END {printf "%s %s\n", id, ms=="" ? "null" : ms}
    ' >> "$stage/results"
}

save_latest() (
    set -e
    local id hash target=$root/data/node-test-latest.json
    while read -r id; do
        hash=$(sha256sum "$stage/nodes/$id.json") || exit 1
        printf '%s %s\n' "$id" "${hash%% *}"
    done < "$stage/ids" > "$stage/fingerprints" || exit 1
    "$jq" -Rnc --rawfile fp "$stage/fingerprints" --argjson at "$(date +%s)" '
        def entries: map(split(" ") | select(length==2) | {key:.[0],value:.[1]}) | from_entries;
        ([inputs] | entries | map_values(fromjson)) as $values |
        ($fp | split("\n") | entries) as $fingerprints |
        if ($values|length)==0 or ($values|keys)!=($fingerprints|keys) then error("incomplete results")
        else {ok:true,state:"done",$at,$values,$fingerprints} end
    ' < "$stage/results" > "$target.new" && mv -f "$target.new" "$target"
)

finish_test() {
    local code=$1
    if [ "$code" = 0 ] && ! save_latest; then code=1; test_error=storage; fi
    rm -f "$stage/fingerprints"
    if [ -n "$test_pid" ]; then
        kill "$test_pid" 2>/dev/null || :
        wait "$test_pid" 2>/dev/null || :
    fi
    rm -f "$stage/config.json" "$stage/core.log" "$stage/ports" \
        "$stage/ids" "$stage/paths" "$stage/profiles" "$stage/outbounds" "$stage/tasks" "$stage/nodes/"*.json
    rmdir "$stage/nodes" 2>/dev/null || :
    if [ "$code" = 0 ]; then printf 'done\n' > "$stage/done.new"
    else printf 'failed %s\n' "${test_error:-node_test_start}" > "$stage/done.new"; fi
    mv -f "$stage/done.new" "$stage/done"
}

run_test() {
    valid_id "$1" && [ "$1" = "$(cat "$run/node-test.current" 2>/dev/null)" ] || exit 1
    stage=$run/node-test-$1
    [ -d "$stage" ] || exit 1
    trap 'finish_test "$?"' EXIT
    . "$root/firewall.sh"
    mkdir "$stage/nodes" && snapshot_nodes || exit 1
    set -- "$stage/nodes/"*.json
    [ -f "$1" ] || { test_error=missing; exit 1; }
    [ "$#" -le 128 ] || exit 1
    : > "$stage/ids"
    : > "$stage/paths"
    for file do
        name=${file##*/}
        valid_id "${name%.json}" || exit 1
        # 负载均衡节点是组合条目，不参与单节点真连接测试
        if "$jq" -e '.kind == "lb"' "$file" >/dev/null 2>&1; then continue; fi
        printf '%s\n' "${name%.json}" >> "$stage/ids"
        printf '%s\n' "$file" >> "$stage/paths"
    done
    [ -s "$stage/ids" ] || exit 0
    # shellcheck disable=SC2046
    "$jq" -cs '.' $(cat "$stage/paths") > "$stage/profiles" && make_test_config || exit 1
    while read -r id; do
        if ! grep -q "^$id " "$stage/tasks"; then printf '%s null\n' "$id" >> "$stage/results"; fi
    done < "$stage/ids"
    [ -s "$stage/tasks" ] || exit 0
    "$root/xray" run -config "$stage/config.json" 8>&- </dev/null >"$stage/core.log" 2>&1 &
    test_pid=$!
    read -r id first_port < "$stage/tasks"
    hex=$(printf '%04X' "$first_port")
    ready=0
    for try in 1 2 3 4 5 6 7 8 9 10; do
        kill -0 "$test_pid" 2>/dev/null || break
        if awk -v port="0100007F:$hex" '$2==port && $4=="0A" {found=1} END {exit !found}' /proc/net/tcp; then
            ready=1
            break
        fi
        sleep 1
    done
    [ "$ready" = 1 ] || exit 1
    # Three lanes keep their own pace; a slow probe no longer blocks all lanes.
    local lane probes= probe
    for lane in 0 1 2; do
        (
            count=0
            while read -r id test_port; do
                if [ "$((count % 3))" -eq "$lane" ]; then test_node "$id" "$test_port" || exit 1; fi
                count=$((count+1))
            done < "$stage/tasks"
        ) &
        probes="$probes $!"
    done
    local failed=0
    for probe in $probes; do wait "$probe" || failed=1; done
    exit "$failed"
}

mkdir -p "$run" || fail storage
case "$1" in
    node-test-start) start_test ;;
    node-test-status) test_status "$2" "$3" ;;
    worker) run_test "$2" ;;
    *) fail request ;;
esac
