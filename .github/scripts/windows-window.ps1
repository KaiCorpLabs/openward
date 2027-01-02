#!/usr/bin/env pwsh
# Opens the packaged app on Windows and looks at its window: it opens whole
# inside the screen, a second start brings the first to the front instead of
# opening another, and it comes back where it was left.
#
# For the CI's runner, which is thrown away: it opens the app with the data of
# the machine's user and writes over the window's place in the registry.
param([string] $App = 'app/build/windows/x64/runner/Release/vaelik.exe')
$ErrorActionPreference = 'Stop'

if (-not $env:GITHUB_ACTIONS -or -not $IsWindows) {
    throw 'Only for a Windows runner of GitHub Actions: it opens the app with the data of the user.'
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -Namespace Vaelik -Name Native -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window, [Out] int[] rect);
[DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr window);
[DllImport("user32.dll")] public static extern bool IsIconic(IntPtr window);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr window, int command);
[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr window, IntPtr after, int left, int top, int width, int height, uint flags);
[DllImport("user32.dll")] public static extern IntPtr SendMessageW(IntPtr window, uint message, IntPtr wide, IntPtr extra);
'@
$maximize = 3
$minimize = 6
$restore = 9

# win32_window.cpp: left, top, width, height and whether it is maximized.
$place = 'HKCU:\Software\Hesperia Labs\Vaelik'
function Set-Place([byte[]] $bytes) {
    New-Item -Path $place -Force | Out-Null
    New-ItemProperty -Path $place -Name WindowPlacement -PropertyType Binary -Value $bytes -Force | Out-Null
}
function ConvertTo-Place([int[]] $numbers) {
    [byte[]]($numbers | ForEach-Object { [BitConverter]::GetBytes($_) })
}
function Get-Place {
    $bytes = (Get-ItemProperty -Path $place).WindowPlacement
    if ($bytes.Length -eq 20) {
        0..4 | ForEach-Object { [BitConverter]::ToInt32($bytes, 4 * $_) }
    }
}

function Wait-Until([string] $what, [int] $seconds, [scriptblock] $good) {
    $deadline = (Get-Date).AddSeconds($seconds)
    while (-not (& $good)) {
        if ((Get-Date) -gt $deadline) { throw "Not within $seconds s: $what" }
        Start-Sleep -Milliseconds 250
    }
}

$started = [System.Collections.Generic.List[System.Diagnostics.Process]]::new()
function Start-App {
    $process = Start-Process -FilePath $App -PassThru
    # Without asking for it now, there is no exit code later.
    $null = $process.Handle
    $started.Add($process)
    $process
}

# Windows are only shown with their first frame.
function Wait-Window([System.Diagnostics.Process] $process) {
    Wait-Until 'a window of Vaelik' 60 {
        if ($process.HasExited) { throw "Vaelik ended by itself ($($process.ExitCode))" }
        $process.Refresh()
        $process.MainWindowHandle -ne [IntPtr]::Zero
    }
    $process.MainWindowHandle
}

function Get-WindowCount {
    @($started | Where-Object {
            $_.Refresh()
            -not $_.HasExited -and $_.MainWindowHandle -ne [IntPtr]::Zero
        }).Count
}

function Assert-Inside([IntPtr] $window) {
    $rect = [int[]]::new(4)
    if (-not [Vaelik.Native]::GetWindowRect($window, $rect)) { throw 'No window to measure' }
    $area = [System.Windows.Forms.Screen]::FromHandle($window).WorkingArea
    Write-Host "Window from ($($rect[0]),$($rect[1])) to ($($rect[2]),$($rect[3])), in $area"
    if ($rect[0] -lt $area.Left -or $rect[1] -lt $area.Top -or $rect[2] -gt $area.Right -or $rect[3] -gt $area.Bottom) {
        throw 'The window goes out of the work area'
    }
}

function Assert-At([IntPtr] $window, [string] $expected) {
    $rect = [int[]]::new(4)
    if (-not [Vaelik.Native]::GetWindowRect($window, $rect)) { throw 'No window to measure' }
    if ("$rect" -ne $expected) { throw "The window is at $rect, not at $expected" }
}

function Assert-SecondLeaves {
    $second = Start-App
    if (-not $second.WaitForExit(10000)) { throw 'The second one did not leave' }
    if ($second.ExitCode -ne 0) { throw "The second one left with $($second.ExitCode)" }
    $count = Get-WindowCount
    if ($count -ne 1) { throw "$count windows, not 1" }
}

$App = (Resolve-Path -LiteralPath $App).Path
Remove-Item -Path Env:VAELIK_DATA -ErrorAction SilentlyContinue
try {
    Write-Host 'With a stored place that makes no sense'
    Set-Place @(1, 2, 3)
    $first = Start-App
    $window = Wait-Window $first
    Assert-Inside $window

    Write-Host 'A second one, with the first minimized'
    [void][Vaelik.Native]::ShowWindow($window, $minimize)
    Wait-Until 'the window minimized' 10 { [Vaelik.Native]::IsIconic($window) }
    Assert-SecondLeaves
    Wait-Until 'the window back' 10 { -not [Vaelik.Native]::IsIconic($window) }

    Write-Host 'Another with its own data'
    $env:VAELIK_DATA = Join-Path $env:RUNNER_TEMP 'vaelik-window'
    $other = Start-App
    Remove-Item -Path Env:VAELIK_DATA
    $null = Wait-Window $other
    $count = Get-WindowCount
    if ($count -ne 2) { throw "$count windows, not 2" }
    $other.Kill()
    $other.WaitForExit()

    Write-Host 'Maximized, it is kept'
    [void][Vaelik.Native]::ShowWindow($window, $maximize)
    Wait-Until 'the place kept as maximized' 10 { @(Get-Place)[4] -eq 1 }

    # Killed: what it keeps does not wait for a good end.
    $first.Kill()
    $first.WaitForExit()

    Write-Host 'Where it was left, and then where it is moved'
    Set-Place (ConvertTo-Place 40, 30, 800, 600, 0)
    $moved = Start-App
    $window = Wait-Window $moved
    Assert-At $window '40 30 840 630'
    $noOrderNorFocus = 0x0014
    [void][Vaelik.Native]::SetWindowPos($window, [IntPtr]::Zero, 60, 50, 810, 610, $noOrderNorFocus)
    Wait-Until 'the new place kept' 10 {
        # WM_EXITSIZEMOVE: the mouse lets go of it.
        [void][Vaelik.Native]::SendMessageW($window, 0x0232, [IntPtr]::Zero, [IntPtr]::Zero)
        "$(Get-Place)" -eq '60 50 810 610 0'
    }
    $moved.Kill()
    $moved.WaitForExit()
    $moved = Start-App
    Assert-At (Wait-Window $moved) '60 50 870 660'
    $moved.Kill()
    $moved.WaitForExit()

    Write-Host 'Left maximized on a monitor that is gone'
    Set-Place (ConvertTo-Place 30000, 200, 800, 600, 1)
    $window = Wait-Window (Start-App)
    Wait-Until 'the window maximized' 10 { [Vaelik.Native]::IsZoomed($window) }
    # It leaves once the first is done opening: then what happens to it counts.
    Assert-SecondLeaves
    if (-not [Vaelik.Native]::IsZoomed($window)) { throw 'A second start took the window out of maximized' }
    [void][Vaelik.Native]::ShowWindow($window, $restore)
    Wait-Until 'the window kept as not maximized' 10 { @(Get-Place)[4] -eq 0 }
    Assert-Inside $window
    $kept = @(Get-Place)
    if ($kept[2] -ne 800 -or $kept[3] -ne 600) { throw "Kept as $kept" }
} catch {
    Get-Process -Name vaelik -ErrorAction SilentlyContinue |
        Format-Table Id, MainWindowTitle, MainWindowHandle, Responding | Out-Host
    $crashes = @{ LogName = 'Application'; ProviderName = 'Application Error'; StartTime = (Get-Date).AddMinutes(-10) }
    Get-WinEvent -FilterHashtable $crashes -MaxEvents 5 -ErrorAction SilentlyContinue |
        Format-List TimeCreated, Message | Out-Host
    throw
} finally {
    $started | Where-Object { -not $_.HasExited } | ForEach-Object { $_.Kill() }
}
