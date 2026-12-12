part of '../../pages/video/controller.dart';

// Share the page's current media, language and query revision. Never keep
// another copy of its playback state across navigation or a source renewal.
extension _BtrVideoDetailIntegration on VideoDetailController {
  String _dashUrl(Iterable<String> urls, {bool isAudio = false}) {
    if (isAudio) {
      _btrAudioUrls = urls.toList(growable: false);
    } else {
      _btrVideoUrls = urls.toList(growable: false);
    }
    return VideoUtils.getCdnUrl(urls, isAudio: isAudio);
  }

  bool _canDeferQualities(PlayUrlModel source) {
    final video = source.dash?.video;
    final preferred = plPlayerController.cacheVideoQa;
    if (video == null || video.isEmpty || preferred == null) return false;
    final quality = min(preferred, video.first.id);
    final format = source.supportFormats?.firstWhereOrNull(
      (item) => item.quality == quality,
    );
    final codecs = format?.codecs;
    if (codecs == null || codecs.isEmpty) return false;
    final codec = VideoUtils.selectCodec(codecs, preferCodecs);
    return video.any(
      (item) =>
          item.id == quality &&
          item.playUrls.isNotEmpty &&
          item.codecs != null &&
          codec.codes.any(item.codecs!.startsWith),
    );
  }

  Future<void> _supplementVideoQualities(
    PlayUrlModel source,
    int quality,
    int revision,
  ) async {
    try {
      final result = await _getVideoUrl(quality);
      if (isClosed || revision != _queryRevision || !identical(data, source)) {
        return;
      }
      if (result case Success(:final response)) {
        source.dash?.video?.merge(response.dash?.video);
      }
    } catch (error) {
      // An optional menu refresh must not interrupt an already valid source.
      if (kDebugMode) {
        debugPrint('Supplemental quality lookup failed: ${error.runtimeType}');
      }
    }
  }

  Object get _renewalKey =>
      (cid.value, firstVideo, currentAudioQa, currLang.value, _queryRevision);

  Future<void> _renewBtrPlayback(
    Duration target,
    bool Function() current,
  ) async {
    if (!current()) return;
    final video = firstVideo;
    final audio = currentAudioQa;
    final needsAudio = audioUrl?.isNotEmpty == true;
    final language = currLang.value;
    final revision = _queryRevision;
    final key = _renewalKey;
    final pending = _renewal.take(key);
    final result = pending == null
        ? await _getVideoUrl(video.id).timeout(const Duration(seconds: 8))
        : await pending;
    if (!current() ||
        revision != _queryRevision ||
        !identical(firstVideo, video) ||
        currentAudioQa != audio ||
        currLang.value != language) {
      return;
    }
    if (result case Success(:final response)) {
      final dash = response.dash;
      final freshVideo = dash?.video?.firstWhereOrNull(
        (v) =>
            v.id == video.id &&
            v.codecs == video.codecs &&
            v.codecid == video.codecid &&
            v.playUrls.isNotEmpty,
      );
      final freshAudio = needsAudio
          ? dash?.audio?.firstWhereOrNull(
              (a) => a.id == audio?.code && a.playUrls.isNotEmpty,
            )
          : null;
      if (freshVideo == null || (needsAudio && freshAudio == null)) return;
      // Publish a single coherent menu and selection. Never resurrect a
      // signed URL from the previous manifest on the next quality change.
      data = response;
      firstVideo = freshVideo;
      videoUrl = _dashUrl(freshVideo.playUrls);
      if (freshAudio != null) {
        audioUrl = _dashUrl(freshAudio.playUrls, isAudio: true);
      }
      await playerInit(autoplay: true, retryFrom: target);
    }
  }
}
