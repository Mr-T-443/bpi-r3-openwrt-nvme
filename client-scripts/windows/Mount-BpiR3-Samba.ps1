<#
.SYNOPSIS
    Universal Windows Samba (SMB3) auto-discovery & persistent drive mapper for Banana Pi BPI-R3 NAS.
.DESCRIPTION
    - Automatically discovers bpir3.lan / bpir3.local / bpir3 / 192.168.1.1 over IPv4 & IPv6 (TCP 445).
    - Prompts securely for credentials (masked input) and saves them in Windows Credential Manager.
    - Maps persistent network drive(s) with SMB3 and verifies full read/write access.
    - Auto-reconnects on Windows reboot (optional -CreateStartupTask adds a delayed Wi-Fi logon reconnect).
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Mount-BpiR3-Samba.ps1
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Mount-BpiR3-Samba.ps1 -Share both -DriveLetter Z -DownloadsDriveLetter Y
#>

[CmdletBinding()]
param(
    [ValidateSet("share", "downloads", "both")]
    [string]$Share = "share",
    [ValidatePattern("^[D-Zd-z]$")]
    [string]$DriveLetter = "Z",
    [ValidatePattern("^[D-Zd-z]$")]
    [string]$DownloadsDriveLetter = "Y",
    [string]$HostName = "",
    [switch]$CreateStartupTask
)

$ErrorActionPreference = "Stop"
$DriveLetter = $DriveLetter.ToUpper()
$DownloadsDriveLetter = $DownloadsDriveLetter.ToUpper()

function Test-TcpPort445 {
    param([string]$TargetHost)
    try {
        $addresses = [System.Net.Dns]::GetHostAddresses($TargetHost)
    } catch {
        return $null
    }
    $reachable = @()
    foreach ($ip in $addresses) {
        $client = New-Object System.Net.Sockets.TcpClient($ip.AddressFamily)
        try {
            $iar = $client.BeginConnect($ip, 445, $null, $null)
            if ($iar.AsyncWaitHandle.WaitOne(1500, $false) -and $client.Connected) {
                $client.EndConnect($iar)
                $reachable += $ip
            }
        } catch {
        } finally {
            $client.Close()
        }
    }
    if ($reachable.Count -gt 0) { return $reachable }
    return $null
}

Write-Host "=== Banana Pi BPI-R3 NVMe NAS — Windows SMB3 Setup ===" -ForegroundColor Cyan

$candidates = if ($HostName) { @($HostName) } else { @("bpir3.lan", "bpir3.local", "bpir3", "192.168.1.1") }
$resolvedHost = $null
$resolvedIPs = $null

foreach ($cand in $candidates) {
    Write-Host "Probing $cand (TCP 445, IPv4 & IPv6)..." -ForegroundColor Gray
    $ips = Test-TcpPort445 -TargetHost $cand
    if ($ips) {
        $resolvedHost = $cand
        $resolvedIPs = $ips
        break
    }
}

if (-not $resolvedHost) {
    throw "Could not reach BPI-R3 Samba (TCP 445) via $($candidates -join ', '). Ensure you are on the BPI-R3 LAN."
}

$v4 = ($resolvedIPs | Where-Object { $_.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork } | ForEach-Object { $_.IPAddressToString }) -join ", "
$v6 = ($resolvedIPs | Where-Object { $_.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetworkV6 } | ForEach-Object { $_.IPAddressToString }) -join ", "
Write-Host "Connected host : $resolvedHost" -ForegroundColor Green
if ($v4) { Write-Host "  IPv4 (445)   : $v4" -ForegroundColor Green }
if ($v6) { Write-Host "  IPv6 (445)   : $v6" -ForegroundColor Green }

Write-Host "`nEnter your BPI-R3 Samba credentials (stored securely in Windows Credential Manager):" -ForegroundColor Yellow
$cred = Get-Credential -UserName "" -Message "Enter Samba username & password for \\$resolvedHost"
$user = $cred.UserName
$bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($cred.Password)
try {
    $plainPass = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr)
    $credTargets = @($resolvedHost, "bpir3.lan", "bpir3.local", "bpir3") | Select-Object -Unique
    foreach ($t in $credTargets) {
        $null = cmdkey /delete:$t 2>$null
        $null = cmdkey /add:$t /user:$user /pass:$plainPass
    }
} finally {
    [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    $plainPass = $null
}
Write-Host "Credentials stored securely in Windows Credential Manager." -ForegroundColor Green

function Map-BpiShare {
    param([string]$Letter, [string]$ShareName, [string]$TargetHost)
    $unc = "\\$TargetHost\$ShareName"
    Write-Host "`nMapping ${Letter}: -> $unc (persistent)..." -ForegroundColor Cyan

    # Remove stale mapping on the same drive letter if present
    $null = net use "${Letter}:" /delete /y 2>$null

    $out = net use "${Letter}:" "$unc" /persistent:yes 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to map $unc -> $out"
    }

    # Verify full read/write access
    $testFile = "${Letter}:\.bpir3-rw-test-$([Guid]::NewGuid().ToString('N')).tmp"
    $payload = "BPI-R3 SMB3 RW test $(Get-Date -Format o)"
    Set-Content -Path $testFile -Value $payload -Encoding UTF8
    $readBack = Get-Content -Path $testFile -Raw
    Remove-Item -Path $testFile -Force
    if ($readBack.Trim() -ne $payload) {
        throw "Read/write verification mismatch on $unc"
    }
    Write-Host "  [PASS] ${Letter}: mapped to $unc with verified Read/Write access!" -ForegroundColor Green
}

$mappedPairs = @()
if ($Share -eq "share" -or $Share -eq "both") {
    Map-BpiShare -Letter $DriveLetter -ShareName "share" -TargetHost $resolvedHost
    $mappedPairs += @{ Letter = $DriveLetter; Share = "share" }
}
if ($Share -eq "downloads" -or $Share -eq "both") {
    $dlLetter = if ($Share -eq "both") { $DownloadsDriveLetter } else { $DriveLetter }
    Map-BpiShare -Letter $dlLetter -ShareName "downloads" -TargetHost $resolvedHost
    $mappedPairs += @{ Letter = $dlLetter; Share = "downloads" }
}

if ($CreateStartupTask) {
    $cmdParts = $mappedPairs | ForEach-Object { "net use $($_.Letter): \\$resolvedHost\$($_.Share) /persistent:yes" }
    $psCmd = "Start-Sleep -Seconds 10; " + ($cmdParts -join "; ")
    $action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -WindowStyle Hidden -Command `"$psCmd`""
    $trigger = New-ScheduledTaskTrigger -AtLogOn
    Register-ScheduledTask -TaskName "BpiR3-Samba-Reconnect" -Action $action -Trigger $trigger -Description "Auto-reconnect BPI-R3 SMB3 drives after logon" -Force | Out-Null
    Write-Host "`nRegistered logon auto-reconnect scheduled task 'BpiR3-Samba-Reconnect'." -ForegroundColor Green
}

Write-Host "`nActive SMB3 connection summary:" -ForegroundColor Cyan
Get-SmbConnection -ServerName $resolvedHost -ErrorAction SilentlyContinue | Format-Table ServerName, ShareName, UserName, Dialect, NumOpens -AutoSize
