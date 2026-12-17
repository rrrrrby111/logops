#!/usr/bin/env bash
set -euo pipefail

# cron 的环境较简洁，显式补齐常用命令路径。
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

usage() {
    echo "用法：./check.sh [--help]"
    echo "检查磁盘、内存、容器及网页健康状态。"
    echo "正常退出 0，异常告警退出 1，参数错误退出 2。"
}

case "${1:-}" in
    -h|--help)
        usage
        exit 0
        ;;
esac

if (( $# != 0 )); then
    usage >&2
    exit 2
fi

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
mkdir -p out

ALERT_LOG="$PWD/out/alert.log"
rc=0

log() {
    printf '[%s] %s\n' "$(date '+%F %T %z')" "$*"
}

alert() {
    local message
    message=$(printf '[%s] [告警] %s' "$(date '+%F %T %z')" "$*")
    printf '%s\n' "$message" >> "$ALERT_LOG"
    printf '%s\n' "$message" >&2
    rc=1
}

for cmd in docker df free awk curl; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        alert "缺少依赖：$cmd"
    fi
done
(( rc == 0 )) || exit 1

if [[ ! -f .env || ! -r .env ]]; then
    alert "缺少可读取的 .env，请先运行 init.sh"
    exit 1
fi

# .env 由本项目初始化脚本生成。
# shellcheck source=/dev/null
source .env

for name in DISK_THRESHOLD MEM_THRESHOLD; do
    value=${!name:-}
    if [[ ! "$value" =~ ^(100|[1-9]?[0-9])$ ]]; then
        alert "$name 必须是 0 到 100 的整数"
    fi
done

if [[ ! "${WEB_PORT:-}" =~ ^[1-9][0-9]{0,4}$ ]]; then
    alert "WEB_PORT 格式不正确"
elif (( WEB_PORT > 65535 )); then
    alert "WEB_PORT 超出有效范围"
fi

(( rc == 0 )) || exit 1

if disk=$(df -P / | awk 'NR == 2 {
    gsub(/%/, "", $5)
    print $5
}'); then
    if [[ ! "$disk" =~ ^[0-9]+$ ]]; then
        alert "无法解析磁盘使用率"
    elif (( disk > DISK_THRESHOLD )); then
        alert "磁盘使用率 ${disk}%，超过阈值 ${DISK_THRESHOLD}%"
    else
        log "磁盘正常：${disk}%"
    fi
else
    alert "获取磁盘使用率失败"
fi

# 使用 total - available，避免把可回收缓存全部算成已用内存。
if memory=$(free -b | awk '/^Mem:/ && $2 > 0 {
    printf "%.2f", ($2 - $7) / $2 * 100
}'); then
    if [[ ! "$memory" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
        alert "无法解析内存使用率"
    elif awk -v used="$memory" -v limit="$MEM_THRESHOLD" \
        'BEGIN { exit !(used > limit) }'; then
        alert "内存使用率 ${memory}%，超过阈值 ${MEM_THRESHOLD}%"
    else
        log "内存正常：${memory}%"
    fi
else
    alert "获取内存使用率失败"
fi

if ! docker info >/dev/null 2>&1; then
    alert "无法连接 Docker 服务"
else
    for service in web db; do
        if ! id=$(docker compose ps -a -q "$service"); then
            alert "无法查询容器：$service"
            continue
        fi

        if [[ -z "$id" ]]; then
            alert "容器不存在：$service"
            continue
        fi

        if ! state=$(docker inspect --format \
            '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' \
            "$id"); then
            alert "无法读取容器状态：$service"
            continue
        fi

        if [[ "$state" == "running healthy" ]]; then
            log "容器正常：$service，$state"
        else
            alert "容器异常：$service，$state"
        fi
    done
fi

if curl -fsS --connect-timeout 3 --max-time 5 \
    --output /dev/null "http://127.0.0.1:${WEB_PORT}/health"; then
    log "网页端口及健康接口正常：${WEB_PORT}"
else
    alert "网页端口或健康接口不可用：${WEB_PORT}"
fi

if (( rc == 0 )); then
    log "巡检通过"
else
    log "巡检发现异常，详情：$ALERT_LOG"
fi

exit "$rc"