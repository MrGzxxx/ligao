# 备案通过后执行：绑 80/443 + 申请 Let's Encrypt 证书 + www 跳主域
# 前置：DNS 已把 ligaomenye.com / www.ligaomenye.com 指向本机；安全组已放行 80/443
# 用法：powershell -ExecutionPolicy Bypass -File C:\install\4-enable-https.ps1 -Email you@example.com
param(
    [Parameter(Mandatory = $true)][string]$Email,
    [string]$Apex = 'ligaomenye.com',
    [string]$Www  = 'www.ligaomenye.com',
    [string]$Site = 'ligaomenye',
    [string]$Zip  = 'C:\install\win-acme.zip'
)
$ErrorActionPreference = 'Stop'
Import-Module WebAdministration

Write-Host '==> 1/6 DNS 检查'
foreach ($h in @($Apex, $Www)) {
    try {
        $ips = [System.Net.Dns]::GetHostAddresses($h) | ForEach-Object { $_.IPAddressToString }
        Write-Host ("    {0} -> {1}" -f $h, ($ips -join ', '))
    } catch { Write-Host ("    {0} 解析失败: {1}" -f $h, $_.Exception.Message) }
}

Write-Host '==> 2/6 主站补 80 绑定（带主机名）'
foreach ($h in @($Apex, $Www)) {
    $b = Get-WebBinding -Name $Site -Protocol http -Port 80 -HostHeader $h -ErrorAction SilentlyContinue
    if (-not $b) {
        New-WebBinding -Name $Site -Protocol http -IPAddress '*' -Port 80 -HostHeader $h | Out-Null
        Write-Host ("    + http *:80:{0}" -f $h)
    } else { Write-Host ("    = http *:80:{0} 已存在" -f $h) }
}

Write-Host '==> 3/6 解压 win-acme'
$wacsDir = 'C:\install\win-acme'
$wacs = Get-ChildItem $wacsDir -Recurse -Filter wacs.exe -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $wacs) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    New-Item -ItemType Directory -Path $wacsDir -Force | Out-Null
    [System.IO.Compression.ZipFile]::ExtractToDirectory($Zip, $wacsDir)
    $wacs = Get-ChildItem $wacsDir -Recurse -Filter wacs.exe | Select-Object -First 1
}
Write-Host ("    {0}" -f $wacs.FullName)

Write-Host '==> 4/6 申请证书并绑定 IIS（自动创建续期任务）'
& $wacs.FullName --target iis --host $Apex --host $Www --installation iis --accepttos `
    --emailaddress $Email --closeonfinish 2>&1 | ForEach-Object { "    $_" }

Write-Host '==> 5/6 www 独立站做 301（避免与主站重复内容）'
$redir = 'ligaomenye-www'
$empty = 'C:\inetpub\empty'
New-Item -ItemType Directory -Path $empty -Force | Out-Null
# www 的 80 从主站挪到跳转站，否则主站仍会处理 www 请求
$wb = Get-WebBinding -Name $Site -Protocol http -Port 80 -HostHeader $Www -ErrorAction SilentlyContinue
if ($wb) {
    Remove-WebBinding -Name $Site -BindingInformation $wb.bindingInformation -ErrorAction SilentlyContinue
    Write-Host '    - 主站移除 www:80'
}
if (-not (Get-Website -Name $redir -ErrorAction SilentlyContinue)) {
    New-Website -Name $redir -PhysicalPath $empty -Port 80 -HostHeader $Www -ApplicationPool $Site | Out-Null
    Write-Host ("    + site {0} 80:{1}" -f $redir, $Www)
}
Set-WebConfigurationProperty -PSPath 'MACHINE/WEBROOT/APPHOST' -Location $redir -Filter 'system.webServer/httpRedirect' -Name enabled -Value $true
Set-WebConfigurationProperty -PSPath 'MACHINE/WEBROOT/APPHOST' -Location $redir -Filter 'system.webServer/httpRedirect' -Name destination -Value ("https://{0}" -f $Apex)
Set-WebConfigurationProperty -PSPath 'MACHINE/WEBROOT/APPHOST' -Location $redir -Filter 'system.webServer/httpRedirect' -Name httpResponseStatus -Value 'Permanent'

Write-Host '==> 5b/6 www 的 443（SNI，复用主域证书）'
$cert = Get-ChildItem Cert:\LocalMachine\My | Where-Object { $_.Subject -like "*$Apex*" } | Sort-Object NotAfter -Descending | Select-Object -First 1
if ($cert) {
    $has = Get-WebBinding -Name $redir -Protocol https -Port 443 -HostHeader $Www -ErrorAction SilentlyContinue
    if (-not $has) {
        New-WebBinding -Name $redir -Protocol https -IPAddress '*' -Port 443 -HostHeader $Www -SslFlags 1 | Out-Null
        Write-Host ("    + https 443:{0} (SNI)" -f $Www)
    }
    $guid = '{' + [guid]::NewGuid().ToString().ToUpper() + '}'
    & netsh.exe http delete sslcert hostnameport="$($Www):443" 2>&1 | Out-Null
    & netsh.exe http add sslcert hostnameport="$($Www):443" certhash=$($cert.Thumbprint) appid=$guid certstorename=MY 2>&1 | ForEach-Object { "    $_" }
} else {
    Write-Host '    WARNING: 未找到证书，www:443 未绑定（先看第 4 步输出）'
}

Write-Host '==> 6/6 自检'
function Test-Url([string]$u, [string]$hostHeader) {
    try {
        $r = Invoke-WebRequest $u -Headers @{ Host = $hostHeader } -UseBasicParsing -MaximumRedirection 0 -TimeoutSec 20 -ErrorAction Stop
        Write-Host ("    {0,-42} [{1}] {2} {3} bytes" -f $u, $hostHeader, $r.StatusCode, $r.RawContentLength)
    } catch {
        $code = $_.Exception.Response.StatusCode.value__
        if ($code) { Write-Host ("    {0,-42} [{1}] {2} (redirect)" -f $u, $hostHeader, $code) }
        else { Write-Host ("    {0,-42} [{1}] FAIL {2}" -f $u, $hostHeader, $_.Exception.Message) }
    }
}
Test-Url 'https://127.0.0.1/' $Apex
Test-Url 'https://127.0.0.1/rapid-door.html' $Apex
Test-Url 'http://127.0.0.1/' $Www
Test-Url 'https://127.0.0.1/' $Www
Write-Host ''
Write-Host '续期任务：'
& schtasks.exe /query /fo table 2>$null | Select-String 'win-acme' | Select-Object -First 5
