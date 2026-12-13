# 立高官网 → 阿里云 Windows ECS（47.95.29.72）部署手册

核实到的事实（2026-12-13）：
- 47.95.29.72 是阿里云杭州地域的 **Windows Server** 实例（账号 Administrator），当前只开了 3389（远程桌面）。
- 22 / 80 / 443 / 8080 都不通 → 还没装 OpenSSH，也没有 Web 服务，安全组也未放行。
- ligaomenye.com 目前解析在 GitHub Pages（A 185.199.108.153，www → mrgzxxx.github.io），站点正常。

## 顺序（不要颠倒）

### 第 1 步：在服务器上开 OpenSSH（你来做，5 分钟）
远程桌面登录 → 管理员 PowerShell → 跑 `deploy/windows/1-enable-ssh.ps1`（脚本里已写死部署公钥，不需要你贴密钥）。
脚本会：装 OpenSSH.Server、设自启、开 22、把公钥写进 administrators_authorized_keys 并修正 ACL。

### 第 2 步：安全组放行（你来做，2 分钟）
阿里云控制台 → 实例 → 安全组 → 入方向添加：
- 22/tcp，源 183.228.99.160/32（我的出口 IP，只允许这一台机器 SSH）
- 8080/tcp，源 0.0.0.0/0（验证期临时用）
- 80/tcp、443/tcp，源 0.0.0.0/0（备案接入确认后再加）

### 第 3 步：Hermes 远程装 IIS 并发布（我来做）
ssh 通后执行：
1. 上传 `2-setup-iis.ps1` 到 C:\deploy\ 并运行 → IIS + 应用池 + 站点（8080，物理路径 C:\inetpub\ligaomenye）
2. `bash deploy/windows/publish-from-wsl.sh` → tar over ssh 上传全站（含 21MB 图片），回收应用池
3. 验收 `http://47.95.29.72:8080/`：首页、产品页、图片、sitemap.xml

### 第 4 步：备案接入确认（唯一硬阻塞）
阿里云控制台 → 备案 → 我的备案 → 看 ligaomenye.com 的「接入服务商」：
- 是阿里云 → 当天可以切 80/443 和 DNS。
- 不是（腾讯云/华为云等）→ 先提交「新增接入」（免费，7–20 个工作日），期间站点只在 8080 验证，DNS 不动。

### 第 5 步：切域名 + 证书（备案通过后，我来做）
1. IIS 站点加 80/443 绑定，主机名 ligaomenye.com / www.ligaomenye.com
2. 证书：win-acme（wacs.exe，Let's Encrypt，自动续期）或阿里云免费证书（每年手换）
3. www → 主域 301：IIS 的 URL Rewrite 模块（需先装）或 httpRedirect
4. 阿里云 DNS：@ 的 A 185.199.108.153 → 47.95.29.72；www CNAME → 47.95.29.72；TTL 先调 600，旧记录留 24 小时
5. 验收：https 200、http 自动跳 https、www 跳主域、证书链正常

### 第 6 步：切换后
- 百度站长平台 / 必应 / GSC：域名不变，只需重提 sitemap.xml + 抓取诊断
- GitHub Pages 保持在线做备份，回滚 = DNS 改回 185.199.108.153
- 日常更新：本机 push 后跑一次 `deploy/windows/publish-from-wsl.sh`

## Windows 特有的坑

- **管理员密钥位置**：sshd 对 Administrator 只认 `C:\ProgramData\ssh\administrators_authorized_keys`，ACL 必须只有 Administrators + SYSTEM；放 `~\.ssh\authorized_keys` 会一直提示密码。
- **默认 shell**：不设 `HKLM:\SOFTWARE\OpenSSH\DefaultShell` 的话，ssh 命令走 cmd.exe，我写的 PowerShell 检查会失败。
- **路径分隔**：远程路径写 `C:\inetpub\ligaomenye`，在 bash 里用单引号包住，避免反斜杠被吃掉。
- **中文文件名**：`images/reports/` 下有 21 个中文名文件（检测报告图），tar.exe 解压正常，但 IIS 目录浏览关闭，不影响访问。
- **备案拦截**：境内实例上，未备案域名走 80/443 会被阿里云拦成「访问被阻断」页，别误判成 IIS 故障；用 IP:8080 验证可绕过。
- **IIS 的 404**：静态站不需要 .NET，应用池 managedRuntimeVersion 要设空，否则会因缺少 ASP.NET 报 500.19。
