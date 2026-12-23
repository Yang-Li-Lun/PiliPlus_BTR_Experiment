#Requires -Version 7.0
function Assert-BtrSource([pscustomobject]$Config) {
    $expected = @{
        upstreamUrl = 'https://github.com/bggRGjQaUbCoE/PiliPlus.git'
        upstreamBranch = 'main'
        upstreamRemote = 'upstream'
        upstreamMirror = 'codex/upstream-piliplus'
        stableBranch = 'codex/btr-stable'
        acceptedSource = 'refs/heads/codex/btr-accepted'
        developmentSource = 'refs/heads/codex/btr-development'
    }
    foreach ($key in $expected.Keys) {
        if ($Config.$key -isnot [string] -or $Config.$key -cne $expected[$key]) {
            throw "Unexpected BTR source: $key"
        }
    }
}

function Assert-BtrDevPackage([string]$Package) {
    if ($Package -cne 'com.example.piliplus.btr.experiment.dev') { throw 'Unexpected DEV package' }
}

function Assert-BtrBuild([string]$Gradle) {
    $base = [regex]::Matches($Gradle, '(?m)^\s*applicationId\s*=\s*"([^"]+)"\s*$')
    $dev = [regex]::Matches($Gradle, 'if\s*\(project\.hasProperty\("dev"\)\)\s*\{\s*applicationIdSuffix\s*=\s*"([^"]+)"')
    if ($base.Count -ne 1 -or $dev.Count -ne 1) { throw 'Ambiguous DEV applicationId' }
    Assert-BtrDevPackage ($base[0].Groups[1].Value + $dev[0].Groups[1].Value)
}

# Parse supplied adb devices -l output only. No ADB execution or authorization.
$script:BtrTargetSerial = $env:BTR_DEVICE_SERIAL
function Get-BtrTarget([string[]]$Devices, [string]$Package) {
    Assert-BtrDevPackage $Package
    if ($script:BtrTargetSerial -cnotmatch '^[A-Za-z0-9_-]+$') { throw 'Missing, ambiguous or unexpected POCO target' }
    $rows = @($Devices | Where-Object { $_ -cmatch "^$script:BtrTargetSerial(?:\s|$)" })
    if ($rows.Count -ne 1 -or $rows[0] -cnotmatch "^$script:BtrTargetSerial\s+device\s+.*\bmodel:25102PCBEG(?:\s|$)") {
        throw 'Missing, ambiguous or unexpected POCO target'
    }
    $script:BtrTargetSerial
}

function Assert-AudioBoundary([string]$Source) {
    if ($Source -match '(?ms)^\s*(?:import|export|part)\s+[^;]*?["''][^"'']*(?:/|["''])btr/' -or
        $Source -match '\.\s*(?:open|stop|seek|play|pause|setRate)\s*\(') {
        throw 'Audio Sync must not depend on BTR or control playback'
    }
}
