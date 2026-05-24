#Requires -RunAsAdministrator

<#
.SYNOPSIS
    Changes the local RustDesk ID on Windows.

.PARAMETER Mode
    hostname  Sets the ID to the machine's computer name.
    random    Generates a valid 9-digit random ID (no leading zero).
    custom    Prompts for a user-defined ID, or accepts one via -CustomId.

.PARAMETER CustomId
    ID to use when Mode is 'custom'. If omitted, you are prompted interactively.

.EXAMPLE
    .\RustDesk-ID-Changer.ps1 -Mode hostname
    .\RustDesk-ID-Changer.ps1 -Mode random
    .\RustDesk-ID-Changer.ps1 -Mode custom -CustomId MyLabPC01
    powershell -ExecutionPolicy Bypass -File .\RustDesk-ID-Changer.ps1 -Mode hostname
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('hostname', 'random', 'custom')]
    [string]$Mode,

    [Parameter()]
    [string]$CustomId
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ── Output helper ────────────────────────────────────────────────────────────

function Write-Status {
    param(
        [Parameter(Mandatory)]
        [string]$Message,
        [ValidateSet('Info', 'OK', 'Warn', 'Fail')]
        [string]$Level = 'Info'
    )
    $map = @{
        Info = @{ Color = 'Gray';   Tag = ' .. ' }
        OK   = @{ Color = 'Green';  Tag = ' OK ' }
        Warn = @{ Color = 'Yellow'; Tag = ' !! ' }
        Fail = @{ Color = 'Red';    Tag = 'ERR ' }
    }
    $e = $map[$Level]
    Write-Host "  [$($e.Tag)]  $Message" -ForegroundColor $e.Color
}

# ── Discovery ────────────────────────────────────────────────────────────────

function Find-RustDeskInstall {
    $keys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\RustDesk',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\RustDesk',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\RustDesk'
    )

    foreach ($key in $keys) {
        try {
            $prop = Get-ItemProperty -Path $key -Name InstallLocation -ErrorAction Stop
            $path = $prop.InstallLocation.TrimEnd('\')
            if (Test-Path (Join-Path $path 'rustdesk.exe')) {
                return $path
            }
        } catch {
            # registry key absent — try next
        }
    }

    $default = 'C:\Program Files\RustDesk'
    if (Test-Path (Join-Path $default 'rustdesk.exe')) {
        return $default
    }

    return $null
}

function Find-TomlPath {
    # Service-account profile is authoritative when RustDesk runs as a service
    $candidates = @(
        'C:\Windows\ServiceProfiles\LocalService\AppData\Roaming\RustDesk\config\RustDesk.toml',
        (Join-Path $env:APPDATA 'RustDesk\config\RustDesk.toml')
    )

    foreach ($path in $candidates) {
        if (Test-Path $path) {
            return $path
        }
    }

    return $null
}

# ── ID operations ─────────────────────────────────────────────────────────────

function Get-CurrentId {
    param([string]$TomlPath)

    $raw = [System.IO.File]::ReadAllText($TomlPath)
    if ($raw -match "(?m)^id\s*=\s*'([^']*)'") {
        return $Matches[1]
    }
    return $null
}

function New-RandomId {
    # First digit must be 1-9 to avoid a leading zero
    $first = Get-Random -Minimum 1 -Maximum 10
    $rest  = -join (1..8 | ForEach-Object { Get-Random -Minimum 0 -Maximum 10 })
    return "$first$rest"
}

function Set-RustDeskId {
    param(
        [string]$TomlPath,
        [string]$NewId
    )

    $raw = [System.IO.File]::ReadAllText($TomlPath)

    if ($raw -notmatch "(?m)^id\s*=\s*'[^']*'") {
        throw "Could not locate 'id' key in: $TomlPath"
    }

    $updated = $raw -replace "(?m)^id\s*=\s*'[^']*'", "id = '$NewId'"

    $utf8NoBom = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText($TomlPath, $updated, $utf8NoBom)
}

# ── Service control ──────────────────────────────────────────────────────────

function Stop-RustDeskAll {
    param([string]$InstallPath)

    try {
        $svc = Get-Service -Name 'RustDesk' -ErrorAction Stop
        if ($svc.Status -ne 'Stopped') {
            Write-Status 'Stopping RustDesk service...'
            Stop-Service -Name 'RustDesk' -Force -ErrorAction Stop
        }
    } catch {
        Write-Status 'RustDesk service not found or already stopped.' -Level Warn
    }

    if (Get-Process -Name 'rustdesk' -ErrorAction SilentlyContinue) {
        Write-Status 'Terminating rustdesk.exe...'
        $null = taskkill /im rustdesk.exe /f 2>&1
        Start-Sleep -Milliseconds 800
    }
}

function Start-RustDeskAll {
    param([string]$InstallPath)

    try {
        Start-Service -Name 'RustDesk' -ErrorAction Stop
        Write-Status 'RustDesk service started.' -Level OK
    } catch {
        Write-Status "Could not start RustDesk service: $_" -Level Warn
    }

    $exe = Join-Path $InstallPath 'rustdesk.exe'
    if (Test-Path $exe) {
        Start-Process -FilePath $exe -ArgumentList '--tray' -WindowStyle Hidden
        Write-Status 'RustDesk tray launched.' -Level OK
    }
}

# ── Entry point ──────────────────────────────────────────────────────────────

Write-Host ''
Write-Host '  RustDesk ID Changer' -ForegroundColor White
Write-Host '  ────────────────────────────────────────' -ForegroundColor DarkGray
Write-Host ''

$installPath = Find-RustDeskInstall
if (-not $installPath) {
    Write-Status 'RustDesk installation not found. Install it first.' -Level Fail
    exit 1
}

$tomlPath = Find-TomlPath
if (-not $tomlPath) {
    Write-Status 'RustDesk.toml not found. Launch RustDesk once to generate the config.' -Level Fail
    exit 1
}

Write-Status "Install : $installPath"
Write-Status "Config  : $tomlPath"
Write-Host ''

$currentId = Get-CurrentId -TomlPath $tomlPath
if (-not $currentId) {
    Write-Status "Could not read current ID from $tomlPath" -Level Fail
    exit 1
}

# Resolve the new ID based on mode
switch ($Mode) {
    'hostname' {
        $newId = $env:COMPUTERNAME
    }
    'random' {
        $newId = New-RandomId
    }
    'custom' {
        if (-not $CustomId) {
            $CustomId = Read-Host '  New ID (min 6 chars, alphanumeric)'
        }
        if ($CustomId.Length -lt 6) {
            Write-Status 'ID must be at least 6 characters.' -Level Fail
            exit 1
        }
        if ($CustomId -notmatch '^[a-zA-Z0-9]+$') {
            Write-Status 'ID must contain only letters and digits.' -Level Fail
            exit 1
        }
        $newId = $CustomId
    }
}

Write-Host "  Before : $currentId" -ForegroundColor DarkGray
Write-Host "  After  : $newId"     -ForegroundColor Cyan
Write-Host ''

Stop-RustDeskAll -InstallPath $installPath

try {
    Set-RustDeskId -TomlPath $tomlPath -NewId $newId
    Write-Status 'Config updated.' -Level OK
} catch {
    Write-Status "Failed to write config: $_" -Level Fail
    # Restart regardless — don't leave RustDesk killed on failure
    Start-RustDeskAll -InstallPath $installPath
    exit 1
}

Start-RustDeskAll -InstallPath $installPath

Write-Host ''
Write-Host "  ID changed: $currentId  -->  $newId" -ForegroundColor Green
Write-Host ''
