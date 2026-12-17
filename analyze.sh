#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

usage() {
    cat <<'EOF'
用法：
  ./analyze.sh --log 日志文件 --top 数量 --out 输出目录
  ./analyze.sh --help

示例：
  ./analyze.sh --log data/logs/access.log --top 10 --out out
EOF
}

die() {
    printf '[错误] %s\n' "$*" >&2
    exit 1
}

bad_args() {
    printf '[参数错误] %s\n' "$*" >&2
    usage >&2
    exit 2
}

LOG=""
TOP=""
OUT=""

while (( $# > 0 )); do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        --log|--top|--out)
            (( $# >= 2 )) || bad_args "$1 缺少参数值"
            [[ -n "$2" && "$2" != --* ]] ||
                bad_args "$1 缺少参数值"
            case "$1" in
                --log) LOG=$2 ;;
                --top) TOP=$2 ;;
                --out) OUT=$2 ;;
            esac
            shift 2
            ;;
        *)
            bad_args "未知参数：$1"
            ;;
    esac
done

[[ -n "$LOG" && -n "$TOP" && -n "$OUT" ]] ||
    bad_args "必须提供 --log、--top 和 --out"

[[ "$TOP" =~ ^[1-9][0-9]{0,3}$ ]] ||
    bad_args "--top 必须是 1 到 9999 的整数"

[[ -f "$LOG" && -r "$LOG" ]] ||
    die "日志不存在或不可读取：$LOG"

for cmd in awk sort head mkdir mktemp cp date; do
    command -v "$cmd" >/dev/null 2>&1 ||
        die "缺少依赖：$cmd"
done

mkdir -p -- "$OUT"
work=$(mktemp -d "$OUT/.analyze.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
trap 'printf "[错误] 分析失败，第 %s 行\n" "$LINENO" >&2' ERR

# 先创建空文件，确保没有 5xx 等情况也能正常处理。
for name in totals urls statuses errors hourly errors5xx; do
    : > "$work/$name"
done

# 适用于标准 Nginx/Apache combined 访问日志。
if ! awk -v dir="$work" '
BEGIN {
    split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", names, " ")
    for (i = 1; i <= 12; i++) month[names[i]] = i
}
NF == 0 { next }
{
    split(substr($4, 2), t, /[\/:]/)

    if (NF < 10 || $9 !~ /^[1-5][0-9][0-9]$/ ||
        !(t[2] in month) ||
        t[1] !~ /^[0-9][0-9]$/ ||
        t[3] !~ /^[0-9][0-9][0-9][0-9]$/ ||
        t[4] !~ /^[0-9][0-9]$/) {
        printf "[错误] 第 %d 行不是支持的访问日志格式\n", NR > "/dev/stderr"
        failed = 1
        exit 1
    }

    total++
    if (!($1 in ips)) {
        ips[$1] = 1
        unique++
    }

    urls[$7]++
    statuses[$9]++

    hour = sprintf("%s-%02d-%s %s:00 %s",
                   t[3], month[t[2]], t[1], t[4],
                   substr($5, 1, length($5) - 1))
    hourly[hour]++

    if ($9 ~ /^5/) {
        errors[$9 SUBSEP $7]++
        print $0 >> (dir "/errors5xx")
    }
}
END {
    if (failed) exit 1

    printf "%d\t%d\n", total, unique > (dir "/totals")

    for (url in urls)
        printf "%s\t%d\n", url, urls[url] > (dir "/urls")

    for (code in statuses)
        printf "%s\t%d\n", code, statuses[code] > (dir "/statuses")

    for (key in errors) {
        split(key, parts, SUBSEP)
        printf "%s %s\t%d\n", parts[1], parts[2], errors[key] > (dir "/errors")
    }

    for (hour in hourly)
        printf "%s\t%d\n", hour, hourly[hour] > (dir "/hourly")
}' "$LOG"; then
    die "日志解析失败，未更新报告。"
fi

sort -t $'\t' -k2,2nr -k1,1 "$work/urls" -o "$work/urls"
head -n "$TOP" "$work/urls" > "$work/top"
sort -t $'\t' -k1,1 "$work/statuses" -o "$work/statuses"
sort -t $'\t' -k2,2nr -k1,1 "$work/errors" -o "$work/errors"
sort -t $'\t' -k1,1 "$work/hourly" -o "$work/hourly"

read -r total unique < "$work/totals"

table() {
    local title=$1
    local file=$2

    printf '\n## %s\n\n' "$title"
    printf '| 项目 | 请求数 |\n|---|---:|\n'

    if [[ -s "$file" ]]; then
        awk -F '\t' '{
            gsub(/\|/, "%7C", $1)
            printf "| %s | %s |\n", $1, $2
        }' "$file"
    else
        printf '| 无记录 | 0 |\n'
    fi
}

{
    printf '# 网站访问日志分析报告\n\n'
    printf '生成时间：%s\n\n' "$(date '+%F %T %z')"
    printf '数据来源：%s\n\n' "$LOG"
    printf '## 访问概况\n\n'
    printf '| 指标 | 数值 |\n|---|---:|\n'
    printf '| 总请求数 | %s |\n' "$total"
    printf '| 独立 IP 数 | %s |\n' "$unique"

    table "TOP $TOP URL" "$work/top"
    table "状态码分布" "$work/statuses"
    table "5xx 明细：状态码与 URL" "$work/errors"
    table "按日期和小时统计的请求趋势" "$work/hourly"

    printf '\n5xx 原始记录保存在同目录的 errors5xx.log。\n'
    printf '\n小时按日志中记录的时区统计，未转换时区。\n'
} > "$work/report.md"

# CSV 使用统一结构，后续也方便写入数据库。
{
    printf 'section,key,value\n'
    printf 'overview,total_requests,%s\n' "$total"
    printf 'overview,unique_ips,%s\n' "$unique"

    for section in top statuses errors hourly; do
        awk -F '\t' -v section="$section" '{
            key = $1
            gsub(/"/, "\"\"", key)
            printf "%s,\"%s\",%s\n", section, key, $2
        }' "$work/$section"
    done
} > "$work/summary.csv"

cp -- "$work/report.md" "$OUT/report.md"
cp -- "$work/summary.csv" "$OUT/summary.csv"
cp -- "$work/errors5xx" "$OUT/errors5xx.log"

printf '分析完成：总请求 %s，独立 IP %s\n' "$total" "$unique"
printf '报告目录：%s\n' "$OUT"