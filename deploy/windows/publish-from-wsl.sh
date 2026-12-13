#!/usr/bin/env bash
# 从 WSL 发布官网到 Windows ECS（2012 R2 没有 tar.exe，所以走 zip + scp + 远端解压）
# 用法: bash deploy/windows/publish-from-wsl.sh
set -euo pipefail

HOST="${HOST:-47.95.29.72}"
USER_NAME="${USER_NAME:-Administrator}"
KEY="${KEY:-$HOME/.ssh/ligaomenye_ecs}"
SRC="$(cd "$(dirname "$0")/../.." && pwd)"
ZIP="${ZIP:-/tmp/ligaomenye-site.zip}"
SSHOPT=(-i "$KEY" -o StrictHostKeyChecking=accept-new -o ConnectTimeout=20)

echo "==> 0/4 刷新 sitemap lastmod（按 git 提交日期）"
python3 "$SRC/deploy/make_sitemap.py" || echo "    跳过 sitemap 刷新"

echo "==> 1/4 打包 $SRC"
python3 - "$SRC" "$ZIP" <<'PY'
import sys, zipfile, pathlib
src, zp = pathlib.Path(sys.argv[1]), sys.argv[2]
skip = {'.git', 'deploy', 'tools', '__pycache__'}
n = 0
with zipfile.ZipFile(zp, 'w', zipfile.ZIP_DEFLATED) as out:
    for p in src.rglob('*'):
        rel = p.relative_to(src)
        if p.is_dir() or (set(rel.parts[:1]) & skip) or p.name == 'i.ps1':
            continue
        out.write(p, rel.as_posix()); n += 1
print(f"    {n} files, {pathlib.Path(zp).stat().st_size/1048576:.1f} MB")
PY

echo "==> 2/4 上传到 C:/install/site.zip"
scp "${SSHOPT[@]}" "$ZIP" "$USER_NAME@$HOST:C:/install/site.zip" >/dev/null

echo "==> 3/4 远端解压 + 回收应用池 + 自检"
ssh "${SSHOPT[@]}" "$USER_NAME@$HOST" 'powershell -ExecutionPolicy Bypass -File C:\install\3-publish.ps1' 2>/dev/null \
  | iconv -f GBK -t UTF-8 2>/dev/null \
  || ssh "${SSHOPT[@]}" "$USER_NAME@$HOST" 'powershell -ExecutionPolicy Bypass -File C:\install\3-publish.ps1'

echo "==> 4/4 从本机抽查（需安全组放行 8080）"
for p in / /rapid-door.html; do
  printf '    %-20s ' "$p"
  curl -s -o /dev/null -w '%{http_code}\n' --max-time 10 "http://$HOST:8080$p" || true
done
