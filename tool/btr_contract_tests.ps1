#Requires -Version 7.0
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/btr_contracts.ps1"
$repo = Split-Path $PSScriptRoot -Parent
function Expect-Rejection([string]$Reason, [scriptblock]$Action) {
    try { & $Action }
    catch {
        if (!$_.Exception.Message.StartsWith($Reason)) { throw }
        Write-Output "PASS rejected $($_.Exception.Message)"
        return
    }
    throw "Missed violation: $Reason"
}

$config = Get-Content "$PSScriptRoot/btr_upstream.json" -Raw | ConvertFrom-Json
Assert-BtrSource $config
foreach ($field in 'upstreamUrl','upstreamBranch','upstreamRemote','upstreamMirror','stableBranch','acceptedSource','developmentSource') {
    $bad = $config.psobject.Copy()
    $bad.$field = 'fork'
    Expect-Rejection "Unexpected BTR source: $field" { Assert-BtrSource $bad }
}
$gradle = Get-Content "$repo/android/app/build.gradle.kts" -Raw
Assert-BtrBuild $gradle
Expect-Rejection 'Unexpected DEV package' { Assert-BtrBuild ($gradle.Replace('".dev"', '".prod"')) }
Expect-Rejection 'Ambiguous DEV' { Assert-BtrBuild ($gradle.Replace('hasProperty("dev")','hasProperty("other")')) }

$package = 'com.example.piliplus.btr.experiment.dev'
$script:BtrTargetSerial = 'TEST_SERIAL'
$row = 'TEST_SERIAL device product:x model:25102PCBEG transport_id:1'
$other = 'another device model:SM-T720'
if ((Get-BtrTarget @($other,$row) $package) -cne 'TEST_SERIAL') { throw 'Wrong target' }
foreach ($badRow in $other, $row.Replace('device','offline'), $row.Replace('25102PCBEG','M2012K11AG'), $row.Replace('TEST_SERIAL','unknown')) {
    Expect-Rejection 'Missing, ambiguous' { Get-BtrTarget @($badRow) $package }
}
Expect-Rejection 'Missing, ambiguous' { Get-BtrTarget @($row,$row) $package }
Expect-Rejection 'Unexpected DEV package' { Get-BtrTarget @($row) 'com.example.piliplus' }

$imports = @("import 'package:PiliPlus/services/btr/network.dart';", "import '../btr/network.dart';", "export '../../services/btr/policy.dart';")
$controls = 'open','stop','seek','play','pause','setRate' | ForEach-Object { "player.$_();" }
$cases = $imports + $controls
foreach ($case in $cases) {
    Expect-Rejection 'Audio Sync must' { Assert-AudioBoundary $case }
}
$oldHits = @($cases | Where-Object { $_ -match 'package:PiliPlus/services/btr/' }).Count
Write-Output "Audio boundary mutations caught: legacy $oldHits/$($cases.Count), current $($cases.Count)/$($cases.Count)"
Assert-AudioBoundary "import 'settings.dart'; player.throwIfDisposed();"
& "$PSScriptRoot/audio_sync_verify.ps1" -RepositoryRoot $repo
