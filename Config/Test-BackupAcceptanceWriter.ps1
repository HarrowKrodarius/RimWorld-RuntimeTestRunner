Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
foreach ($Name in @('BackupStore','BackupObjects','BackupSnapshots','BackupRecovery','BackupReferences','BackupOutcomes','BackupOperationLock','BackupStartup')) { . (Join-Path $PSScriptRoot ($Name+'.ps1')) }
$RunnerRoot=Split-Path -Parent $PSScriptRoot
$Tokens=$null; $Errors=$null
$Ast=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $RunnerRoot 'Run-RuntimeTest.ps1'),[ref]$Tokens,[ref]$Errors)
if (@($Errors).Count -ne 0) { throw 'Runtime source parse failed.' }
foreach ($Name in @('Write-Utf8File','Write-JsonFile')) {
    $Nodes=@($Ast.FindAll({param($Node) $Node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $Node.Name -ceq $Name},$false))
    if ($Nodes.Count -ne 1) { throw "Expected exactly one actual writer: $Name" }
    . ([scriptblock]::Create($Nodes[0].Extent.Text))
    Write-Host "[PASS] Loaded actual writer: $Name"
}
$Utf8NoBom=New-Object System.Text.UTF8Encoding($false)
$Parent=Assert-BackupPathSafe (Join-Path $RunnerRoot 'Local/BackupStoreTests')
$TestRoot=Assert-BackupPathSafe (Join-Path $Parent ([Guid]::NewGuid().ToString('N')))
New-Item -ItemType Directory -Path $TestRoot -Force | Out-Null
$Store=Join-Path $TestRoot 'Store'; $Runs=Join-Path $TestRoot 'Runs'; $Config=Join-Path $TestRoot 'Config'; $Saves=Join-Path $TestRoot 'Saves'
New-Item -ItemType Directory -Path $Runs,$Config,$Saves | Out-Null
[IO.File]::WriteAllText((Join-Path $Config 'a.txt'),'shared')
$script:Passed=0
function Check([string]$Label,[bool]$Condition) { if (-not $Condition) { throw "Test failed: $Label" }; $script:Passed++; Write-Host "[PASS] $Label" }
$Detail='Unicode '+[char]0x00e9+' '+[char]0x65e5+[char]0x672c+' "quoted"'+"`nsecond line"
Invoke-BackupOperationLocked -LockName ('GrimWorldRuntimeTestRunner-Test-'+[Guid]::NewGuid().ToString('N')) -Operation {
    $null=Initialize-BackupStore $Store
    foreach ($Pass in @($true,$false)) {
        $Id=[Guid]::NewGuid().ToString('N')
        $null=New-BackupSnapshot $Store $Id $Config @(Get-BackupSourceTree $Config) $Saves @(Get-BackupSourceTree $Saves)
        $Dir=Join-Path $Runs $Id
        New-Item -ItemType Directory -Path $Dir | Out-Null
        $Report=[ordered]@{RunId=$Id;Profile='Synthetic';Check='startup-only';CompletedUtc=[DateTime]::UtcNow.ToString('O');Passed=$Pass;GameStarted=$true;GameExited=$true;ForcedShutdown=$false;DetectedLogErrorCount=0;UnexpectedLogErrorCount=0;KnownLogErrors=@();ProtectedDirectories=@([PSCustomObject]@{Id='module';Label='Synthetic module';RelativePath='Mods/Synthetic'});ExpectedModuleLocations=@([PSCustomObject]@{PackageId='synthetic.module';RelativePath='Mods/Synthetic'});Results=@([PSCustomObject]@{Name='Synthetic';Passed=$Pass;Details=$Detail})}
        $Path=Join-Path $Dir 'acceptance.json'
        Write-JsonFile $Path $Report
        $Bytes=[IO.File]::ReadAllBytes($Path)
        $Read=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($Path,$Utf8NoBom))
        $Outcome=Complete-BackupRunReference $Store $Runs $Id
        $Expected=if ($Pass) { 'Passed' } else { 'Failed' }
        Check "Actual writer finalizes $Expected" ($Outcome.RunOutcome -ceq $Expected)
        Check "UTF8 without BOM and digest match ($Expected)" ($Bytes.Length -gt 3 -and $Bytes[0] -eq 123 -and $Outcome.AcceptanceSha256 -ceq (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant())
        Check "Unicode result preserved ($Expected)" ($Read.Results[0].Details -ceq $Detail)
        Check "Nested protection metadata preserved ($Expected)" ($Read.ProtectedDirectories[0].RelativePath -ceq 'Mods/Synthetic' -and $Read.ExpectedModuleLocations[0].PackageId -ceq 'synthetic.module')
    }
    Assert-BackupStartupReady $Store $Runs
    Check 'Startup accepts both actual writer outcomes' $true
}
Write-Host "Acceptance writer tests passed: $script:Passed"
Write-Host "Synthetic evidence: $TestRoot"
if ($script:Passed -ne 9) { throw 'Unexpected assertion count.' }
