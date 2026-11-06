#Requires -Version 7.0
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$env:PUB_CACHE = Join-Path $repo '.toolchain/pub-cache'
$env:CI = 'true'
$flutter = Join-Path $repo '.toolchain/flutter/bin/flutter.bat'
$harness = Join-Path $repo '.dart_tool/audio-sync-tests'
New-Item -ItemType Directory -Path $harness -Force | Out-Null
# Run production module code and widgets without unrelated app native assets.
# This harness does not claim Android/native audio or physical lip-sync coverage.
$lock = Get-Content -Raw -LiteralPath (Join-Path $repo 'pubspec.lock')
function LockedVersion([string]$Name) {
    $match = [regex]::Match($lock, "(?ms)^  ${Name}:\r?\n.*?^    version: `"([^`"]+)`"")
    if (!$match.Success) { throw "Missing locked package version: $Name" }
    return $match.Groups[1].Value
}
$material = LockedVersion 'material_ui'
$hive = LockedVersion 'hive_ce'
@"
name: audio_sync_tests
publish_to: none
environment:
  sdk: '>=3.13.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
  material_ui: $material
  hive_ce: $hive
dev_dependencies:
  flutter_test:
    sdk: flutter
"@ | Set-Content -LiteralPath (Join-Path $harness 'pubspec.yaml') -Encoding utf8
Push-Location $harness
try {
    & $flutter pub get --offline
    if ($LASTEXITCODE) { throw 'Isolated Flutter dependencies unavailable in existing cache' }
    $configPath = Join-Path $harness '.dart_tool/package_config.json'
    $config = Get-Content -Raw -LiteralPath $configPath | ConvertFrom-Json
    $config.packages += [pscustomobject]@{
        name = 'PiliPlus'
        rootUri = [Uri]::new($repo + '/').AbsoluteUri
        packageUri = 'lib/'
        languageVersion = '3.13'
    }
    $config | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $configPath -Encoding utf8
    & $flutter test --no-pub --reporter expanded (Join-Path $repo 'test/audio_sync')
    exit $LASTEXITCODE
} finally { Pop-Location }
