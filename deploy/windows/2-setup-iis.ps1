# 立高官网 ECS（Windows Server）：IIS 静态站初始化（在 SSH 通后由 Hermes 远程执行）
# 站点先跑在 8080 端口验证；备案接入确认后再绑 80/443
# 用法：powershell -ExecutionPolicy Bypass -File C:\deploy\2-setup-iis.ps1

$ErrorActionPreference = 'Stop'
$SiteName = 'ligaomenye'
$PhysPath = 'C:\inetpub\ligaomenye'
$Port     = 8080

Write-Host "==> 1/5 安装 IIS 角色"
$features = @('Web-Server','Web-WebServer','Web-Common-Http','Web-Default-Doc','Web-Static-Content',
              'Web-Http-Errors','Web-Http-Logging','Web-Stat-Compression','Web-Filtering','Web-Http-Redirect')
$need = $features | Where-Object { (Get-WindowsFeature -Name $_).InstallState -ne 'Installed' }
if ($need) { Install-WindowsFeature -Name $need -IncludeManagementTools | Out-Null }

Write-Host "==> 2/5 准备站点目录 $PhysPath"
New-Item -ItemType Directory -Path $PhysPath -Force | Out-Null

Write-Host "==> 3/5 应用池 + 站点（端口 $Port）"
Import-Module WebAdministration
if (-not (Test-Path "IIS:\AppPools\$SiteName")) {
  New-WebAppPool -Name $SiteName | Out-Null
}
Set-ItemProperty "IIS:\AppPools\$SiteName" -Name managedRuntimeVersion -Value ''   # 静态站无需 .NET
if (-not (Get-Website -Name $SiteName -ErrorAction SilentlyContinue)) {
  New-Website -Name $SiteName -PhysicalPath $PhysPath -Port $Port -ApplicationPool $SiteName | Out-Null
} else {
  Set-ItemProperty "IIS:\Sites\$SiteName" -Name physicalPath -Value $PhysPath
}

Write-Host "==> 4/5 默认文档与目录浏览"
Set-ItemProperty "IIS:\Sites\$SiteName" -Name directoryBrowse -Value $false
(Get-Item "IIS:\Sites\$SiteName") | ForEach-Object {
  $_.defaultDocument.enabled = $true
  $_.defaultDocument.collection.Clear()
  @('index.html','index.htm') | ForEach-Object { $_.defaultDocument.collection.Add($_) | Out-Null }
}

Write-Host "==> 5/5 防火墙放行 $Port（备案通过后改 80/443）"
if (-not (Get-NetFirewallRule -DisplayName "Ligaomenye $Port" -ErrorAction SilentlyContinue)) {
  New-NetFirewallRule -DisplayName "Ligaomenye $Port" -Direction Inbound -Protocol TCP -Action Allow -LocalPort $Port | Out-Null
}
Restart-WebAppPool $SiteName
Write-Host "完成：http://47.95.29.72:$Port/   （安全组也要放行 $Port）" -ForegroundColor Cyan
