#!/usr/bin/env pwsh
# Starts Windows' own OpenSSH server for the core's tests (`system_sshd` in
# core/crates/vaelik-app/tests/servers.rs): the service, as people have it,
# with a key made here and on a port of its own, for this machine alone.
#
# For the CI's runner, which is thrown away: it writes over the configuration
# of the machine's server. Leaves in GITHUB_ENV where the key is, the port and
# the user.
$ErrorActionPreference = 'Stop'

if (-not $env:GITHUB_ACTIONS -or -not $IsWindows) {
    throw 'Only for a Windows runner of GitHub Actions: it replaces the configuration of its SSH server.'
}

$port = 22122
$programs = Join-Path $env:SystemRoot 'System32\OpenSSH'
$etc = Join-Path $env:ProgramData 'ssh'
$keys = Join-Path $env:RUNNER_TEMP 'vaelik-sshd'

# A program that fails does not stop PowerShell.
function Assert-Ran([string] $what, [int[]] $good = @(0)) {
    if ($LASTEXITCODE -notin $good) {
        throw "$what failed ($LASTEXITCODE)"
    }
}

# Windows Server 2025 has it installed, and stopped. With Dism.exe and not
# Add-WindowsCapability, which is not sure to load in PowerShell 7.
if (-not (Get-Service -Name sshd -ErrorAction SilentlyContinue)) {
    Write-Host 'No sshd service: installing OpenSSH.Server'
    & (Join-Path $env:SystemRoot 'System32\Dism.exe') /Online /Add-Capability '/CapabilityName:OpenSSH.Server~~~~0.0.1.0' /NoRestart
    Assert-Ran 'Installing OpenSSH.Server' @(0, 3010)
}

try {
    Set-Service -Name sshd -StartupType Manual
    # Its first start makes its folder, with the permissions it asks for.
    if (-not (Test-Path -LiteralPath $etc)) {
        Start-Service -Name sshd
    }
    Stop-Service -Name sshd -Force

    if (Test-Path -LiteralPath $keys) {
        Remove-Item -LiteralPath $keys -Recurse -Force
    }
    New-Item -ItemType Directory -Path $keys | Out-Null
    $key = Join-Path $keys 'id_ed25519'
    & (Join-Path $programs 'ssh-keygen.exe') -q -t ed25519 -N '' -C 'vaelik-ci' -f $key
    Assert-Ran 'ssh-keygen'

    # The runner's user is an administrator. sshd passes over this file when
    # anyone else may write to it. By SID: the names change with the language.
    $authorized = Join-Path $etc 'administrators_authorized_keys'
    Copy-Item -LiteralPath "$key.pub" -Destination $authorized -Force
    & (Join-Path $env:SystemRoot 'System32\icacls.exe') $authorized /inheritance:r /grant:r '*S-1-5-18:F' '*S-1-5-32-544:F'
    Assert-Ran 'icacls'

    @(
        "Port $port"
        'ListenAddress 127.0.0.1'
        'PubkeyAuthentication yes'
        'PasswordAuthentication no'
        'AuthorizedKeysFile __PROGRAMDATA__/ssh/administrators_authorized_keys'
        'Subsystem sftp sftp-server.exe'
        'LogLevel VERBOSE'
    ) | Set-Content -LiteralPath (Join-Path $etc 'sshd_config') -Encoding ascii

    # The tests talk to cmd.exe, which is what it opens if nobody says.
    Remove-ItemProperty -Path 'HKLM:\SOFTWARE\OpenSSH' -Name DefaultShell -ErrorAction SilentlyContinue

    Start-Service -Name sshd

    $deadline = (Get-Date).AddSeconds(30)
    $banner = $null
    while (-not $banner -and (Get-Date) -lt $deadline) {
        $client = [System.Net.Sockets.TcpClient]::new()
        try {
            $client.ReceiveTimeout = 5000
            $client.Connect('127.0.0.1', $port)
            $banner = [System.IO.StreamReader]::new($client.GetStream()).ReadLine()
        } catch {
            Start-Sleep -Milliseconds 250
        } finally {
            $client.Dispose()
        }
    }
    if ($banner -notlike 'SSH-2.0-OpenSSH_for_Windows*') {
        throw "No SSH server on port $port within 30 s: '$banner'"
    }
    Write-Host "$banner on port $port"
} catch {
    Write-Host 'What sshd says:'
    Get-Service -Name sshd -ErrorAction SilentlyContinue | Format-List Name, Status, StartType | Out-Host
    & (Join-Path $programs 'sshd.exe') -t 2>&1 | Out-Host
    Get-WinEvent -LogName 'OpenSSH/Operational' -MaxEvents 50 -ErrorAction SilentlyContinue |
        Format-Table -Wrap TimeCreated, Message | Out-Host
    throw
}

@(
    "VAELIK_SYSTEM_SSHD=$keys"
    "VAELIK_SYSTEM_SSHD_PORT=$port"
    "VAELIK_SYSTEM_SSHD_USER=$env:USERNAME"
) | Add-Content -LiteralPath $env:GITHUB_ENV -Encoding utf8NoBOM
