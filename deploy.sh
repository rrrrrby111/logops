#!/usr/bin/env bash
set -Eeuo pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

usage() {
    echo "用法：./deploy.sh [--help]"
    echo "初始化、构建、启动、等待健康、分析日志、巡检并入库。"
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

log() {
    printf '[%s] %s\n' "$(date '+%F %T %z')" "$*"
}

previous_image=""
previous_db=""
changed=0

rollback() {
    local code=$?
    trap - ERR
    set +e

    log "部署失败，退出码：$code"

    if (( changed == 1 )); then
        if [[ -n "$previous_image" ]]; then
            log "尝试恢复部署前的 Web 镜像"
            if docker image tag "$previous_image" logops-web:1.0 &&
                docker compose up -d --no-build --wait --wait-timeout 120; then
                log "已恢复原 Web 镜像并通过健康检查"
            else
                log "自动恢复未完成，请检查容器日志"
            fi
        else
            log "首次部署失败，移除本次创建的 Web 容器"
            docker compose rm -s -f web

            if [[ -z "$previous_db" ]]; then
                docker compose rm -s -f db
            fi
        fi
    fi

    log "保留数据库数据卷、访问日志、报告和告警记录"
    exit "$code"
}

trap rollback ERR

for file in init.sh analyze.sh check.sh scripts/import_report.sh; do
    if [[ ! -r "$file" ]]; then
        echo "[错误] 缺少必要脚本：$file" >&2
        exit 1
    fi
done

bash init.sh

# shellcheck source=/dev/null
source .env

: "${WEB_PORT:?缺少 WEB_PORT}"
: "${LOG_FILE:?缺少 LOG_FILE}"
: "${TOP_N:?缺少 TOP_N}"

docker compose config -q

# 不自动用模拟日志替换缺失的实际输入。
if [[ ! -f "$LOG_FILE" || ! -r "$LOG_FILE" ]]; then
    echo "[错误] 日志不可读取：$LOG_FILE" >&2
    echo "课程演示可先执行：bash scripts/generate_sample.sh" >&2
    exit 1
fi

old_web=$(docker compose ps -a -q web)
previous_db=$(docker compose ps -a -q db)

if [[ -n "$old_web" ]]; then
    previous_image=$(docker inspect --format '{{.Image}}' "$old_web")
fi

log "开始构建 Web 镜像"
docker compose build web

# 从启动阶段开始，失败时执行服务回滚。
changed=1

log "启动容器并等待健康状态"
docker compose up -d --no-build --wait --wait-timeout 120

log "生成访问分析报告"
bash analyze.sh --log "$LOG_FILE" --top "$TOP_N" --out out

log "检查运行状态"
bash check.sh

log "保存数据库统计快照"
bash scripts/import_report.sh

trap - ERR

log "部署完成"
printf '服务器本机访问：http://127.0.0.1:%s\n' "$WEB_PORT"
printf '外部访问：http://服务器公网IP:%s\n' "$WEB_PORT"