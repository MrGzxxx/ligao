# 立高官网 ECS（Windows Server / 47.95.29.72）第一步：开启 OpenSSH Server 并写入部署公钥
# 用法：用 Administrator 登录远程桌面 → 开始菜单搜 PowerShell → 右键「以管理员身份运行」→ 整段粘贴回车
# 说明：跑完这台机器就可用密钥 SSH 登录，后续部署、IIS 配置我来做

$ErrorActionPreference = 'Stop'

# 1) 安装 OpenSSH Server（Windows Server 2019/2022 内置能力）
$cap = Get-WindowsCapability -Online | Where-Object Name -like 'OpenSSH.Server*'
if ($cap.State -ne 'Installed') { Add-WindowsCapability -Online -Name $cap.Name | Out-Null }

# 2) 服务开机自启 + 立即启动
Set-Service -Name sshd -StartupType Automatic
Start-Service sshd

# 3) 远程默认 shell 设为 PowerShell
New-ItemProperty -Path "HKLM:\SOFTWARE\OpenSSH" -Name DefaultShell `
  -Value "C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe" -PropertyType String -Force | Out-Null

# 4) 防火墙放行 22（安装包一般已建规则，这里兜底）
if (-not (Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -ErrorAction SilentlyContinue)) {
  New-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -DisplayName 'OpenSSH Server (sshd)' `
    -Enabled True -Direction Inbound -Protocol TCP -Action Allow -LocalPort 22 | Out-Null
}

# 5) 写入 Hermes 部署公钥（管理员账号必须用 administrators_authorized_keys）
$key = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIByBk9Wzz/XIedJk+GUBlfJVMPTtYmRQb7KXNgW7I0OY hermes@wsl-lenovo'
$f = Join-Path $env:ProgramData 'ssh\administrators_authorized_keys'
if (Test-Path $f) {
  if ((Get-Content $f -Raw) -notmatch [regex]::Escape($key)) { Add-Content -Path $f -Value $key -Encoding ascii }
} else {
  Set-Content -Path $f -Value $key -Encoding ascii
}
# ACL 必须是 Administrators + SYSTEM，其他一律去掉，否则 sshd 拒绝使用该文件
icacls $f /inheritance:r /grant "Administrators:F" /grant "SYSTEM:F" | Out-Null

Restart-Service sshd
Start-Sleep -Seconds 1
Write-Host "`n==== 结果自查 ====" -ForegroundColor Cyan
Get-Service sshd | Format-Table Name, Status, StartType -AutoSize
Write-Host "监听端口："; Get-NetTCPConnection -LocalPort 22 -State Listen | Select-Object LocalAddress, LocalPort
Write-Host "`n还要在阿里云控制台做一件事：安全组入方向放行 22/tcp，源地址建议写成 183.228.99.160/32（你的出口 IP）"
