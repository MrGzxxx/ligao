# Install OpenSSH Server on Windows Server (works on 2012 R2 / 2016 / 2019 / 2022)
# ASCII-only on purpose: safe to paste into any PowerShell console, no encoding issues.
# Run as Administrator. Review before running.

$ErrorActionPreference = 'Stop'
$Key = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIByBk9Wzz/XIedJk+GUBlfJVMPTtYmRQb7KXNgW7I0OY hermes@wsl-lenovo'

$os = Get-CimInstance Win32_OperatingSystem
Write-Host ("OS   : {0} (build {1})" -f $os.Caption, $os.Version)
Write-Host ("PS   : {0}" -f $PSVersionTable.PSVersion)
Write-Host ("Arch : {0}" -f $env:PROCESSOR_ARCHITECTURE)

$installed = $false

# --- Path A: built-in capability (Server 2016+ / Windows 10+) ---
if (Get-Command Add-WindowsCapability -ErrorAction SilentlyContinue) {
    try {
        $cap = Get-WindowsCapability -Online | Where-Object { $_.Name -like 'OpenSSH.Server*' }
        if ($cap -and $cap.State -ne 'Installed') { Add-WindowsCapability -Online -Name $cap.Name | Out-Null }
        if (Test-Path "$env:ProgramFiles\OpenSSH\sshd.exe") { $installed = $true }
    } catch {
        Write-Host ("capability install failed: {0}" -f $_.Exception.Message)
    }
}

# --- Path B: Win32-OpenSSH release (Server 2012 R2 and older, or fallback) ---
if (-not $installed) {
    Write-Host 'Installing Win32-OpenSSH from official release...'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    $dst = Join-Path $env:ProgramFiles 'OpenSSH'
    $zip = Join-Path $env:TEMP 'OpenSSH-Win64.zip'
    $urls = @(
        'https://github.com/PowerShell/Win32-OpenSSH/releases/download/v9.5.0.0p1-Beta/OpenSSH-Win64.zip',
        'https://mirror.ghproxy.com/https://github.com/PowerShell/Win32-OpenSSH/releases/download/v9.5.0.0p1-Beta/OpenSSH-Win64.zip',
        'https://gh-proxy.com/https://github.com/PowerShell/Win32-OpenSSH/releases/download/v9.5.0.0p1-Beta/OpenSSH-Win64.zip'
    )
    $ok = $false
    foreach ($u in $urls) {
        try {
            if (Test-Path $zip) { Remove-Item $zip -Force }
            Invoke-WebRequest -Uri $u -OutFile $zip -UseBasicParsing -TimeoutSec 180
            if ((Get-Item $zip).Length -gt 1MB) { $ok = $true; Write-Host ("downloaded from {0}" -f $u); break }
        } catch {
            Write-Host ("download failed: {0}" -f $u)
        }
    }
    if (-not $ok) {
        throw "Cannot download OpenSSH-Win64.zip. Download it on your PC, copy to $zip on the server, rerun this script."
    }

    $tmp = Join-Path $env:TEMP ('openssh-' + [guid]::NewGuid().ToString('N'))
    [System.IO.Compression.ZipFile]::ExtractToDirectory($zip, $tmp)
    New-Item -ItemType Directory -Path $dst -Force | Out-Null
    Copy-Item (Join-Path $tmp 'OpenSSH-Win64\*') $dst -Recurse -Force

    & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ExecutionPolicy Bypass -File (Join-Path $dst 'install-sshd.ps1')
    if ($LASTEXITCODE -ne 0 -and -not (Get-Service sshd -ErrorAction SilentlyContinue)) {
        throw 'install-sshd.ps1 failed'
    }
    $installed = $true
}

# --- service ---
Set-Service -Name sshd -StartupType Automatic
Start-Service sshd

# default shell = PowerShell (so remote commands are PS, not cmd)
if (Test-Path 'HKLM:\SOFTWARE\OpenSSH') {
    New-ItemProperty -Path 'HKLM:\SOFTWARE\OpenSSH' -Name DefaultShell -PropertyType String `
        -Value "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Force | Out-Null
}

# --- firewall ---
if (-not (Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -DisplayName 'OpenSSH Server (sshd)' `
        -Enabled True -Direction Inbound -Protocol TCP -Action Allow -LocalPort 22 | Out-Null
}

# --- authorized key for Administrator (sshd only trusts this file for admins) ---
$authFile = Join-Path $env:ProgramData 'ssh\administrators_authorized_keys'
$sshDir = Split-Path $authFile -Parent
if (-not (Test-Path $sshDir)) { New-Item -ItemType Directory -Path $sshDir -Force | Out-Null }
if ((Test-Path $authFile) -and ((Get-Content $authFile -Raw) -match [regex]::Escape($Key))) {
    Write-Host 'key already present'
} else {
    Add-Content -Path $authFile -Value $Key -Encoding ASCII
}
& icacls.exe $authFile /inheritance:r /grant 'Administrators:F' /grant 'SYSTEM:F' | Out-Null

Restart-Service sshd
Start-Sleep -Seconds 1

Write-Host ''
Write-Host '==== result ====' -ForegroundColor Cyan
Get-Service sshd | Format-Table Name, Status, StartType -AutoSize
Get-NetTCPConnection -LocalPort 22 -State Listen -ErrorAction SilentlyContinue |
    Select-Object LocalAddress, LocalPort | Format-Table -AutoSize
Write-Host ("sshd path: {0}" -f (Get-Process sshd -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Path))
Write-Host ''
Write-Host 'Next: allow 22/tcp in Aliyun security group, source 183.228.99.160/32'
