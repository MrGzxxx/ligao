# Publish site zip to IIS on Windows Server 2012 R2 (no tar.exe on 2012 R2, so zip + .NET extract)
# usage: powershell -ExecutionPolicy Bypass -File C:\install\3-publish.ps1 [-Zip C:\install\site.zip]
param(
    [string]$Zip  = 'C:\install\site.zip',
    [string]$Dest = 'C:\inetpub\ligaomenye',
    [string]$Site = 'ligaomenye',
    [int]$Port    = 8080
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem

if (-not (Test-Path $Zip)) { throw "zip not found: $Zip" }

# 1) clear + extract
if (Test-Path $Dest) { Get-ChildItem $Dest -Force | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue }
New-Item -ItemType Directory -Path $Dest -Force | Out-Null
[System.IO.Compression.ZipFile]::ExtractToDirectory($Zip, $Dest)

# 2) IIS tweaks: no directory browsing, index.html as default doc
$appcmd = Join-Path $env:SystemRoot 'System32\inetsrv\appcmd.exe'
& $appcmd set config "$Site" /section:directoryBrowse /enabled:false 2>&1 | Out-Null

# 3) recycle pool
try { Restart-WebAppPool -Name $Site } catch { & $appcmd recycle apppool "$Site" | Out-Null }
Start-Sleep -Seconds 2

# 4) self check against localhost
$paths = @('/', '/index.html', '/rapid-door.html', '/barrier-gate.html', '/sitemap.xml', '/llms.txt', '/images/products/rapid-door.jpg')
foreach ($p in $paths) {
    try {
        $r = Invoke-WebRequest ("http://localhost:$Port$p") -UseBasicParsing -TimeoutSec 20
        Write-Host ("{0,-36} {1}  {2} bytes" -f $p, $r.StatusCode, $r.RawContentLength)
    } catch {
        Write-Host ("{0,-36} FAIL  {1}" -f $p, $_.Exception.Message)
    }
}
Write-Host ("files published : {0}" -f (Get-ChildItem $Dest -Recurse -File | Measure-Object).Count)
Write-Host ("site dir         : {0}" -f $Dest)
