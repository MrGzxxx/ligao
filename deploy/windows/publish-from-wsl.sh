#!/usr/bin/env bash
# 从 WSL 把官网发布到 Windows ECS（47.95.29.72）的 IIS 站点
# 用法: bash deploy/windows/publish-from-wsl.sh
set -euo pipefail

HOST="${HOST:-47.95.29.72}"
USER_NAME="${USER_NAME:-Administrator}"
KEY="${KEY:-$HOME/.ssh/ligaomenye_ecs}"
DEST='C:\inetpub\ligaomenye'
SRC="$(cd "$(dirname "$0")/../.." && pwd)"

SSH=(ssh -i "$KEY" -o StrictHostKeyChecking=accept-new -o ConnectTimeout=15 "$USER_NAME@$HOST")

echo "==> 1/3 打包并上传（$(du -sh --exclude=.git "$SRC" | cut -f1)）"
tar -czf - --exclude=.git --exclude=deploy --exclude=__pycache__ -C "$SRC" . \
  | "${SSH[@]}" "tar.exe -xzf - -C '$DEST'"

echo "==> 2/3 回收应用池"
"${SSH[@]}" "if (Get-Module -ListAvailable WebAdministration) { Import-Module WebAdministration; Restart-WebAppPool ligaomenye }" || true

echo "==> 3/3 抽查"
"${SSH[@]}" "Get-ChildItem '$DEST' -Name | Select-Object -First 12"
printf '\n本地抽查: '; curl -s -o /dev/null -w '%{http_code}\n' --max-time 10 "http://$HOST:8080/index.html" || true
