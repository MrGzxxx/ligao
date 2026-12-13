# Install OpenSSH Server on Windows Server 2012 R2 / 2016 / 2019 / 2022
# ASCII-only on purpose: safe to paste into any PowerShell console.
# Run as Administrator. Handles 2012 R2 quirks: no Add-WindowsCapability, TLS 1.2 off by default.

$ErrorActionPreference = 'Continue'
$Key = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIByBk9Wzz/XIedJk+GUBlfJVMPTtYmRQb7KXNgW7I0OY hermes@wsl-lenovo'

$os = Get-CimInstance Win32_OperatingSystem
Write-Host ("OS   : {0} (build {1})" -f $os.Caption, $os.Version)
Write-Host ("PS   : {0}" -f $PSVersionTable.PSVersion)
Write-Host ("Arch : {0}" -f $env:PROCESSOR_ARCHITECTURE)

# --- TLS 1.2: GitHub / CDN need it, 2012 R2 has it off by default ---
try {
    $proto = [Net.SecurityProtocolType]::Tls12
    try { $proto = $proto -bor [Net.SecurityProtocolType]::Tls } catch {}
    [Net.ServicePointManager]::SecurityProtocol = $proto
    Write-Host 'TLS  : 1.2 enabled for this session'
} catch {
    Write-Host 'TLS  : patching registry for 1.2'
    $p = 'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL\Protocols\TLS 1.2\Client'
    if (-not (Test-Path $p)) { New-Item -Path $p -Force | Out-Null }
    New-ItemProperty -Path $p -Name Enabled -PropertyType DWord -Value 1 -Force | Out-Null
    New-ItemProperty -Path $p -Name DisabledByDefault -PropertyType DWord -Value 0 -Force | Out-Null
}

function Get-RemoteFile {
    param([string]$Url, [string]$OutFile)
    if (Test-Path $OutFile) { Remove-Item $OutFile -Force -ErrorAction SilentlyContinue }
    $ok = $false
    try {
        Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing -TimeoutSec 180
        $ok = (Test-Path $OutFile)
    } catch { Write-Host ("  IWR: {0}" -f $_.Exception.Message) }
    if (-not $ok) {
        try {
            & certutil.exe -urlcache -split -f $Url $OutFile 2>&1 | Out-Null
            $ok = (Test-Path $OutFile)
        } catch { Write-Host '  certutil failed' }
    }
    if (-not $ok) {
        try {
            $wc = New-Object System.Net.WebClient
            $wc.DownloadFile($Url, $OutFile)
            $ok = (Test-Path $OutFile)
        } catch { Write-Host ("  WebClient: {0}" -f $_.Exception.Message) }
    }
    # truncated downloads are common through mirrors: verify it is a readable zip
    if ($ok) {
        try {
            $z = [System.IO.Compression.ZipFile]::OpenRead($OutFile)
            $z.Dispose()
            if ((Get-Item $OutFile).Length -gt 1MB) { return $true }
            Write-Host '  archive too small'
        } catch { Write-Host '  archive damaged (truncated)' }
    }
    return $false
}

$installed = $false

# --- Path A: built-in capability (2016+ / Windows 10+) ---
if (Get-Command Add-WindowsCapability -ErrorAction SilentlyContinue) {
    try {
        $cap = Get-WindowsCapability -Online | Where-Object { $_.Name -like 'OpenSSH.Server*' }
        if ($cap -and $cap.State -ne 'Installed') { Add-WindowsCapability -Online -Name $cap.Name | Out-Null }
        if (Test-Path "$env:ProgramFiles\OpenSSH\sshd.exe") { $installed = $true; Write-Host 'Path : built-in capability' }
    } catch { Write-Host ("capability install failed: {0}" -f $_.Exception.Message) }
}

# --- Path B: Win32-OpenSSH zip (2012 R2 and older, or fallback) ---
if (-not $installed) {
    Write-Host 'Path : Win32-OpenSSH release (v8.9.1, works on 2012 R2)'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $dst = Join-Path $env:ProgramFiles 'OpenSSH'
    $zip = Join-Path $env:TEMP 'OpenSSH-Win64.zip'
    $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
    # local copies first: dragging the zip over RDP is the most reliable route
    $local = @(
        "$env:TEMP\OpenSSH-Win64.zip",
        'C:\OpenSSH-Win64.zip',
        'C:\install\OpenSSH-Win64.zip',
        "$env:USERPROFILE\Downloads\OpenSSH-Win64.zip",
        (Join-Path $scriptDir 'OpenSSH-Win64.zip')
    )
    $ok = $false
    foreach ($p in $local) {
        if (-not (Test-Path $p)) { continue }
        try {
            $z = [System.IO.Compression.ZipFile]::OpenRead($p); $z.Dispose()
            if ((Get-Item $p).Length -gt 1MB) {
                if ($p -ne $zip) { Copy-Item $p $zip -Force }
                Write-Host ("  local archive: {0}" -f $p)
                $ok = $true; break
            }
            Write-Host ("  local archive too small: {0}" -f $p)
        } catch { Write-Host ("  local archive damaged: {0}" -f $p) }
    }
    $urls = @(
        'https://ligaomenye.com/tools/OpenSSH-Win64.zip',
        'https://ghfast.top/https://github.com/PowerShell/Win32-OpenSSH/releases/download/v8.9.1.0p1-Beta/OpenSSH-Win64.zip',
        'https://gh-proxy.com/https://github.com/PowerShell/Win32-OpenSSH/releases/download/v8.9.1.0p1-Beta/OpenSSH-Win64.zip',
        'https://github.com/PowerShell/Win32-OpenSSH/releases/download/v8.9.1.0p1-Beta/OpenSSH-Win64.zip'
    )
    if (-not $ok) {
        foreach ($u in $urls) {
            Write-Host ("  try {0}" -f $u)
            if (Get-RemoteFile -Url $u -OutFile $zip) { $ok = $true; Write-Host ("  got {0} KB" -f [int]((Get-Item $zip).Length/1KB)); break }
        }
    }
    if (-not $ok) {
        throw "No usable OpenSSH-Win64.zip. Copy it to C:\OpenSSH-Win64.zip on this server and rerun."
    }
    $tmp = Join-Path $env:TEMP ('openssh-' + [guid]::NewGuid().ToString('N'))
    [System.IO.Compression.ZipFile]::ExtractToDirectory($zip, $tmp)
    New-Item -ItemType Directory -Path $dst -Force | Out-Null
    Copy-Item (Join-Path $tmp 'OpenSSH-Win64\*') $dst -Recurse -Force

    & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ExecutionPolicy Bypass -File (Join-Path $dst 'install-sshd.ps1')
    if (-not (Get-Service sshd -ErrorAction SilentlyContinue)) { throw 'install-sshd.ps1 did not register sshd service' }

    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    if ($machinePath -notlike "*$dst*") {
        [Environment]::SetEnvironmentVariable('Path', $machinePath + ';' + $dst, 'Machine')
    }
    $installed = $true
}

# --- service ---
Set-Service -Name sshd -StartupType Automatic
Start-Service sshd

# default shell = PowerShell
if (Test-Path 'HKLM:\SOFTWARE\OpenSSH') {
    New-ItemProperty -Path 'HKLM:\SOFTWARE\OpenSSH' -Name DefaultShell -PropertyType String `
        -Value "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Force | Out-Null
}

# --- firewall ---
if (Get-Command New-NetFirewallRule -ErrorAction SilentlyContinue) {
    if (-not (Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -ErrorAction SilentlyContinue)) {
        New-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -DisplayName 'OpenSSH Server (sshd)' `
            -Enabled True -Direction Inbound -Protocol TCP -Action Allow -LocalPort 22 | Out-Null
    }
} else {
    & netsh.exe advfirewall firewall add rule name="OpenSSH Server (sshd)" dir=in action=allow protocol=TCP localport=22 | Out-Null
}

# --- authorized key for Administrator (sshd only trusts this file for admins) ---
$authFile = Join-Path $env:ProgramData 'ssh\administrators_authorized_keys'
$sshDir = Split-Path $authFile -Parent
if (-not (Test-Path $sshDir)) { New-Item -ItemType Directory -Path $sshDir -Force | Out-Null }
if ((Test-Path $authFile) -and ((Get-Content $authFile -Raw) -match [regex]::Escape($Key))) {
    Write-Host 'key  : already present'
} else {
    Add-Content -Path $authFile -Value $Key -Encoding ASCII
    Write-Host 'key  : written'
}
& icacls.exe $authFile /inheritance:r /grant 'Administrators:F' /grant 'SYSTEM:F' | Out-Null

Restart-Service sshd
Start-Sleep -Seconds 1

Write-Host ''
Write-Host '==== result ====' -ForegroundColor Cyan
Get-Service sshd | Format-Table Name, Status, StartType -AutoSize
if (Get-Command Get-NetTCPConnection -ErrorAction SilentlyContinue) {
    Get-NetTCPConnection -LocalPort 22 -State Listen -ErrorAction SilentlyContinue |
        Select-Object LocalAddress, LocalPort | Format-Table -AutoSize
} else {
    & netstat.exe -an | Select-String ':22\s'
}
Write-Host ("sshd: {0}" -f (Get-Process sshd -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Path))
Write-Host ''
Write-Host 'Next: allow 22/tcp in Aliyun security group, source 183.228.99.160/32'
