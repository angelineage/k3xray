#!/bin/sh
umask 077
root=/koolshare/k3xray
run=/tmp/k3xray
jq=$root/jq
saved=$root/data/subscriptions.json
mkdir -p "$run" || exit 1
fail() { printf '{"ok":false,"error":"%s"}\n' "$1"; exit 1; }
endpoint_filter='capture("^https://(?<host>(?:[A-Za-z0-9-]+\\.)+[A-Za-z][A-Za-z0-9-]*)(?<port>:[0-9]{1,5})?(?:[/?][A-Za-z0-9._~:/?@!$&()*+,;=%-]*)?$")
            | ((.port // ":443") | ltrimstr(":") | tonumber) as $port
            | select($port > 0 and $port <= 65535) | .host + " " + ($port | tostring)'
endpoint_for() {
    "$jq" -ner --arg url "$1" '$url | '"$endpoint_filter"
}
if [ "$1" = validate-file ]; then
    "$jq" -es 'length == 1 and (.[0] |
        type == "array" and length <= 16 and (map(.id) | length == (unique | length)) and
        (map(.url) | length == (unique | length)) and
        all(.[]; (.id | type=="string" and test("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$")) and
            (.name | type=="string" and length>0 and length<=48 and (test("[\\x00-\\x1f\\x7f]")|not)) and
            (.url | type=="string" and length<=2048 and (['"$endpoint_filter"'] | length==1))))' "$2" >/dev/null
    exit $?
fi
exec 8>"$run/sub-lock" && flock -x 8 || fail storage
if [ ! -f "$saved" ]; then
    legacy=$(cat "$root/data/subscription" 2>/dev/null || :)
    id=$(cat /proc/sys/kernel/random/uuid)
    "$jq" -cn --arg url "$legacy" --arg id "$id" 'if $url == "" then [] else [{id:$id, name:"已有订阅",url:$url}] end' > "$saved.new" &&
        mv -f "$saved.new" "$saved" || fail storage
    rm -f "$root/data/subscription"
fi
case "$1" in
    sub-list)
        "$jq" -c '{ok:true, subscriptions:map({id,name})}' "$saved" ;;
    sub-get)
        "$jq" -ce --arg id "$2" '.[] | select(.id == $id) | {ok:true,subscription:.}' "$saved" || fail sub_expired ;;
    sub-add|sub-save)
        id=
        if [ "$1" = sub-save ]; then
            id=$2
            "$jq" -e --arg id "$id" 'any(.[]; .id == $id)' "$saved" >/dev/null || fail sub_expired
            shift
        fi
        draft=
        case "$2" in
            draft-*)
                token=${2#draft-}
                case "$token" in ''|*[!0-9a-f]*) fail draft;; esac
                [ "${#token}" -eq 32 ] || fail draft
                draft=$run/draft-$token
                [ -f "$draft" ] && [ "$(wc -c < "$draft")" -le 3200 ] || fail draft
                entry=$(cat "$draft") || fail draft ;;
            ''|*[!A-Za-z0-9+/=]*) fail sub_url ;;
            *)
                [ "${#2}" -le 3200 ] || fail sub_url
                entry=$(printf %s "$2" | base64 -d) || fail sub_url ;;
        esac
        name=$(printf '%s' "$entry" | "$jq" -er '.name | select(type=="string" and length>0 and length<=48 and (test("[\\x00-\\x1f\\x7f]")|not))') || fail sub_name
        url=$(printf '%s' "$entry" | "$jq" -er '.url | select(type=="string" and length<=2048)') || fail sub_url
        endpoint_for "$url" >/dev/null || fail sub_url
        "$jq" -e --arg url "$url" --arg id "$id" 'any(.[]; .url == $url and .id != $id)' "$saved" >/dev/null && fail sub_duplicate
        new=false
        if [ -z "$id" ]; then
            [ "$("$jq" 'length' "$saved")" -lt 16 ] || fail sub_limit
            id=$(cat /proc/sys/kernel/random/uuid)
            new=true
        fi
        "$jq" -c --arg id "$id" --arg name "$name" --arg url "$url" --argjson new "$new" '
            if $new then . + [{$id,$name,$url}] else map(if .id == $id then .name=$name | .url=$url else . end) end
            ' "$saved" > "$saved.new" &&
            mv -f "$saved.new" "$saved" || fail storage
        [ -z "$draft" ] || rm -f "$draft"
        echo '{"ok":true}' ;;
    sub-delete)
        "$jq" -c --arg id "$2" 'map(select(.id != $id))' "$saved" > "$saved.new" &&
            mv -f "$saved.new" "$saved" || fail storage
        echo '{"ok":true}' ;;
    sub-update)
        url=$("$jq" -er --arg id "$2" '.[] | select(.id == $id) | .url' "$saved") || fail sub_expired
        endpoint=$(endpoint_for "$url") || fail sub_url
        read -r host port <<EOF
$endpoint
EOF
        [ "$port" -gt 0 ] && [ "$port" -le 65535 ] || fail sub_url
        addresses=$("$root/dnsclient" -4 -q -t 3 -i 1 @127.0.0.1 "$host" 2>/dev/null) || fail sub_dns
        ip=$(printf '%s\n' "$addresses" | awk -F. '
            NF==4 && /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ && $1>0 && $1<224 &&
            $1!=10 && $1!=127 && !($1==100 && $2>=64 && $2<=127) && !($1==169 && $2==254) &&
            !($1==172 && $2>=16 && $2<=31) && !($1==192 && ($2==168 || $2==0)) &&
            !($1==198 && ($2==18 || $2==19)) {print; exit}')
        [ -n "$ip" ] || fail sub_dns
        id=$(tr -d '-' < /proc/sys/kernel/random/uuid)
        case "$id" in ''|*[!0-9a-f]*) fail storage;; esac
        [ "${#id}" -eq 32 ] || fail storage
        body=$run/sub-body-$id
        trap 'rm -f "$body.new"' EXIT
        code=$(printf 'url = "%s"\n' "$url" | curl -q --config - -fsS --noproxy '*' --proto '=https' \
            --resolve "$host:$port:$ip" --connect-timeout 5 --max-time 15 --max-filesize 131072 \
            -A 'v2rayN/7.0' -o "$body.new" -w '%{http_code}' 2>/dev/null) || fail sub_fetch
        [ "$code" = 200 ] && [ -s "$body.new" ] && [ "$(wc -c < "$body.new")" -le 131072 ] || fail sub_fetch
        mv -f "$body.new" "$body" || fail storage
        ls -t "$run"/sub-body-* 2>/dev/null | tail -n +9 | while IFS= read -r old; do rm -f "$old"; done
        "$jq" -cn --arg id "$id" --argjson size "$(wc -c < "$body")" '{ok:true,$id,$size}' ;;
    sub-page)
        case "$2" in ''|*[!0-9a-f]*) fail sub_expired;; esac
        [ "${#2}" -eq 32 ] && [ -s "$run/sub-body-$2" ] || fail sub_expired
        case "$3" in ''|*[!0-9]*) fail sub_expired;; esac
        [ "${#3}" -le 2 ] && [ "$3" -lt 64 ] || fail sub_expired
        page=$(dd if="$run/sub-body-$2" bs=2048 skip="$3" count=1 2>/dev/null | base64 | tr -d '\r\n')
        "$jq" -cn --arg page "$page" '{ok:true,$page}' ;;
    *) fail request ;;
esac
