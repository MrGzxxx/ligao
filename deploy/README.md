# 立高官网迁阿里云 ECS · 运维手册

目标：ligaomenye.com 从 GitHub Pages 迁到阿里云 ECS（境内），域名不变，GitHub Pages 留作备份。

## 0. 唯一硬阻塞：备案接入

境内 ECS 上，只有「备案接入商 = 阿里云」的域名才能开 80/443，否则阿里云会拦截访问（返回拦截页）。

查接入商：阿里云控制台 → 搜索「备案」→ ICP 备案控制台 → 我的备案 → 看 ligaomenye.com 那条记录的「接入服务商」
或 工信部 beian.miit.gov.cn 查备案号 渝ICP备2022002772号，能确认备案有效性，但不显示接入商。

- 接入商是阿里云 → 当天可以切。
- 接入商是其他服务商 → 先在阿里云提交「新增接入」（免费，一般 7–20 个工作日，期间不影响现网 GitHub Pages），等通过再切解析。
- 备案未通过期间：站点照样能部署，用 `IP:8080` 验证，不要提前改 80/443 和 DNS。

## 1. 部署（备案前后都能做）

```bash
# 服务器上，root
curl -fsSLO https://raw.githubusercontent.com/MrGzxxx/ligao/main/deploy/bootstrap.sh   # 或 scp 上传
sudo bash bootstrap.sh 8080
```

脚本会装 nginx/git/rsync/certbot，把仓库克隆到 /srv/ligaomenye-repo，发布到 /var/www/ligaomenye，
并在 8080 端口起一个验证站点。安全组记得放行 8080/tcp。

验收：`http://<公网IP>:8080/`、`/rapid-door.html`、`/images/products/rapid-door.jpg`、`/sitemap.xml`。

## 2. 切域名（备案通过后）

1. 阿里云 DNS：@ 的 A 记录 185.199.108.153 → ECS 公网 IP；www 的 CNAME 改成 A 指向同一 IP（或 CNAME 到 ligaomenye.com）。
   切之前把 TTL 先调到 600，GitHub 那两条旧记录先别删，保留 24 小时可回滚。
2. 安全组放行 80、443。
3. 证书：
   ```bash
   sudo certbot --nginx -d ligaomenye.com -d www.ligaomenye.com
   ```
   然后把 `deploy/nginx/site-443.conf` 拷到 `/etc/nginx/conf.d/ligaomenye.conf`，
   禁用 `ligaomenye-test.conf`，`nginx -t && systemctl reload nginx`。
4. 验收：`curl -I https://ligaomenye.com/` 看到 200 且 `server: nginx`；证书链正常；`http://` 自动跳 `https://`；`www` 跳主域。

## 3. 切换后收尾

- 百度站长平台 / 必应 Webmaster / Google Search Console：域名没变，只需重新提交 `sitemap.xml`，做一次抓取诊断。
- 确认官网所有页面里的 sitemap、robots、canonical 都还是 ligaomenye.com（仓库里已是，不用改）。
- GitHub Pages：仓库 Settings → Pages 保留部署（备份），出问题时把 DNS 改回 185.199.108.153 即可 5 分钟回滚。
- 日常更新：本机 push 后，在服务器执行 `sudo bash /srv/ligaomenye-repo/deploy/publish.sh`。

## 4. 安全与备份

- 只开 22（源 IP 限定）、80、443；22 建议只允许自己的出口 IP。
- 禁用 root 密码登录，改用密钥；装 fail2ban。
- ECS 开自动快照；站点目录每天同步一份到 OSS（`rsync`/`ossutil`），或直接靠 git 仓库做版本备份。

## 5. 成本对比（供决策）

| 方案 | 年成本 | 首次上线耗时 | 说明 |
|---|---|---|---|
| GitHub Pages（现状） | 0 | — | 境内时不稳，百度收录权重低 |
| ECS 自建 | 服务器已购；域名已有；备案免费；证书免费 | 半天部署 + 备案等待 | 可同时跑别的服务，需自己运维 |
| OSS + CDN | 存储流量几十元 | 半天 | 免运维，但境内自定义域名同样要备案 |

## 6. 已知风险

- 备案接入不在阿里云时，提前切 80/443 会被拦，表现为「访问被阻断」，容易误判成服务器故障。
- 仓库是公开的（GitHub Pages 前提），部署时不要往仓库放密钥；发布脚本里不含任何凭据。
- 图片 21MB，首次访问冷启动慢，后续可挂 CDN；ECS 带宽 3M 时单张 200KB 图片约 0.5 秒。
