// GLITCH: classification and compatibility actions for player errors.
//
// Distinguishes failures that another same-episode source can fix from
// failures that should first be retried with more compatible decoder/demuxer
// settings, and from errors other recovery paths (audio track fallback,
// subtitle loading) already own.

enum PlaybackFailureKindGlitch {
  audioDecoder,
  subtitle,
  videoDecoder,
  videoOutput,
  format,
  network,
  access,
  other,
}

final _decoderCodecPattern = RegExp(
  r'''failed to initialize a decoder for codec\s+['"]([^'"]+)['"]''',
  caseSensitive: false,
);
final _audioDecodePattern = RegExp(
  r'\berror decoding audio\b',
  caseSensitive: false,
);
final _videoDecodePattern = RegExp(
  r'\berror decoding video\b|failed to open codec|'
  r'could not open codec|no video decoder|unsupported video codec|'
  r'failed to initialize video decoder',
  caseSensitive: false,
);
final _videoOutputPattern = RegExp(
  r'video output|failed to create video|'
  r'egl_bad|egl_bad_surface|egl_bad_native_window|'
  r'vdpau|vaapi|vulkan|opengl|gpu context|vo/',
  caseSensitive: false,
);
final _networkPattern = RegExp(
  r'failed to open|connection (?:refused|reset|closed|timed out)|'
  r'timed out|timeout|network is unreachable|no route to host|'
  r'could not resolve|name or service not known|'
  r'tls|ssl|certificate|handshake|broken pipe|reset by peer|'
  r'unexpected eof|stream ends prematurely|incomplete|'
  r'unable to load|server returned 5\d\d|http error 5\d\d',
  caseSensitive: false,
);
final _accessPattern = RegExp(
  r'\b(?:401|403|404|410|451)\b|forbidden|unauthorized|access denied|'
  r'server returned 4\d\d|http error 4\d\d|not found|expired',
  caseSensitive: false,
);
final _formatPattern = RegExp(
  r'failed to recognize file format|invalid data found when processing input|'
  r'moov atom not found|could not find codec parameters|'
  r'unsupported format|unknown format|error parsing|'
  r'no format specified|failed to parse',
  caseSensitive: false,
);

const _audioCodecs = {
  'aac',
  'ac3',
  'eac3',
  'truehd',
  'dts',
  'dtshd',
  'truehd+ac3',
  'opus',
  'vorbis',
  'flac',
  'alac',
  'mp3',
  'mp2',
  'mp1',
  'wmav1',
  'wmav2',
  'wmapro',
  'dvaudio',
  'mlp',
  'ra',
};

bool _isAudioCodec(String codec) =>
    _audioCodecs.contains(codec) ||
    codec.startsWith('pcm_') ||
    codec.startsWith('adpcm_') ||
    codec.endsWith('_aac');

PlaybackFailureKindGlitch classifyPlaybackFailureGlitch(String error) {
  final message = error.trim();
  if (message.isEmpty) return PlaybackFailureKindGlitch.other;
  final lower = message.toLowerCase();

  final codec = _decoderCodecPattern
      .firstMatch(message)
      ?.group(1)
      ?.trim()
      .toLowerCase();
  if (codec != null) {
    if (_isAudioCodec(codec)) return PlaybackFailureKindGlitch.audioDecoder;
    return PlaybackFailureKindGlitch.videoDecoder;
  }
  if (lower.contains('subtitle')) return PlaybackFailureKindGlitch.subtitle;
  if (_audioDecodePattern.hasMatch(lower)) {
    return PlaybackFailureKindGlitch.audioDecoder;
  }
  if (_videoDecodePattern.hasMatch(lower)) {
    return PlaybackFailureKindGlitch.videoDecoder;
  }
  if (_videoOutputPattern.hasMatch(lower)) {
    return PlaybackFailureKindGlitch.videoOutput;
  }
  if (_accessPattern.hasMatch(lower)) {
    return PlaybackFailureKindGlitch.access;
  }
  if (_networkPattern.hasMatch(lower)) {
    return PlaybackFailureKindGlitch.network;
  }
  if (_formatPattern.hasMatch(lower)) {
    return PlaybackFailureKindGlitch.format;
  }
  return PlaybackFailureKindGlitch.other;
}

class PlaybackCompatActionGlitch {
  const PlaybackCompatActionGlitch({
    required this.reason,
    required this.properties,
  });

  final String reason;
  final Map<String, String> properties;
}

/// A compatibility action to try on the SAME source before switching to
/// another server/quality. Null when nothing left to try for this kind.
PlaybackCompatActionGlitch? playbackCompatActionGlitch({
  required PlaybackFailureKindGlitch kind,
  required bool hardwareDecodingEnabled,
}) {
  switch (kind) {
    case PlaybackFailureKindGlitch.videoDecoder:
    case PlaybackFailureKindGlitch.videoOutput:
      if (!hardwareDecodingEnabled) return null;
      return const PlaybackCompatActionGlitch(
        reason: 'software-decoding',
        properties: {'hwdec': 'no', 'vd-lavc-hwdec': 'no'},
      );
    case PlaybackFailureKindGlitch.format:
      return const PlaybackCompatActionGlitch(
        reason: 'deep-probe',
        properties: {
          'demuxer-lavf-probesize': '67108864',
          'demuxer-lavf-analyzeduration': '15',
          'demuxer-lavf-probescore': '75',
        },
      );
    case PlaybackFailureKindGlitch.audioDecoder:
    case PlaybackFailureKindGlitch.subtitle:
    case PlaybackFailureKindGlitch.network:
    case PlaybackFailureKindGlitch.access:
    case PlaybackFailureKindGlitch.other:
      return null;
  }
}

/// Whether a failure of this kind is worth trying the episode's alternative
/// server/quality list for. Audio decoder errors belong to the audio track
/// fallback; subtitle errors are not playback failures.
bool isPlaybackRecoveryEligibleGlitch(PlaybackFailureKindGlitch kind) {
  switch (kind) {
    case PlaybackFailureKindGlitch.network:
    case PlaybackFailureKindGlitch.access:
    case PlaybackFailureKindGlitch.format:
    case PlaybackFailureKindGlitch.videoDecoder:
    case PlaybackFailureKindGlitch.videoOutput:
      return true;
    case PlaybackFailureKindGlitch.audioDecoder:
    case PlaybackFailureKindGlitch.subtitle:
    case PlaybackFailureKindGlitch.other:
      return false;
  }
}
