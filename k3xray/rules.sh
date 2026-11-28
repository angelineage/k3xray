rules_stage=$run/rules-stage-$$

fetch_rule() {
    curl -fLsS --connect-timeout 6 --max-time 18 --max-filesize 4194304 \
        --proto '=https' --proto-redir '=https' -o "$rules_stage/$1" -- "$base/$1?rules=$stamp" \
        2>"$run/rules.log" || {
        job_error=rules_fetch
        activity_note "下载 $1 失败：$(tail -1 "$run/rules.log")"
        return 1
    }
}

rule_manifest_entries() {
    "$jq" -ers '
        if length == 1 then .[0] else error("invalid rule manifest") end |
        [["gfwlist","gfwlist.gz"],["chnlist","chnlist.gz"],["chnroute","chnroute.txt"]][] as [$key,$file] |
        .[$key] | (.count | tonumber) as $count |
        if .name == $file and (.sha256 | type=="string" and test("^[a-f0-9]{64}$")) and
            ($count >= 1000 and $count <= 250000 and ($count | floor) == $count)
        then [$key,$file,.sha256,$count] | join(" ") else error("invalid rule entry: " + $key) end
    ' "$1"
}

rule_hash_matches() {
    local checksum
    [ -f "$1" ] || return 1
    checksum=$(sha256sum "$1") || return 1
    [ "${checksum%% *}" = "$2" ]
}

verify_rule() {
    case "$1" in
        gfwlist|chnlist) (
            set -o pipefail
            gzip -dc "$2" | awk -v count="$3" '
                length > 253 || !/^[a-z0-9][a-z0-9_.-]*[a-z0-9]$/ {bad=1}
                END {exit (bad || NR != count)}
            '
            ) ;;
        chnroute)
            awk -F '[./]' -v count="$3" '
                NF != 5 {bad=1; next}
                {for(i=1;i<=5;i++) if($i !~ /^[0-9]+$/) bad=1}
                {for(i=1;i<=4;i++) if($i>255) bad=1}
                $5<1 || $5>32 {bad=1}
                END {exit (bad || NR != count)}
            ' "$2"
            ;;
    esac
}

rule_verification_failed() {
    job_error=rules_verify
    activity_note "$1"
    return 1
}

download_rules() {
    local base stamp current incoming previous key file expected count path needs_update=0
    base=$(cat "$root/rules-url")
    case "$base" in https://?*) ;; *) job_error=rules_fetch; return 1;; esac
    stamp="$(date +%s)-$$"
    mkdir "$rules_stage" && printf '%s\n' downloading > "$run/rules-result" ||
        { job_error=storage; return 1; }
    activity_note '下载规则数据库清单'
    fetch_rule rules.json.js || return 1
    incoming=$(rule_manifest_entries "$rules_stage/rules.json.js") ||
        { rule_verification_failed '规则清单包含无效的文件名、校验值或条数'; return 1; }
    current=$(rules_path)
    previous=$(rule_manifest_entries "$current/rules.json.js" 2>/dev/null) || previous=
    while read -r key file expected count; do
        path=$current/$file
        if rule_hash_matches "$path" "$expected"; then
            if printf '%s\n' "$previous" | grep -Fxq "$key $file $expected $count"; then continue; fi
        else
            activity_note "下载并校验 $key"
            fetch_rule "$file" || return 1
            path=$rules_stage/$file
            rule_hash_matches "$path" "$expected" ||
                { rule_verification_failed "$key 的 SHA-256 与清单不符"; return 1; }
            needs_update=1
        fi
        verify_rule "$key" "$path" "$count" ||
            { rule_verification_failed "$key 的条数或格式与清单不符"; return 1; }
    done <<EOF
$incoming
EOF
    rules_payload_changed=$needs_update
    if [ "$needs_update" = 1 ] || [ "$previous" != "$incoming" ]; then
        activity_note '三项规则校验通过'
    else
        rules_result=current
        activity_note '三项规则均为最新'
    fi
}

finish_rule_update() {
    remove_rules "$rules_stage"
    if [ "$1" != 0 ]; then rules_result=failed; fi
    printf '%s\n' "${rules_result:-failed}" > "$run/rules-result.new" &&
        mv -f "$run/rules-result.new" "$run/rules-result"
}
