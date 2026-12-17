#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
    -h|--help)
        echo "用法：bash scripts/generate_sample.sh"
        echo "生成固定的 10 万行模拟访问日志，已有文件时跳过。"
        exit 0
        ;;
esac

if (( $# != 0 )); then
    echo "用法：bash scripts/generate_sample.sh" >&2
    exit 2
fi

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
mkdir -p data/logs

target=data/logs/access.log

if [[ -e "$target" ]]; then
    echo "$target 已存在，跳过"
    exit 0
fi

tmp=$(mktemp data/logs/sample.XXXXXX)
trap 'rm -f -- "$tmp"' EXIT
trap 'echo "[错误] 样例日志生成失败" >&2' ERR

awk 'BEGIN {
    for (i = 0; i < 100000; i++) {
        ip = sprintf("192.0.2.%d", i % 200 + 1)
        day = int(i / 14400) + 1
        hour = int(i / 600) % 24
        url = sprintf("/page/%02d", i % 20 + 1)

        r = i % 100
        if (r < 80) status = 200
        else if (r < 90) status = 404
        else if (r < 95) status = 500
        else status = 503

        printf "%s - - [%02d/Dec/2026:%02d:00:00 +0800] \"GET %s HTTP/1.1\" %d 1024 \"-\" \"logops-sample\"\n",
               ip, day, hour, url, status
    }
}' > "$tmp"

mv -- "$tmp" "$target"
echo "已生成 100000 行模拟日志：$target"