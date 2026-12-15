# GrimWorld external development tools
# Author: Harrow Krodarius
#
# Classifies explicitly reviewed environment errors.
# Unknown errors remain blocking.

function Get-KnownLogError {

    param(
        [Parameter(Mandatory = $true)]
        [string]$Line,

        [Parameter(Mandatory = $true)]
        [string]$ProfileName,

        [Parameter(Mandatory = $true)]
        [string[]]$ActivePackages,

        [Parameter(Mandatory = $true)]
        $Allowlist
    )

    # Only classify actual Verse ERROR log messages.
    # Do not suppress stack traces or arbitrary matching text.
    $Match = [regex]::Match(
        $Line,
        '^\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2}(?:\.\d+)?\s+ERROR\s+\[Verse\]\s+(?<Message>.+)$'
    )

    if (-not $Match.Success) {
        return $null
    }

    $Message = $Match.Groups["Message"].Value.Trim()

    foreach ($Entry in $Allowlist.Entries) {

        if (-not [string]::Equals(
                $Message,
                [string]$Entry.Message,
                [StringComparison]::Ordinal
            )) {
            continue
        }

        if (@($Entry.AllowedProfiles) -notcontains $ProfileName) {
            continue
        }

        $ExcludedPackageActive = $false

        foreach ($Package in $Entry.ExcludedActivePackages) {

            if ($ActivePackages -contains $Package) {
                $ExcludedPackageActive = $true
                break
            }
        }

        if ($ExcludedPackageActive) {
            continue
        }

        return $Entry
    }

    return $null
}

function Read-KnownLogErrorAllowlist {

    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Known-error configuration missing: $Path"
    }

    $Allowlist = Get-Content `
        -LiteralPath $Path `
        -Raw |
        ConvertFrom-Json

    if ($Allowlist.SchemaVersion -ne 1) {
        throw "Unsupported known-error configuration schema."
    }

    $SeenIds = @{}

    foreach ($Entry in $Allowlist.Entries) {

        if ([string]::IsNullOrWhiteSpace($Entry.Id) -or
            [string]::IsNullOrWhiteSpace($Entry.Message) -or
            [string]::IsNullOrWhiteSpace($Entry.Reason) -or
            [string]::IsNullOrWhiteSpace($Entry.Evidence) -or
            [string]::IsNullOrWhiteSpace($Entry.ReviewedDate)) {

            throw "Incomplete known-error configuration entry."
        }

        if ($SeenIds.ContainsKey($Entry.Id)) {
            throw "Duplicate known-error identifier: $($Entry.Id)"
        }

        if (@($Entry.AllowedProfiles).Count -eq 0) {
            throw "Known error must specify allowed profiles."
        }

        $SeenIds[$Entry.Id] = $true
    }

    return $Allowlist
}
