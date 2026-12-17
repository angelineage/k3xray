custom_file=$data/custom.json

prepare_custom() {
    local file=${1:-$custom_file} target
    for target in black_domains white_domains black_ips white_ips; do : > "$run/$target" || return 1; done
    [ -r "$file" ] || return 0
    [ -s "$file" ] || return 0
    for target in black_domains white_domains black_ips white_ips; do
        "$jq" -r --arg key "$target" '.[$key][]' "$file" > "$run/$target" || return 1
    done
    if [ -s "$run/black_domains" ] && [ -s "$run/white_domains" ]; then
        uncovered_domains "$run/black_domains" "$run/white_domains" > "$run/white_domains.new" &&
            mv -f "$run/white_domains.new" "$run/white_domains" || return 1
    fi
}

uncovered_domains() {
    awk 'FILENAME==ARGV[1] {custom[$0]=1; next}
        {parent=$0; while (1) {if (parent in custom) next; if (!sub(/^[^.]+\./,"",parent)) break} print}' "$1" "$2"
}

merge_dns_domains() {
    [ -s "$run/black_domains" ] || [ -s "$run/white_domains" ] || return 0
    if [ -x "$root/k3-helper" ]; then
        "$root/k3-helper" lists "$run"
        return $?
    fi
    cat "$run/black_domains" "$run/white_domains" > "$run/custom-domains" || return 1
    uncovered_domains "$run/custom-domains" "$run/gfw-domains" > "$run/dns-gfw-domains" &&
        cat "$run/black_domains" >> "$run/dns-gfw-domains" &&
        uncovered_domains "$run/custom-domains" "$run/chn-domains" > "$run/dns-chn-domains" &&
        cat "$run/white_domains" >> "$run/dns-chn-domains"
}

save_custom() {
    local draft=$1 pending=$data/custom.json.new
    draft_exists "$draft" || { error_state draft; return 1; }
    if ! "$jq" -es 'length == 1 and (.[0] | type == "object")' "$run/draft-$draft" >/dev/null ||
        ! "$jq" -ce -f "$root/custom.jq" "$run/draft-$draft" > "$pending"; then
        rm -f "$pending"
        error_state custom
        return 1
    fi
    if cmp -s "$pending" "$custom_file"; then
        rm -f "$pending" "$run/draft-$draft"
        echo '{"ok":true}'
        return 0
    fi
    changed=0
    if { [ "$enabled" = 0 ] || switch_runtime "$data/nodes/$active.json" "$mode" "$(rules_path)" "$udp" "$ports" "$resolver" "$china_dns" "$pending"; } &&
        mv -f "$pending" "$custom_file"; then
        rm -f "$run/draft-$draft" "$run/error"
        [ "$enabled" = 1 ] || activity_note '规则已保存，将在启用代理时生效'
        echo '{"ok":true}'
        return 0
    fi
    rm -f "$pending"
    rollback_runtime
}
