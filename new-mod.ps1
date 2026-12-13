# Creates a new mod folder from templates\NewMod.
# Usage: powershell -ExecutionPolicy Bypass -File .\new-mod.ps1 -Name MyNewMod [-Link]
#   -Link  also links it into the game's Mods folder (see dev-link.ps1).

param(
    [Parameter(Mandatory = $true)][string]$Name,
    [switch]$Link
)

$ErrorActionPreference = "Stop"
$repoRoot = $PSScriptRoot

function Write-Log($level, $message) { Write-Host "[$level] $message" }

# PascalCase: the release tag slug is derived from it (MyNewMod -> my-new-mod/v1.0.0).
if ($Name -cnotmatch '^[A-Z][A-Za-z0-9]+$') {
    Write-Log "ERROR" "Use a PascalCase name with letters and digits only, such as MyNewMod."
    exit 1
}

$templateFolder = Join-Path $repoRoot "templates\NewMod"
$modFolder = Join-Path $repoRoot $Name
if (Test-Path $modFolder) { Write-Log "ERROR" "$Name already exists."; exit 1 }

Copy-Item $templateFolder $modFolder -Recurse

$year = (Get-Date).Year
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
Get-ChildItem $modFolder -Recurse -File | ForEach-Object {
    $text = [System.IO.File]::ReadAllText($_.FullName)
    $newText = $text.Replace("__MOD_NAME__", $Name).Replace("__YEAR__", "$year")
    if ($newText -ne $text) { [System.IO.File]::WriteAllText($_.FullName, $newText, $utf8NoBom) }
}

$slug = ($Name -creplace '(?<=[a-z0-9])([A-Z])', '-$1').ToLower()
Write-Log "OK" "Created $Name\ (release tag prefix: $slug/v)"
Write-Log "INFO" "Next: fill in the TODOs in $Name\scripts\main.lua and $Name\README.md, and add it to the table in README.md."

if ($Link) { & (Join-Path $repoRoot "dev-link.ps1") -Mod $Name }
