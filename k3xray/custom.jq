def clean_lines:
    split("\n") | map(sub("#.*$"; "") | gsub("^[[:space:]]+|[[:space:]]+$"; "") | select(length > 0));
def domains:
    clean_lines | map(ascii_downcase | rtrimstr(".") |
        if length <= 253 and test("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$") and test("[a-z]")
        then . else error("invalid domain") end) | unique;
def nets:
    clean_lines | map(
        if test("^[0-9]{1,3}(\\.[0-9]{1,3}){3}(/[0-9]{1,2})?$") then
            split("/") as $parts | ($parts[0] | split(".") | map(tonumber)) as $ip |
            ($parts[1] // "32" | tonumber) as $mask |
            if ($ip | all(. < 256)) and $mask <= 32 then
                [if $mask == 0 then "0.0.0.0/1", "128.0.0.0/1" else ($ip | map(tostring) | join(".")) + "/" + ($mask | tostring) end]
            else error("invalid CIDR") end
        else error("invalid IPv4") end) | (add // []) | unique;
{
    black_domains: (.black_domains | domains), white_domains: (.white_domains | domains),
    black_ips: (.black_ips | nets), white_ips: (.white_ips | nets)
} | if ([.[] | length] | add) <= 512 then . else error("too many rules") end
