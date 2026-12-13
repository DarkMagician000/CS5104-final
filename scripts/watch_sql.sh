#!/usr/bin/env bash
set -euo pipefail

usage() {
    printf 'Usage: bash scripts/watch_sql.sh on|off <tayninh|hcm|cantho|dongnai> [--all]\n' >&2
    exit 2
}

[[ $# -ge 2 && $# -le 3 ]] || usage
action=$1
site=$2
show_all=0
if [[ $# -eq 3 ]]; then
    [[ $3 == --all ]] || usage
    show_all=1
fi

case "$action" in
    on|off) ;;
    *) usage ;;
esac

case "$site" in
    tayninh|hcm|cantho|dongnai) ;;
    *) printf 'SITE must be tayninh, hcm, cantho or dongnai\n' >&2; exit 2 ;;
esac

container="final_${site}"

if ! docker container inspect "$container" >/dev/null 2>&1; then
    printf '%s unavailable locally; run on the machine hosting %s\n' "$container" "$site" >&2
    exit 1
fi

is_running() {
    [[ $(docker inspect -f '{{.State.Running}}' "$container" 2>/dev/null || true) == true ]]
}

reset_logging() {
    docker exec "$container" psql -U postgres -d hospital -X -q \
        -c "ALTER SYSTEM RESET log_statement;" \
        -c "ALTER SYSTEM RESET log_line_prefix;" \
        -c "SELECT pg_reload_conf();" >/dev/null
}

if [[ $action == off ]]; then
    if ! is_running; then
        printf '%s is not running; start it first before resetting SQL logging.\n' "$container" >&2
        exit 1
    fi
    reset_logging
    printf 'Đã tắt log SQL trên %s (%s).\n' "$site" "$container"
    exit 0
fi

if ! is_running; then
    printf '%s is not running; run make up or make site-up SITE=%s first.\n' "$container" "$site" >&2
    exit 1
fi

cleaned=0
log_pid=""
awk_pid=""
tmpdir=""

cleanup() {
    [[ $cleaned -eq 0 ]] || return 0
    cleaned=1
    trap - EXIT INT TERM
    [[ -z $log_pid ]] || { disown "$log_pid" 2>/dev/null || true; kill "$log_pid" 2>/dev/null || true; }
    [[ -z $awk_pid ]] || { disown "$awk_pid" 2>/dev/null || true; kill "$awk_pid" 2>/dev/null || true; }
    [[ -z $tmpdir ]] || rm -rf "$tmpdir"
    if is_running; then
        reset_logging 2>/dev/null || true
        printf '\nĐã tắt log SQL trên %s (%s).\n' "$site" "$container" >&2
    else
        printf '\nCảnh báo: %s đang dừng; chạy make watch-sql-off SITE=%s sau khi bật lại.\n' "$container" "$site" >&2
    fi
}
trap cleanup EXIT
trap 'cleanup; exit 0' INT
trap 'cleanup; exit 0' TERM

docker exec "$container" psql -U postgres -d hospital -X -q \
    -c "ALTER SYSTEM SET log_line_prefix = '%m %h [%a] ';" \
    -c "ALTER SYSTEM SET log_statement = 'all';" \
    -c "SELECT pg_reload_conf();" >/dev/null

if [[ $show_all -eq 1 ]]; then
    printf 'Đang theo dõi mọi câu SQL trên %s (%s). Nhấn Ctrl+C để dừng và tắt log.\n' "$site" "$container" >&2
    docker logs -f --tail 0 "$container" 2>&1 &
    log_pid=$!
    wait "$log_pid" 2>/dev/null || true
else
    printf 'Đang theo dõi SQL đến %s (%s) (đã ẩn nhịp poll của dashboard). Nhấn Ctrl+C để dừng và tắt log.\n' "$site" "$container" >&2
    tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/cs5104_watch.XXXXXX")
    fifo="$tmpdir/log.fifo"
    mkfifo "$fifo"
    docker logs -f --tail 0 "$container" >"$fifo" 2>&1 &
    log_pid=$!
    awk '
        /^[0-9]{4}-[0-9]{2}-[0-9]{2} / {
            skip = ($0 ~ /\[cs5104-dashboard\]/)
        }
        !skip { print; fflush() }
    ' <"$fifo" &
    awk_pid=$!
    wait "$log_pid" "$awk_pid" 2>/dev/null || true
fi
