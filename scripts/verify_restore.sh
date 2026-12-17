#!/usr/bin/env bash
set -euo pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

usage() {
    echo "用法：bash scripts/verify_restore.sh backups/备份文件.dump"
    echo "恢复到临时数据库，并与当前数据库的全部指标对比。"
    echo "验证期间请暂停手动入库，避免数据变化影响对比。"
}

case "${1:-}" in
    -h|--help)
        usage
        exit 0
        ;;
esac

if (( $# != 1 )); then
    usage >&2
    exit 2
fi

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
backup=$1

if [[ ! -r "$backup" || ! -s "$backup" ]]; then
    echo "[错误] 备份不存在、不可读取或为空：$backup" >&2
    exit 1
fi

if [[ -f "$backup.sha256" ]]; then
    sha256sum -c "$backup.sha256"
fi

test_db="logops_restore_$(date '+%Y%m%d%H%M%S')_$$"
created=0

cleanup() {
    if (( created == 1 )); then
        if docker compose exec -T db sh -c \
            'exec dropdb -U "$POSTGRES_USER" -- "$1"' sh "$test_db"; then
            echo "已删除临时数据库：$test_db"
        else
            echo "[错误] 临时数据库清理失败：$test_db" >&2
            return 1
        fi
    fi
}

trap cleanup EXIT
trap 'echo "[错误] 恢复验证失败" >&2' ERR

fingerprint() {
    docker compose exec -T db sh -c '
        exec psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" \
            -d "${1:-$POSTGRES_DB}" \
            -c "COPY (
                SELECT report_date, section, metric_key, metric_value
                FROM daily_metrics
                ORDER BY report_date, section, metric_key
            ) TO STDOUT WITH CSV"
    ' sh "$1" | sha256sum | awk '{print $1}'
}

original_hash=$(fingerprint "")

docker compose exec -T db sh -c \
    'exec createdb -U "$POSTGRES_USER" -- "$1"' sh "$test_db"
created=1

docker compose exec -T db sh -c '
    exec pg_restore -U "$POSTGRES_USER" -d "$1" \
        --exit-on-error --single-transaction --no-owner --no-acl
' sh "$test_db" < "$backup"

restored_hash=$(fingerprint "$test_db")

docker compose exec -T db sh -c '
    exec psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$1" \
        -c "SELECT report_date, COUNT(*) AS metric_count
            FROM daily_metrics GROUP BY report_date ORDER BY report_date"
' sh "$test_db"

if [[ "$original_hash" != "$restored_hash" ]]; then
    echo "[错误] 恢复结果与当前数据库不一致。" >&2
    echo "请检查备份后是否又修改过统计数据。" >&2
    exit 1
fi

echo "恢复验证通过：全部指标与当前数据库一致。"