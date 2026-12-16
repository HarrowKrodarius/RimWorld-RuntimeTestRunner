# RimWorld RuntimeTestRunner
# Author: Harrow Krodarius
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
foreach ($Name in @('BackupStore','BackupObjects','BackupSnapshots','BackupRecovery')) { . (Join-Path $PSScriptRoot ($Name+'.ps1')) }
$Parent = Assert-BackupPathSafe (Join-Path (Split-Path -Parent $PSScriptRoot) 'Local/BackupStoreTests')
$TestRoot = Assert-BackupPathSafe (Join-Path $Parent ([Guid]::NewGuid().ToString('N')))
New-Item -ItemType Directory -Path $TestRoot -Force | Out-Null
$Store = Join-Path $TestRoot 'Store'; $Config = Join-Path $TestRoot 'Config'; $Saves = Join-Path $TestRoot 'Saves'
$null = Initialize-BackupStore $Store
New-Item -ItemType Directory -Path (Join-Path $Config 'Nested/Empty'),$Saves -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $Config 'Nested/a.txt'),'shared')
[IO.File]::WriteAllText((Join-Path $Saves 'b.txt'),'shared')
[IO.File]::WriteAllBytes((Join-Path $Saves 'zero'),[byte[]]@())
$CM = @(Get-BackupSourceTree $Config); $SM = @(Get-BackupSourceTree $Saves)
function New-Id { [Guid]::NewGuid().ToString('N') }
$Ref = New-BackupSnapshot $Store (New-Id) $Config $CM $Saves $SM
$Id = $Ref.SnapshotId
$script:Passed = 0
function Check([string]$Name,[bool]$Condition) { if (-not $Condition) { throw "Test failed: $Name" }; $script:Passed++; Write-Host "[PASS] $Name" }
function Reject([string]$Name,[scriptblock]$Operation,[string]$Reason) { $Message=''; try { $null = & $Operation } catch { $Message=$_.Exception.Message }; Check $Name ($Message -like $Reason) }
$null = Read-BackupSnapshot $Store $Id
Assert-BackupSnapshot $Store $Id
Check 'Snapshot and objects verified' $true
$R = New-Id
$Dest = Restore-BackupSnapshotIsolated $Store $Id $R
Assert-BackupSourceManifest (Join-Path $Dest 'original-config') $CM
Check 'Config reconstructed exactly' $true
Assert-BackupSourceManifest (Join-Path $Dest 'original-saves') $SM
Check 'Saves reconstructed exactly' $true
Check 'Empty directory restored' ([IO.Directory]::Exists((Join-Path $Dest 'original-config/Nested/Empty')))
Check 'Empty file restored' ((Get-Item -LiteralPath (Join-Path $Dest 'original-saves/zero')).Length -eq 0)
Check 'Completion recorded' ([IO.File]::Exists((Join-Path $Dest 'complete.json')))
[IO.File]::WriteAllText((Join-Path $Dest 'original-config/Nested/a.txt'),'changed')
Check 'Shared recovered file independent' ([IO.File]::ReadAllText((Join-Path $Dest 'original-saves/b.txt')) -ceq 'shared')
Assert-BackupSnapshot $Store $Id
Check 'Stored objects unaffected by restore edits' $true
Reject 'Existing destination rejected' { Restore-BackupSnapshotIsolated $Store $Id $R } '*already exists*'
Reject 'Unsafe recovery identifier rejected' { Restore-BackupSnapshotIsolated $Store $Id '../escape' } '*Invalid recovery identifier*'
Reject 'Invalid snapshot identifier rejected' { Read-BackupSnapshot $Store '../escape' } '*SHA256*'
$SnapshotPath = Resolve-BackupStorePath $Store ('Snapshots/'+$Id+'.json')
$Text = [IO.File]::ReadAllText($SnapshotPath)
function Publish-TestMetadata([string]$Text) { $Hash=Get-BackupTextDigest $Text; Write-BackupImmutableText $Store ('Snapshots/'+$Hash+'.json') $Text; return $Hash }
$Bad = Publish-TestMetadata ($Text.Replace('"SchemaVersion":1','"SchemaVersion":2'))
Reject 'Unsupported schema rejected' { Read-BackupSnapshot $Store $Bad } '*Invalid snapshot schema*'
$Bad = Publish-TestMetadata ($Text.Replace('Nested/a.txt','../a.txt'))
Reject 'Traversal rejected' { Read-BackupSnapshot $Store $Bad } '*Invalid backup path segment*'
$Bad = Publish-TestMetadata ($Text.Replace('Nested/a.txt','Missing/a.txt'))
Reject 'Missing parent rejected' { Read-BackupSnapshot $Store $Bad } '*Missing snapshot parent*'
$Bad = Publish-TestMetadata ($Text.Replace('Nested/a.txt','Nested/Empty'))
Reject 'Directory file collision rejected' { Read-BackupSnapshot $Store $Bad } '*Duplicate snapshot path*'
$Bad = Publish-TestMetadata (' '+$Text)
Reject 'Noncanonical metadata rejected' { Read-BackupSnapshot $Store $Bad } '*Noncanonical*'
$Tree = Read-BackupSnapshot $Store $Id
$Object = Get-BackupObjectPath $Store $Tree.Roots[0].Files[0].Sha256
[IO.File]::WriteAllText($Object,'broken')
$Failed = New-Id
Reject 'Corrupt object blocks reconstruction' { Restore-BackupSnapshotIsolated $Store $Id $Failed } '*digest mismatch*'
Check 'Failed preflight creates no recovery directory' (-not [IO.Directory]::Exists((Join-Path $Store ('Recovery/'+$Failed))))
[IO.File]::Move($Object,($Object+'.preserved'))
Reject 'Missing object rejected' { Assert-BackupSnapshot $Store $Id } '*object missing*'
[IO.File]::WriteAllText($SnapshotPath,($Text+' '))
Reject 'Modified snapshot digest rejected' { Read-BackupSnapshot $Store $Id } '*Snapshot digest mismatch*'
Write-Host "Recovery tests passed: $script:Passed"
Write-Host "Synthetic evidence: $TestRoot"
if ($script:Passed -ne 20) { throw 'Unexpected recovery test count.' }
