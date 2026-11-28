draft_exists() {
    node_id "$1" && [ -f "$run/draft-$1" ]
}

new_draft() {
    local id prefix=${1:-draft}
    id=$(tr -d '-' < /proc/sys/kernel/random/uuid)
    node_id "$id" || return 1
    ls -td "$run/$prefix-"* 2>/dev/null | tail -n +9 | while IFS= read -r old; do rm -f "$old"; done
    : > "$run/$prefix-$id" && printf '{"ok":true,"id":"%s"}\n' "$id"
}

write_draft() {
    local id=$1 offset=$2 encoded=$3 prefix=${4:-draft} max=${5:-131072} size
    local draft=$run/$prefix-$id
    node_id "$id" && [ -f "$draft" ] || { error_state draft; return 1; }
    case "$offset" in ''|*[!0-9]*) error_state draft; return 1;; esac
    case "$encoded" in ''|*[!A-Za-z0-9+/=]*) error_state draft; return 1;; esac
    [ "${#offset}" -le 7 ] && [ "${#encoded}" -le 2732 ] &&
        [ "$offset" -eq "$(wc -c < "$draft")" ] && [ "$offset" -le "$max" ] ||
        { error_state draft; return 1; }
    printf %s "$encoded" | base64 -d > "$run/draft-part" || { error_state draft; return 1; }
    size=$(wc -c < "$run/draft-part")
    [ "$size" -le 2048 ] && [ "$((offset + size))" -le "$max" ] || { error_state draft; return 1; }
    cat "$run/draft-part" >> "$draft" && echo '{"ok":true}'
}

read_custom_page() {
    local page=$1 list=$data/custom.json
    case "$page" in ''|*[!0-9]*) error_state draft; return 1;; esac
    [ "${#page}" -le 2 ] && [ "$page" -lt 64 ] || { error_state draft; return 1; }
    if [ ! -f "$list" ]; then echo '{"ok":true,"size":0,"page":""}'; return; fi
    "$jq" -cn --argjson size "$(wc -c < "$list")" \
        --arg page "$(dd if="$list" bs=2048 skip="$page" count=1 2>/dev/null | base64 | tr -d '\r\n')" '{ok:true,$size,$page}'
}

publish_batch() {
    local plan=$1 prepared=$2 manifest=$run/batch-manifest line id complete=1
    : > "$manifest" || return 1
    while IFS= read -r line; do
        id=$(tr -d '-' < /proc/sys/kernel/random/uuid)
        if ! node_id "$id" || [ -e "$data/nodes/$id.json" ] || ! printf '%s\n' "$id" >> "$manifest" ||
            ! printf '%s\n' "$line" > "$data/nodes/.$id"; then
            complete=0; break
        fi
    done < "$prepared"
    if [ "$complete" = 1 ]; then
        while IFS= read -r id; do
            if ! mv -f "$data/nodes/.$id" "$data/nodes/$id.json"; then complete=0; break; fi
        done < "$manifest"
        if [ "$complete" = 1 ]; then
            "$jq" -c --argjson added "$(wc -l < "$prepared")" \
                '{ok:true,$added,duplicate,full,invalid:(.invalid + (.items | length) - $added)}' "$plan"
            return $?
        fi
    fi
    while IFS= read -r id; do rm -f "$data/nodes/.$id" "$data/nodes/$id.json"; done < "$manifest"
    error_state storage
}

plan_batch() {
    local draft=$1 plan=$2 configs=$3 limit=$4 selection=${5-}
    draft_exists "$draft" || { error_state draft; return 1; }
    "$jq" -es 'length == 1 and (.[0] | type == "array" and length <= 256)' "$run/draft-$draft" >/dev/null ||
        { error_state config; return 1; }
    "$jq" -ce --argjson port "$port" --arg network tcp -f "$root/config.jq" "$run/draft-$draft" > "$configs" ||
        { error_state config; return 1; }
    set -- "$data/nodes/"*.json
    [ -f "$1" ] || set -- /dev/null
    "$jq" -cn --arg selection "$selection" --argjson limit "$limit" --argjson capacity "$node_limit" \
        --slurpfile profiles "$run/draft-$draft" --slurpfile configs "$configs" '
        ($profiles[0] | length) as $length |
        (if $selection == "" then null
         elif ($selection | test("^[0-9]{1,3}(,[0-9]{1,3}){0,255}$")) then
            ($selection | split(",") | map(tonumber) | unique) |
            if all(.[]; . < $length) then . else error("selection") end
         else error("selection") end) as $selected |
        [inputs | del(.name)] as $existing |
        ([0, $capacity - ($existing | length)] | max) as $available |
        reduce ($profiles[0] | to_entries[] | select(.key as $index |
                $selected == null or ($selected | index($index)) != null)) as $entry
            ({items:[], seen:$existing, duplicate:0, full:0, invalid:0, available:$available};
                $configs[0][$entry.key] as $config |
                if $config == null then .invalid += 1
                else ($entry.value | del(.name)) as $key |
                    if (.seen | index($key)) != null then .duplicate += 1
                    else .seen += [$key] |
                        if $limit and (.items | length) >= $available then .full += 1
                        else .items += [{index:$entry.key,node:$entry.value,config:$config}] end
                    end
                end) | del(.seen)
        ' "$@" > "$plan" || { error_state config; return 1; }
}

preview_batch() {
    local plan=$run/batch-plan configs=$run/batch-configs.json result
    plan_batch "$1" "$plan" "$configs" false &&
        "$jq" -c '{ok:true,indices:[.items[].index],duplicate,invalid,available}' "$plan"
    result=$?
    rm -f "$plan" "$configs"
    return "$result"
}

import_batch() {
    local draft=$1 selection=${2-} plan=$run/batch-plan configs=$run/batch-configs.json prepared=$run/batch-prepared
    local entry
    if ! plan_batch "$draft" "$plan" "$configs" true "$selection"; then
        rm -f "$plan" "$configs"
        return 1
    fi
    if [ -n "$selection" ] && "$jq" -e '.full > 0' "$plan" >/dev/null; then
        rm -f "$plan" "$configs"
        error_state limit
        return 1
    fi
    "$jq" -c '.items[].node' "$plan" > "$prepared" || { error_state storage; return 1; }
    if [ -s "$prepared" ]; then
        "$jq" -c '[.items[].config] as $configs | $configs[0] |
            .outbounds = [$configs | to_entries[] | . as $item | $item.value.outbounds[0] | .tag = ("node-" + ($item.key | tostring))]' \
            "$plan" > "$configs" || { error_state storage; return 1; }
        if ! "$core" run -test -config "$configs" > "$run/check.log" 2>&1; then
            : > "$prepared" || { error_state storage; return 1; }
            "$jq" -c '.items[]' "$plan" | while IFS= read -r entry; do
                printf '%s\n' "$entry" | "$jq" -c '.config' > "$configs" || exit 1
                if "$core" run -test -config "$configs" > "$run/check.log" 2>&1; then
                    printf '%s\n' "$entry" | "$jq" -c '.node' >> "$prepared" || exit 1
                fi
            done || { error_state storage; return 1; }
        fi
    fi
    publish_batch "$plan" "$prepared"
    local result=$?
    rm -f "$run/draft-$draft" "$plan" "$configs" "$prepared" "$run/batch-manifest"
    return "$result"
}
