#!/bin/sh
umask 077
export PATH=/koolshare/bin:/sbin:/usr/sbin:/bin:/usr/bin
run=/tmp/k3xray
state=$run/stability.state
lock=$run/stability.lock
host=www.gstatic.com

# A single TLS connection via the active node. A fresh TLS connection cannot pass.
started=0
replies=0
publish() {
    printf '%s %s %s %s\n' "$1" "$started" "$replies" "$(date +%s)" > "$state.new" &&
        mv -f "$state.new" "$state"
}

report() {
    local phase=idle start=0 count=0 stamp=0
    if [ -s "$state" ]; then read -r phase start count stamp < "$state"; fi
    case "$phase" in connecting|traffic|idle-wait)
        if (flock -n 8) 8>"$lock"; then
            read -r phase start count stamp < "$state"
            case "$phase" in connecting|traffic|idle-wait) phase=interrupted;; esac
        fi ;;
    esac
    printf '{"ok":true,"phase":"%s","start":%s,"replies":%s,"stamp":%s}\n' "$phase" "$start" "$count" "$stamp"
}

worker() {
    local dir=$run/stability-$$ client original phase attempt target
    started=$(date +%s)
    original=$(cat "$run/pid" 2>/dev/null) || { publish off; return 1; }
    mkdir "$dir" || { publish failed; return 1; }
    mknod "$dir/input" p || { rmdir "$dir"; publish failed; return 1; }
    exec 6<>"$dir/input"
    openssl s_client -quiet -proxy 127.0.0.1:10085 -connect "$host:443" -servername "$host" \
        -verify_hostname "$host" -verify_return_error -CAfile /etc/ssl/certs/ca-certificates.crt \
        <"$dir/input" >"$dir/output" 2>/dev/null 6>&- 8>&- &
    client=$!
    trap 'kill "$client" 2>/dev/null; wait "$client" 2>/dev/null; rm -f "$dir/input" "$dir/output"; rmdir "$dir"' EXIT
    trap 'exit 1' HUP INT TERM
    for target in 1 2 3 4 5 6 7 8; do
        case "$target" in
            1) phase=connecting ;;
            8) phase=idle-wait; publish "$phase"; sleep 30 ;;
            *) phase=traffic; publish "$phase"; sleep 5 ;;
        esac
        if [ "$original" != "$(cat "$run/pid" 2>/dev/null)" ]; then publish core-changed; return 1; fi
        printf 'GET /generate_204 HTTP/1.1\r\nHost: %s\r\nConnection: keep-alive\r\n\r\n' "$host" >&6
        for attempt in 1 2 3 4 5 6 7 8 9 10 11 12; do
            replies=$(grep -c '^HTTP/1\.[01] 204' "$dir/output")
            [ "$replies" -ge "$target" ] && break
            kill -0 "$client" 2>/dev/null || break
            sleep 1
        done
        if [ "$original" != "$(cat "$run/pid" 2>/dev/null)" ]; then publish core-changed; return 1; fi
        if [ "$replies" -lt "$target" ]; then
            case "$phase" in connecting) publish connect-failed;; traffic) publish traffic-failed;; idle-wait) publish idle-failed;; esac
            return 1
        fi
    done
    publish passed
}

case "$1" in
    stability-status) report ;;
    stability-start)
        mkdir -p "$run" || exit 1
        exec 8>"$lock" || exit 1
        if flock -n 8; then
            if [ -s "$run/pid" ]; then
                started=$(date +%s)
                publish connecting || exit 1
                nohup "$0" worker </dev/null >/dev/null 2>&1 &
            else publish off; fi
        fi
        exec 8>&-
        report ;;
    worker) worker ;;
    *) exit 1 ;;
esac
