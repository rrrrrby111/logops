#!/usr/bin/env bash
set -Eeuo pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

case "${1:-}" in
    -h|--help)
        echo "用法：bash scripts/daily_report.sh"
        echo "分析日志、保存数据库快照，并按执行日期归档报告。"
        exit 0
        ;;
esac

if (( $# != 0 )); then
    echo "用法：bash scripts/daily_report.sh" >&2
    exit 2
fi

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
mkdir -p out

fail() {
    local code=$?
    trap - ERR
    printf '[%s] [告警] 每日报告生成失败，退出码：%s\n' \
        "$(date '+%F %T %z')" "$code" >> out/alert.log
    echo "[错误] 每日报告生成失败，请检查任务输出和 out/alert.log" >&2
    exit "$code"
}
trap fail ERR

command -v flock >/dev/null

# 防止两个每日报告任务同时运行。
exec 9>out/.daily-report.lock
if ! flock -n 9; then
    echo "已有报告任务运行，本次跳过"
    exit 0
fi

if [[ ! -r .env ]]; then
    echo "[错误] 缺少 .env，请先初始化。" >&2
    exit 1
fi

# shellcheck source=/dev/null
source .env

: "${LOG_FILE:?缺少 LOG_FILE}"
: "${TOP_N:?缺少 TOP_N}"

report_date=$(date +%F)

bash analyze.sh --log "$LOG_FILE" --top "$TOP_N" --out out
bash scripts/import_report.sh --date "$report_date"

archive="out/history/$report_date"
mkdir -p -- "$archive"

for file in report.md summary.csv errors5xx.log; do
    cp -- "out/$file" "$archive/$file"
done

printf '[%s] 每日报告完成，归档目录：%s\n' \
    "$(date '+%F %T %z')" "$archive"