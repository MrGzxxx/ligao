#!/usr/bin/env bash
# 服务器端发布脚本：拉最新代码 → 同步到 web 目录 → 重载 nginx
# 用法: sudo bash /srv/ligaomenye-repo/deploy/publish.sh
set -euo pipefail

SRC=/srv/ligaomenye-repo
WEB=/var/www/ligaomenye

if command -v id >/dev/null && id www-data >/dev/null 2>&1; then WEBUSER=www-data; else WEBUSER=nginx; fi

echo "==> git pull ($SRC)"
git -C "$SRC" pull --ff-only

echo "==> 同步到 $WEB"
rsync -a --delete --exclude '.git/' --exclude 'deploy/' "$SRC/" "$WEB"/
chown -R "$WEBUSER:$WEBUSER" "$WEB"

echo "==> nginx 校验并重载"
nginx -t && systemctl reload nginx

echo "==> 完成 $(date '+%F %T')  当前 HEAD: $(git -C "$SRC" log -1 --format='%h %s')"
