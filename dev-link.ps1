# Links this repo's mod folders into the game's UE4SS Mods folder with directory
# junctions (no admin needed), so edits here are live in the game. With UE4SS hot
# reload on, press Ctrl+R in game to reload all mods.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File .\dev-link.ps1            # link every mod
#   powershell -ExecutionPolicy Bypass -File .\dev-link.ps1 -Mod Foo   # link one mod
#   powershell -ExecutionPolicy Bypass -File .\dev-link.ps1 -Unlink    # remove the links
#   powershell -ExecutionPolicy Bypass -File .\dev-link.ps1 -Status    # show what is linked
#
# Game folder, first found: -GamePath, $env:CRAB_CHAMPIONS_DIR, the .gamepath file in
# this folder (one line, gitignored), then the default Steam library.
#
# A real (non-linked) copy already in Mods is moved to ue4ss\ModBackups\ first, never deleted.
# Also links ue4ss\Mods\shared to .ue4ss-shared here, so the Lua language server
# (.luarc.json) sees UE4SS's type definitions.

param(
    [string]$Mod,
    [string]$GamePath,
    [switch]$Unlink,
    [switch]$Status
)

$ErrorActionPreference = "Stop"
$repoRoot = $PSScriptRoot

function Write-Log($level, $message) { Write-Host "[$level] $message" }

function Resolve-GamePath {
    if ($GamePath) { return $GamePath }
    if ($env:CRAB_CHAMPIONS_DIR) { return $env:CRAB_CHAMPIONS_DIR }
    $gamePathFile = Join-Path $repoRoot ".gamepath"
    if (Test-Path $gamePathFile) { return (Get-Content $gamePathFile -TotalCount 1).Trim() }
    return "C:\Program Files (x86)\Steam\steamapps\common\Crab Champions"
}

function Test-IsLink($path) {
    $item = Get-Item $path -Force -ErrorAction SilentlyContinue
    return $item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
}

function Get-LinkTarget($path) {
    $target = (Get-Item $path -Force).Target
    if ($target -is [array]) { $target = $target[0] }
    return "$target"
}

function Remove-Link($path) {
    # Deletes the junction only; the folder it points to is untouched.
    [System.IO.Directory]::Delete($path, $false)
}

$game = Resolve-GamePath
$ue4ssFolder = Join-Path $game "CrabChampions\Binaries\Win64\ue4ss"
$modsFolder = Join-Path $ue4ssFolder "Mods"
if (-not (Test-Path $modsFolder)) {
    Write-Log "ERROR" "UE4SS Mods folder not found under '$game'."
    Write-Log "INFO" "Put the Crab Champions folder in .gamepath, set CRAB_CHAMPIONS_DIR, or pass -GamePath."
    exit 1
}

# A mod is any top-level folder holding scripts\main.lua (same rule as build-release.ps1).
$availableMods = Get-ChildItem $repoRoot -Directory |
    Where-Object { Test-Path (Join-Path $_.FullName "scripts\main.lua") } |
    Select-Object -ExpandProperty Name

if ($Mod) {
    if ($availableMods -notcontains $Mod) {
        Write-Log "ERROR" "'$Mod' is not a mod folder in this repo. Available: $($availableMods -join ', ')"
        exit 1
    }
    $mods = @($Mod)
} else {
    $mods = $availableMods
}

if ($Status) {
    foreach ($name in $availableMods) {
        $installed = Join-Path $modsFolder $name
        if (Test-IsLink $installed) { Write-Log "LINK" "$name -> $(Get-LinkTarget $installed)" }
        elseif (Test-Path $installed) { Write-Log "COPY" "$name is a separate copy in the game, not linked" }
        else { Write-Log "NONE" "$name is not installed" }
    }
    exit 0
}

foreach ($name in $mods) {
    $source = Join-Path $repoRoot $name
    $installed = Join-Path $modsFolder $name

    if ($Unlink) {
        if (Test-IsLink $installed) { Remove-Link $installed; Write-Log "OK" "Unlinked $name" }
        else { Write-Log "INFO" "$name is not linked, left alone" }
        continue
    }

    if (Test-IsLink $installed) {
        if ((Get-LinkTarget $installed) -eq $source) { Write-Log "OK" "$name already linked"; continue }
        Remove-Link $installed
    } elseif (Test-Path $installed) {
        $backupFolder = Join-Path $ue4ssFolder "ModBackups"
        New-Item -ItemType Directory -Path $backupFolder -Force | Out-Null
        $backup = Join-Path $backupFolder ("$name-" + (Get-Date -Format "yyyyMMdd-HHmmss"))
        Move-Item $installed $backup
        Write-Log "WARN" "Moved the existing $name copy to ModBackups\$(Split-Path $backup -Leaf)"
    }

    New-Item -ItemType Junction -Path $installed -Target $source | Out-Null
    Write-Log "OK" "Linked $name"
    if (-not (Test-Path (Join-Path $source "enabled.txt"))) {
        Write-Log "WARN" "$name has no enabled.txt, so UE4SS loads it only if mods.txt lists it"
    }
}

# Type definitions for the Lua language server.
$sharedLink = Join-Path $repoRoot ".ue4ss-shared"
$sharedSource = Join-Path $modsFolder "shared"
if ($Unlink -and -not $Mod) {
    if (Test-IsLink $sharedLink) { Remove-Link $sharedLink; Write-Log "OK" "Unlinked .ue4ss-shared" }
} elseif (-not $Unlink -and -not (Test-Path $sharedLink) -and (Test-Path $sharedSource)) {
    New-Item -ItemType Junction -Path $sharedLink -Target $sharedSource | Out-Null
    Write-Log "OK" "Linked .ue4ss-shared (UE4SS Lua types)"
}
