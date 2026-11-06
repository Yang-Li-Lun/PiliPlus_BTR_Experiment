#Requires -Version 7.0
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
# Upstream merge tripwires only. Semantic, widget and native/device validation
# remain separate; string presence is not proof that the feature works.
$checks = @{
    'lib/services/audio_sync/settings.dart' = @('audioSyncDefaultMsV1', 'minMs = -2000', 'maxMs = 2000', 'stepMs = 50')
    'lib/services/audio_sync/controller.dart' = @('class AudioSyncMemory', 'selectMedia', 'audio-delay', 'saveDefault', 'audioSyncMediaKey')
    'lib/services/audio_sync/playback.dart' = @('mpv_set_property_string', 'result < 0', 'onLoadHooks.add', 'state.detach')
    'lib/services/audio_sync/widgets.dart' = @('音畫同步調整', '儲存目前值為預設', 'AudioSyncIndicator', 'IgnorePointer')
    'lib/plugin/pl_player/controller.dart' = @('audioSync.selectMedia', 'audioSync.attach\(player\)', 'audioSync.dispose')
    'lib/plugin/pl_player/view/view.dart' = @('AudioSyncIndicator')
    'lib/pages/video/widgets/header_control.dart' = @('showAudioSyncDialog')
    'lib/pages/setting/models/play_settings.dart' = @('AudioSyncSettingsPage')
    'test/audio_sync/controller_test.dart' = @('Hive disk reopen', 'full controller recreation')
    'test/audio_sync/widgets_test.dart' = @('dialog scrolls without overflow', 'buttons and slider apply live')
}
foreach ($file in $checks.Keys) {
    $content = Get-Content -LiteralPath (Join-Path $repo $file) -Raw
    foreach ($pattern in $checks[$file]) {
        if ($content -notmatch $pattern) { throw "Audio Sync structural check failed: $file / $pattern" }
    }
}
Get-ChildItem -LiteralPath (Join-Path $repo 'lib/services/audio_sync') -Filter '*.dart' | ForEach-Object {
    if ((Get-Content -LiteralPath $_.FullName -Raw) -match "package:PiliPlus/services/btr/") {
        throw "Audio Sync must not depend on BTR: $($_.Name)"
    }
}
Write-Output 'Audio Sync structural checks PASS; run tool/audio_sync_test.ps1 and review lifecycle wiring after upstream merges.'
