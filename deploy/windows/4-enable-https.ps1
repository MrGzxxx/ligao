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
$appcmd = Join-Path $env:SystemRoot 'System32\inetsrv\appcmd.exe'
Import-Module WebAdministration

Write-Host '==> 1/6 检查 DNS 是否已指向本机'
$resolved = @()
try { $resolved = [System.Net.Dns]::GetHostAddresses($Apex) | ForEach-Object { $_.IPAddressToString } } catch {}
Write-Host ("    {0} -> {1}" -f $Apex, ($resolved -join ', '))
if (-not ($resolved -contains (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '169.*' -and $_.IPAddress -ne '127.0.0.1' } | Select-Object -ExpandProperty IPAddress))) {
    Write-Host '    WARNING: 解析结果里没有本机内网/公网 IP，证书验证可能失败（公网 IP 未绑到网卡时属正常，继续）'
}

Write-Host '==> 2/6 站点补 80 绑定（带主机名，Default Web Site 继续占裸 IP:80）'
foreach ($h in @($Apex, $Www)) {
    $exists = & $appcmd list site "$Site" /text:bindings
    if ($exists -notmatch [regex]::Escape(":80:$h")) {
        & $appcmd set site "$Site" /+bindings.[protocol='http',bindingInformation="*:80:$h"] | Out-Null
        Write-Host ("    + http *:80:{0}" -f $h)
    } else { Write-Host ("    = http *:80:{0} 已存在" -f $h) }
}

Write-Host '==> 3/6 解压 win-acme（若未解压）'
$wacsDir = 'C:\install\win-acme'
$wacs = Get-ChildItem $wacsDir -Recurse -Filter wacs.exe -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $wacs) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    New-Item -ItemType Directory -Path $wacsDir -Force | Out-Null
    [System.IO.Compression.ZipFile]::ExtractToDirectory($Zip, $wacsDir)
    $wacs = Get-ChildItem $wacsDir -Recurse -Filter wacs.exe | Select-Object -First 1
}
Write-Host ("    wacs: {0}" -f $wacs.FullName)

Write-Host '==> 4/6 申请证书并绑定到 IIS（自动续期任务一并创建）'
& $wacs.FullName --target iis --host $Apex --host $Www --installation iis --accepttos `
    --emailaddress $Email --closeonfinish 2>&1 | ForEach-Object { "    $_" }

Write-Host '==> 5/6 www -> 主域 301（独立站点 + httpRedirect）'
$redirSite = 'ligaomenye-www'
$emptyDir = 'C:\inetpub\empty'
New-Item -ItemType Directory -Path $emptyDir -Force | Out-Null
if (-not (Get-Website -Name $redirSite -ErrorAction SilentlyContinue)) {
    New-Website -Name $redirSite -PhysicalPath $emptyDir -Port 80 -HostHeader $Www -ApplicationPool $Site | Out-Null
    Write-Host ("    + site {0} (http/{1})" -f $redirSite, $Www)
}
# www 的 80 从主站挪走
& $appcmd set site "$Site" /-bindings.[protocol='http',bindingInformation="*:80:$Www"] 2>&1 | Out-Null
Set-WebConfigurationProperty -PSPath 'MACHINE/WEBROOT/APPHOST' -Location $redirSite `
    -Filter 'system.webServer/httpRedirect' -Name enabled -Value $true
Set-WebConfigurationProperty -PSPath 'MACHINE/WEBROOT/APPHOST' -Location $redirSite `
    -Filter 'system.webServer/httpRedirect' -Name destination -Value ("https://{0}" -f $Apex)
Set-WebConfigurationProperty -PSPath 'MACHINE/WEBROOT/APPHOST' -Location $redirSite `
    -Filter 'system.webServer/httpRedirect' -Name httpResponseStatus -Value 'Permanent'

# www 的 443 也用同一张证书（多 SAN），指向跳转站
$thumb = (Get-ChildItem Cert:\LocalMachine\My | Where-Object { $_.Subject -like "*$Apex*" } |
          Sort-Object NotAfter -Descending | Select-Object -First 1).Thumbprint
if ($thumb) {
    $has443 = (& $appcmd list site $redirSite /text:bindings) -match [regex]::Escape(":443:$Www")
    if (-not $has443) {
        & $appcmd set site "$redirSite" /+bindings.[protocol='https',bindingInformation="*:443:$Www"] | Out-Null
        & $appcmd set config /section:system.applicationHost/sites /+"[name='$redirSite'].bindings.[protocol='https',bindingInformation='*:443:$Www'].sslFlags" 2>&1 | Out-Null
        $b = Get-WebBinding -Name $redirSite -Protocol https -HostHeader $Www -ErrorAction SilentlyContinue
        if ($b) { $b.AddSslCertificate($thumb, 'My') } else {
            & $appcmd set site "$redirSite" /+bindings.[protocol='https',bindingInformation="*:443:$Www",certificateHash=$thumb, certificateStoreName='My'] | Out-Null
        }
        Write-Host ("    + https *:443:{0}  cert {1}" -f $Www, $thumb)
    }
} else { Write-Host '    WARNING: 没找到证书，www 的 443 未绑定' }

Write-Host '==> 6/6 自检'
foreach ($u in @("http://$Apex/", "https://$Apex/", "https://$Apex/rapid-door.html", "http://$Www/", "https://$Www/")) {
    try {
        $r = Invoke-WebRequest $u -UseBasicParsing -MaximumRedirection 0 -TimeoutSec 20 -ErrorAction Stop
        Write-Host ("    {0,-42} {1}" -f $u, $r.StatusCode)
    } catch {
        $code = $_.Exception.Response.StatusCode.value__
        if ($code) { Write-Host ("    {0,-42} {1} (redirect)" -f $u, $code) }
        else { Write-Host ("    {0,-42} FAIL {1}" -f $u, $_.Exception.Message) }
    }
}
Write-Host ''
Write-Host '续期任务：'
& schtasks.exe /query /fo list /v 2>$null | Select-String -Pattern 'win-acme' -Context 0,2 | Select-Object -First 6
