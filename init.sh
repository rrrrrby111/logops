#!/usr/bin/env bash
set -euo pipefail

log() {
    printf '[%s] %s\n' "$(date '+%F %T')" "$*"
}

die() {
    printf '[错误] %s\n' "$*" >&2
    exit 1
}

usage() {
    printf '用法：%s [--help]\n' "${0##*/}"
    printf '检查依赖、创建目录并生成本机配置。\n'
}

case "${1:-}" in
    -h|--help)
        usage
        exit 0
        ;;
    "")
        ;;
    *)
        usage >&2
        exit 2
        ;;
esac

if (( $# > 0 )); then
    usage >&2
    exit 2
fi

trap 'printf "[错误] 初始化失败，位置：第 %s 行\n" "$LINENO" >&2' ERR

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"

for cmd in bash docker awk sed grep od tr mktemp mv mkdir; do
    command -v "$cmd" >/dev/null 2>&1 ||
        die "缺少依赖：$cmd，请先安装。"
done

docker compose version >/dev/null 2>&1 ||
    die "缺少 Docker Compose v2 或无法执行。"

docker info >/dev/null 2>&1 ||
    die "无法连接 Docker，请检查服务状态和当前用户权限。"

for dir in data/logs out conf scripts web db backups; do
    if [[ -d "$dir" ]]; then
        log "$dir 已存在，跳过"
    else
        mkdir -p -- "$dir"
        log "已创建目录：$dir"
    fi
done

if [[ -e .env ]]; then
    [[ -f .env && -r .env ]] ||
        die ".env 不是可读取的普通文件。"
    log ".env 已存在，跳过"
else
    [[ -f .env.example ]] || die "缺少 .env.example 模板。"

    grep -qx 'POSTGRES_PASSWORD=CHANGE_ME' .env.example ||
        die "模板中的密码占位符缺失或换行不是 LF。"

    password=$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')
    [[ ${#password} -eq 48 ]] || die "随机密码生成失败。"

    tmp=$(mktemp .env.tmp.XXXXXX)
    trap 'rm -f -- "$tmp"' EXIT

    awk -v password="$password" '
        /^POSTGRES_PASSWORD=/ {
            print "POSTGRES_PASSWORD=" password
            next
        }
        { print }
    ' .env.example > "$tmp"

    mv -- "$tmp" .env
    trap - EXIT
    unset password

    log ".env 已生成，已写入随机密码，文件权限为 600"
fi

log "初始化完成"