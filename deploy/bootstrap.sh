#!/usr/bin/env bash
# 立高官网 ECS 初始化脚本（Ubuntu 22.04/24.04 或 Alibaba Cloud Linux 3，root 执行）
# 用法: sudo bash bootstrap.sh [端口]    默认 8080（备案未下来时用非 80 端口验证）
set -euo pipefail

PORT="${1:-8080}"
REPO="${REPO:-https://github.com/MrGzxxx/ligao.git}"
SRC=/srv/ligaomenye-repo
WEB=/var/www/ligaomenye
CONF_DIR=/etc/nginx/conf.d

echo "==> 1/6 安装依赖"
if command -v apt-get >/dev/null 2>&1; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -y
  apt-get install -y nginx git rsync certbot python3-certbot-nginx curl
  WEBUSER=www-data
elif command -v dnf >/dev/null 2>&1; then
  dnf install -y nginx git rsync certbot python3-certbot-nginx curl
  WEBUSER=nginx
else
  echo "不支持的系统，请手动装 nginx/git/rsync/certbot"; exit 1
fi

echo "==> 2/6 拉取站点仓库到 $SRC"
mkdir -p /srv
if [ -d "$SRC/.git" ]; then
  git -C "$SRC" pull --ff-only
else
  git clone --depth 1 "$REPO" "$SRC"
fi
test -f "$SRC/index.html" || { echo "仓库里没找到 index.html，检查 REPO 地址"; exit 1; }

echo "==> 3/6 发布到 $WEB"
mkdir -p "$WEB"
rsync -a --delete --exclude '.git/' "$SRC/" "$WEB"/
chown -R "$WEBUSER:$WEBUSER" "$WEB"

echo "==> 4/6 写 nginx 站点（先只开 ${PORT} 端口做验证）"
cat > "$CONF_DIR/ligaomenye-test.conf" <<EOF
server {
    listen ${PORT} default_server;
    listen [::]:${PORT} default_server;
    server_name _;
    root ${WEB};
    index index.html;

    access_log /var/log/nginx/ligaomenye.access.log;
    error_log  /var/log/nginx/ligaomenye.error.log;
    charset utf-8;

    gzip on;
    gzip_types text/css application/javascript application/json image/svg+xml text/plain text/xml application/xml;
    gzip_min_length 1024;

    add_header X-Content-Type-Options nosniff always;
    add_header X-Frame-Options SAMEORIGIN always;
    add_header Referrer-Policy strict-origin-when-cross-origin always;

    location / { try_files \$uri \$uri/ \$uri.html =404; }
    location ~* \.(?:jpg|jpeg|png|gif|webp|svg|ico|css|js|woff2?)$ {
        expires 30d; add_header Cache-Control "public, max-age=2592000";
        access_log off;
    }
    location = /sitemap.xml { expires 1h; }
    location ~* \.(?:html|xml|txt)$ { expires -1; add_header Cache-Control "no-cache"; }

    # 巡检探针。确认无误后把这一行删掉或改路径
    location = /__deploy_check { default_type text/plain; return 200 "ok\\n"; }
}
EOF

echo "==> 5/6 自检"
nginx -t
systemctl enable nginx
systemctl restart nginx

echo "==> 6/6 完成"
IP="$(curl -s --max-time 5 https://api.ipify.org || echo '<公网IP>')"
cat <<EOF

站点已在 http://${IP}:${PORT}/ 提供服务（$WEB）

下一步（按顺序）：
  1. 阿里云控制台 → 安全组 → 入方向放行 ${PORT}/tcp（验证阶段），以及 80/443（备案通过后再开）
  2. 浏览器打开上面地址验收：首页、产品页、图片、sitemap.xml
  3. 备案接入确认无误后，把 www / @ 的解析指向本机公网 IP
  4. 域名解析生效后执行：
       certbot --nginx -d ligaomenye.com -d www.ligaomenye.com
     再把 /etc/nginx/conf.d/ligaomenye.conf 启用（参考 deploy/nginx/site-443.conf）
  5. 删掉 ligaomenye-test.conf 或保留（仅作 IP 直连调试用）
  6. 以后更新站点：sudo bash /srv/ligaomenye-repo/deploy/publish.sh

EOF
