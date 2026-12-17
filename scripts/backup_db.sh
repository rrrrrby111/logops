#!/usr/bin/env bash
set -euo pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

case "${1:-}" in
    -h|--help)
        echo "用法：bash scripts/backup_db.sh"
        echo "备份当前项目数据库，输出到 backups 目录。"
        exit 0
        ;;
esac

if (( $# != 0 )); then
    echo "用法：bash scripts/backup_db.sh" >&2
    exit 2
fi

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
mkdir -p backups

# 备份文件仅允许当前用户读取。
umask 077

tmp=$(mktemp backups/.db-backup.XXXXXXXX)
trap 'rm -f -- "$tmp"' EXIT
trap 'echo "[错误] 数据库备份失败" >&2' ERR

docker compose exec -T db sh -c \
    'exec pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --format=custom --no-owner --no-acl' \
    > "$tmp"

if [[ ! -s "$tmp" ]]; then
    echo "[错误] 备份文件为空。" >&2
    exit 1
fi

# 检查备份目录能否被 pg_restore 解析。
docker compose exec -T db pg_restore --list < "$tmp" > /dev/null

suffix=${tmp##*.}
backup="backups/logops-$(date '+%F_%H%M%S')-${suffix}.dump"

mv -- "$tmp" "$backup"
sha256sum "$backup" > "$backup.sha256"

printf '备份完成：%s\n' "$backup"
printf '校验文件：%s.sha256\n' "$backup"