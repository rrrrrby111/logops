#!/usr/bin/env bash
set -euo pipefail

usage() {
    echo "用法：bash scripts/import_report.sh [--date YYYY-MM-DD] [--csv 文件]"
    echo "默认导入 out/summary.csv，按执行日期保存统计快照。"
}

bad_args() {
    usage >&2
    exit 2
}

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

REPORT_DATE=$(date +%F)
CSV=out/summary.csv

while (( $# > 0 )); do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        --date|--csv)
            (( $# >= 2 )) || bad_args
            [[ -n "$2" && "$2" != --* ]] || bad_args
            case "$1" in
                --date) REPORT_DATE=$2 ;;
                --csv) CSV=$2 ;;
            esac
            shift 2
            ;;
        *)
            bad_args
            ;;
    esac
done

[[ "$REPORT_DATE" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] ||
    bad_args

if ! normalized=$(date -d "$REPORT_DATE" +%F 2>/dev/null); then
    bad_args
fi
[[ "$normalized" == "$REPORT_DATE" ]] || bad_args

if [[ ! -f "$CSV" || ! -r "$CSV" || ! -s "$CSV" ]]; then
    echo "[错误] CSV 不存在、不可读取或为空：$CSV" >&2
    exit 1
fi

IFS= read -r header < "$CSV"
if [[ "$header" != "section,key,value" ]]; then
    echo "[错误] CSV 表头不正确，请检查格式和 LF 换行。" >&2
    exit 1
fi

trap 'echo "[错误] 报告入库失败" >&2' ERR

# 将 CSV 作为数据文件传入容器，不拼接成 SQL。
remote=$(docker compose exec -T db mktemp /tmp/logops-import.XXXXXXXX)

if [[ ! "$remote" =~ ^/tmp/logops-import\.[A-Za-z0-9]+$ ]]; then
    echo "[错误] 无法创建数据库临时文件。" >&2
    exit 1
fi

cleanup() {
    docker compose exec -T db rm -f -- "$remote" >/dev/null 2>&1 || true
}
trap cleanup EXIT

docker compose exec -T db sh -c 'cat > "$1"' sh "$remote" < "$CSV"

# 在一个事务中替换当天的统计快照，失败时自动回滚。
docker compose exec -T db sh -c \
    'exec psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -v report_date="$1"' \
    sh "$REPORT_DATE" <<SQL
BEGIN;

CREATE TEMP TABLE incoming_metrics (
    section TEXT NOT NULL,
    metric_key TEXT NOT NULL,
    metric_value BIGINT NOT NULL CHECK (metric_value >= 0),
    PRIMARY KEY (section, metric_key)
);

\copy incoming_metrics FROM '$remote' WITH (FORMAT csv, HEADER true)

DELETE FROM daily_metrics
WHERE report_date = :'report_date'::date;

INSERT INTO daily_metrics
    (report_date, section, metric_key, metric_value)
SELECT :'report_date'::date, section, metric_key, metric_value
FROM incoming_metrics;

COMMIT;
SQL

printf '入库完成，统计快照日期：%s\n' "$REPORT_DATE"