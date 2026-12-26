#Requires -Version 7.0
param(
    [Parameter(Mandatory)][string]$BtrRef,
    [Parameter(Mandatory)][string]$UpstreamRef,
    [string]$RepositoryRoot = (Split-Path $PSScriptRoot -Parent)
)
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path -LiteralPath $RepositoryRoot).Path
function InvokeRepoGit([string[]]$Arguments) {
    $output = @(& git -C $repo @Arguments)
    if ($LASTEXITCODE) { throw "git failed: $($Arguments -join ' ')" }
    return $output
}
foreach ($ref in @($BtrRef, $UpstreamRef)) {
    & git -C $repo merge-base --is-ancestor $ref HEAD
    if ($LASTEXITCODE) { throw "Missing candidate ancestry: $ref" }
}
$base = @(InvokeRepoGit @('merge-base', $BtrRef, $UpstreamRef))[0]
$scope = @('lib', 'android', 'test/btr', 'test/audio_sync', 'pubspec.yaml', 'pubspec.lock', 'third_party/BTR-LICENSE.txt')
if (@(InvokeRepoGit (@('status', '--porcelain', '--') + $scope)).Count) {
    throw 'Commit candidate code and locked dependencies before checking the merged tree'
}
$custom = @(InvokeRepoGit (@('diff', '--no-renames', '--name-only', $base, $BtrRef, '--') + $scope))
$upstream = @(InvokeRepoGit @('diff', '--no-renames', '--name-only', $base, $UpstreamRef))
$changed = @(InvokeRepoGit @('diff', '--no-renames', '--name-only', $BtrRef, 'HEAD'))
$shared = @()
$identical = 0
foreach ($file in $custom) {
    if ($file -in $upstream) { $shared += $file; continue }
    if ($file -cin $changed) { throw "Unexplained change to BTR file untouched by upstream: $file" }
    $identical++
}
# Structural tripwires, not semantic/device acceptance. Review shared files and run tests.
$checks = @{
    'lib/services/btr/scheduler.dart'=@('resourceLimit = 16;', 'class BtrAdaptive', 'pieceSizeFor\(', 'windowBytes', 'videoDepth')
    'lib/services/btr/transport.dart'=@('class BtrTransport', 'BtrNetwork.validate', 'close\(', 'void prime\(', 'void preview\(', 'isNextGap\(\)', 'adaptive\.pieceSizeFor\(', 'adaptive\.resetDemand\(\)')
    'lib/services/btr/network.dart'=@('HttpHeaders.ifRangeHeader', 'static int validate')
    'lib/services/btr/policy.dart'=@('ali', 'BtrMode')
    'lib/services/btr/settings.dart'=@('btrSettingsV2', '128')
    'lib/services/btr/playback.dart'=@('BtrPlayback', 'prepare\(', 'close\(', 'BtrBufferPlan\(', '_syncBuffer\(player, rate, duration\)', 'adaptive\.demand\(', 'videoAhead: videoAhead', 'audioAhead: audioAhead')
    'lib/services/btr/buffer_plan.dart'=@('class BtrBufferPlan', 'targetSeconds', 'refillSeconds', 'forwardMiB', 'applyChecked', 'refillAt')
    'lib/services/btr/read_recovery.dart'=@('shouldUnpause', 'canDrain\(')
    'lib/services/btr/source_prefetch.dart'=@('class BtrSourcePrefetch', 'prime\(', 'take\(')
    'lib/services/btr/native_property.dart'=@('frameProgress', 'VideoOutput')
    'lib/services/btr/player_integration.dart'=@('_seekWithIntent\(', 'session\?\.seek', 'retirePlayerRequests', '_resumeAfterSeek', 'shouldUnpause', 'BtrNativeProperty.frameProgress', '_retryFailedBtrSource', '_seekIntent.stalled\(', '_primeBtrSource', 'recovery.canDrain\(')
    'lib/services/btr/video_detail_integration.dart'=@('_renewBtrPlayback\(', '_canDeferQualities\(', '_supplementVideoQualities\(', '_dashUrl\(')
    'lib/pages/setting/pages/btr_experiment.dart'=@('Btr', '線程')
    'lib/pages/setting/widgets/btr_monitor.dart'=@('Btr', 'Timer')
    'lib/pages/setting/models/play_settings.dart'=@('BtrExperimentPage')
    'lib/pages/video/widgets/header_control.dart'=@('BtrExperimentPage')
    'lib/pages/video/controller.dart'=@('video_detail_integration.dart', 'primeBtrSource:', '_ownsPlayer', 'videoCandidates:', 'audioCandidates:', 'videoBitrate:', 'audioBitrate:', '_renewBtrPlayback\(', '_canDeferQualities\(', 'unawaited\(_supplementVideoQualities')
    'lib/plugin/pl_player/controller.dart'=@('player_integration.dart', 'BtrPlayback.prepare', '_taskScope.close', 'previousBtr\?\.close', '_seekWithIntent\(', 'transport\?\.prime\(', 'transport\?\.preview\(', 'session\?\.nativeBuffer', '_checkBtrPlayback\(session\)')
    'lib/plugin/pl_player/models/data_source.dart'=@('videoCandidates', 'audioCandidates', 'videoBitrate', 'audioBitrate')
    'lib/plugin/pl_player/widgets/bottom_control.dart'=@('previewSeek\(')
    'lib/services/playback_source_sequence.dart'=@('class PlaybackSourceSequence', 'runCurrent')
    'lib/services/playback_seek_intent.dart'=@('class PlaybackSeekIntent', 'sourceOpened')
    'lib/services/audio_session.dart'=@('btrRecoveryPending')
    'lib/services/btr/proxy_capacity.dart'=@('activeLimit = 4;', 'responseLimit = 8;')
    'lib/plugin/pl_player/view/view.dart'=@('BtrMonitor', 'previewSeek\(', 'btrPlaybackIntentRevision')
    'lib/services/audio_handler.dart'=@('onTaskRemoved', 'PlaybackTaskScope.closeAll')
    'lib/pages/audio/base_controller.dart'=@('PlaybackTaskScope', 'beginPlayback\(', '_taskScope.acquire', 'disposePlaybackPlayer', '_taskScope.close')
    'lib/services/playback_task_scope.dart'=@('class PlaybackTaskScope', 'closeAll')
    'lib/services/player_disposal.dart'=@('disposePlaybackPlayer')
    'android/app/src/main/kotlin/com/example/piliplus/MainActivity.kt'=@('AudioServicePlugin.getFlutterEngine', 'FlutterActivity', 'BtrDiagnosticsExport')
    'android/app/build.gradle.kts'=@('com.example.piliplus.btr.experiment', 'PiliPlus BTR DEV', 'applicationIdSuffix = "\.dev"')
    'android/build.gradle.kts'=@('project\(":media_kit_video"\)', 'exclude\("com/alexmercerind/media_kit_video/VideoOutput.java"\)', 'dir\("media-kit-video"\)', 'dependsOn\(sources\)')
    'android/app/proguard-rules.pro'=@('VideoOutput.*frameProgress')
    'android/media-kit-video/com/alexmercerind/media_kit_video/VideoOutput.java'=@('listener\.onFrameAvailable\(texture\)', 'static long frameProgress\(long')
    'android/app/src/main/AndroidManifest.xml'=@('btr_network_security')
}
foreach ($file in $checks.Keys) {
    $content = Get-Content -LiteralPath (Join-Path $repo $file) -Raw
    foreach ($pattern in $checks[$file]) {
        if ($content -notmatch $pattern) { throw "BTR structural check failed: $file / $pattern" }
    }
}
# Compare the pinned Git commit of each native dependency in its own
# lockfile stanza. A match elsewhere in the lockfile cannot satisfy this guard.
$lock = Get-Content -LiteralPath (Join-Path $repo 'pubspec.lock') -Raw
$pins = @{
    media_kit = '73771ec38176be2d984a3049c28177bce23b54a0'
    media_kit_libs_android_video = '73771ec38176be2d984a3049c28177bce23b54a0'
    media_kit_video = '42ad16c34cd16ddc65f99cf2135aa6b5698dfb20'
}
foreach ($name in $pins.Keys) {
    $block = [regex]::Match($lock, "(?ms)^  $name\:\s*?\r?\n.*?(?=^  \S|^\S|\z)").Value
    if ($block -cnotmatch "(?m)^      resolved-ref: [\x22']?$($pins[$name])[\x22']?\r?$") {
        throw "Review the Android VideoOutput override and native playback contracts before updating $name"
    }
}
Write-Output "Custom files unchanged from source: $identical"
Write-Output "Shared integration files requiring code review: $($shared -join ', ')"
& (Join-Path $PSScriptRoot 'audio_sync_verify.ps1') -RepositoryRoot $repo
Write-Output 'BTR structural checks PASS; run Dart tests, analysis and APK validation; device acceptance remains UNRESOLVED.'
