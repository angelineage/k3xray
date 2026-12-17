xl_profile() {
    if [ -n "${xl_candidate:-}" ]; then printf '%s\n' "$xl_candidate"
    elif [ -f "$data/xl-dns.json" ]; then "$jq" -ce . "$data/xl-dns.json"
    else printf '%s\n' '{"china":"","trust":"","cache_size":8192,"cache_stale":60,"dual":false,"ecs":""}'
    fi
}

xl_status() {
    local profile live=false
    profile=$(xl_profile) || return 1
    if dns_ready; then live=true; fi
    "$jq" -cn --argjson profile "$profile" --argjson running "$live" --argjson enabled "$enabled" '{ok:true,$profile,$running,$enabled}'
}

xl_save() {
    local china=$1 trust=$2 cache=$3 stale=$4 dual=$5 ecs=$6 xl_candidate profile next
    [ "${#china}" -le 386 ] && [ "${#trust}" -le 578 ] && [ "${#ecs}" -le 18 ] || return 1
    [ "$china" != '-' ] || china=
    [ "$trust" != '-' ] || trust=
    [ "$ecs" != '-' ] || ecs=
    valid_dns "$china" 2 1 && valid_dns "$trust" 3 || return 1
    case "$trust" in '') ;; *) printf '%s\n' "$trust" | awk -F, '{for(i=1;i<=NF;i++) if ($i !~ /^https:\/\//) exit 1}' || return 1;; esac
    case "$ecs" in '') ;; *) printf '%s\n' "$ecs" | awk -F'[./]' 'NF!=5{exit 1}{for(i=1;i<=5;i++) if ($i !~ /^[0-9]+$/ || $i> (i==5?32:255)) exit 1}' || return 1;; esac
    profile=$("$jq" -cne --arg china "$china" --arg trust "$trust" --arg cache "$cache" --arg stale "$stale" --arg dual "$dual" --arg ecs "$ecs" '
      def num($s;$lo;$hi): if ($s|test("^[0-9]{1,5}$")) then ($s|tonumber|select(. >= $lo and . <= $hi)) else empty end;
      select($dual=="true" or $dual=="false") | {$china,$trust,cache_size:num($cache;0;8192),cache_stale:num($stale;0;3600),dual:($dual=="true"),$ecs}' ) || return 1
    next=$data/xl-dns.new
    printf '%s\n' "$profile" > "$next" || return 1
    xl_candidate=$profile
    if [ "$enabled" = 1 ] && ! refresh_dns '' '' probe; then rm -f "$next"; return 1; fi
    if ! mv -f "$next" "$data/xl-dns.json"; then
        xl_candidate=
        [ "$enabled" != 1 ] || refresh_dns '' '' probe
        return 1
    fi
    xl_status
}
