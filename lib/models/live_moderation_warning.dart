/// Host-only bullying warning from LiveKit topic `cybersafe.moderation`.
class LiveModerationWarning {
  final String type;
  final String roomName;
  final int chunkIndex;
  final String hostIdentity;
  final String rawTranscript;
  final String censoredTranscript;
  final bool isBullying;
  final double confidence;
  final List<String> detectedTerms;
  final String censorScope;
  final String detectionSource;

  const LiveModerationWarning({
    required this.type,
    required this.roomName,
    required this.chunkIndex,
    required this.hostIdentity,
    required this.rawTranscript,
    required this.censoredTranscript,
    required this.isBullying,
    required this.confidence,
    required this.detectedTerms,
    required this.censorScope,
    required this.detectionSource,
  });

  factory LiveModerationWarning.fromJson(Map<String, dynamic> json) {
    final termsRaw = json['detected_terms'];
    final terms = <String>[];
    if (termsRaw is List) {
      for (final item in termsRaw) {
        final t = item?.toString().trim() ?? '';
        if (t.isNotEmpty) terms.add(t);
      }
    }

    return LiveModerationWarning(
      type: json['type']?.toString().trim() ?? '',
      roomName: json['room_name']?.toString().trim() ?? '',
      chunkIndex: _asInt(json['chunk_index']) ?? -1,
      hostIdentity: json['host_identity']?.toString().trim() ?? '',
      rawTranscript: json['raw_transcript']?.toString().trim() ?? '',
      censoredTranscript: json['censored_transcript']?.toString().trim() ?? '',
      isBullying: json['is_bullying'] == true,
      confidence: _asDouble(json['confidence']) ?? 0.0,
      detectedTerms: terms,
      censorScope: json['censor_scope']?.toString().trim() ?? 'none',
      detectionSource: json['detection_source']?.toString().trim() ?? 'none',
    );
  }

  /// Fingerprint for identical-content cooldown (not chunk identity).
  String get contentFingerprint =>
      '${rawTranscript.toLowerCase()}|${detectedTerms.join(',').toLowerCase()}';

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  static double? _asDouble(Object? value) {
    if (value is double) return value;
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }
}

/// Build highlight spans for [rawTranscript] using [detectedTerms] and optional
/// alignment against [censoredTranscript] (**** masks → original ASR tokens).
List<({String text, bool highlight})> buildWarningHighlightSegments({
  required String rawTranscript,
  required List<String> detectedTerms,
  String censoredTranscript = '',
}) {
  final raw = rawTranscript.trim();
  if (raw.isEmpty) return const [];

  final highlightLower = <String>{};
  for (final term in detectedTerms) {
    final t = term.trim().toLowerCase();
    if (t.isNotEmpty) highlightLower.add(t);
  }

  // When canonical term is not a substring (alias ASR), recover spans from ****.
  final censored = censoredTranscript.trim();
  if (censored.isNotEmpty) {
    final rawTokens = raw.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    final cenTokens =
        censored.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (rawTokens.length == cenTokens.length) {
      for (var i = 0; i < rawTokens.length; i++) {
        if (cenTokens[i].contains('****')) {
          highlightLower.add(rawTokens[i].toLowerCase());
        }
      }
    }
  }

  if (highlightLower.isEmpty) {
    return [(text: raw, highlight: false)];
  }

  final parts = <({String text, bool highlight})>[];
  final pattern = RegExp(r'\S+|\s+');
  for (final match in pattern.allMatches(raw)) {
    final token = match.group(0)!;
    if (token.trim().isEmpty) {
      parts.add((text: token, highlight: false));
      continue;
    }
    final lower = token.toLowerCase();
    final hit = highlightLower.any(
      (term) => lower == term || lower.contains(term) || term.contains(lower),
    );
    parts.add((text: hit ? token.toUpperCase() : token, highlight: hit));
  }
  return parts;
}
