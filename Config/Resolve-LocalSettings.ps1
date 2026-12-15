# RimWorld RuntimeTestRunner
# Author: Harrow Krodarius

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet(
        "GameDirectory",
        "OriginalDataDirectory",
        "HarmonyAssemblyPath"
    )]
    [string]$Name
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

$Path = Join-Path $PSScriptRoot "local-settings.json"

if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    exit 0
}

$Settings = Get-Content `
    -LiteralPath $Path `
    -Raw `
    -Encoding UTF8 |
    ConvertFrom-Json

if ($Settings.SchemaVersion -ne 1) {
    throw "Unsupported local settings schema."
}

$Property = $Settings.PSObject.Properties[$Name]

if ($null -eq $Property) {
    throw "Missing local settings property: $Name"
}

if ($null -eq $Property.Value) {
    exit 0
}

if ($Property.Value -isnot [string]) {
    throw "Local settings property must be a string: $Name"
}

$Value = $Property.Value.Trim()

if ($Value.Contains("`r") -or $Value.Contains("`n")) {
    throw "Invalid multiline configuration path: $Name"
}

if ($Value) {
    [Console]::WriteLine($Value)
}
