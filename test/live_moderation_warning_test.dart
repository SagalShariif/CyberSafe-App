import 'package:cybersafe/models/live_moderation_warning.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LiveModerationWarning', () {
    test('safe payload isBullying false', () {
      final w = LiveModerationWarning.fromJson({
        'type': 'live_moderation_warning',
        'room_name': 'r1',
        'chunk_index': 1,
        'host_identity': 'host1',
        'raw_transcript': 'subax wanaagsan',
        'censored_transcript': 'subax wanaagsan',
        'is_bullying': false,
        'confidence': 0.1,
        'detected_terms': <String>[],
        'censor_scope': 'none',
        'detection_source': 'none',
      });
      expect(w.isBullying, isFalse);
      expect(w.detectedTerms, isEmpty);
    });

    test('parses harmful warning fields', () {
      final w = LiveModerationWarning.fromJson({
        'type': 'live_moderation_warning',
        'room_name': 'r1',
        'chunk_index': 121,
        'host_identity': 'host1',
        'raw_transcript': 'kaguu waalan yahay uwaan',
        'censored_transcript': 'kaguu **** yahay uwaan',
        'is_bullying': true,
        'confidence': 0.91,
        'detected_terms': ['waalan'],
        'censor_scope': 'term',
        'detection_source': 'canonical_dictionary',
      });
      expect(w.isBullying, isTrue);
      expect(w.chunkIndex, 121);
      expect(w.detectedTerms, ['waalan']);
      expect(w.confidence, closeTo(0.91, 0.001));
      expect(w.detectionSource, 'canonical_dictionary');
    });

    test('duplicate chunk identity via same chunkIndex', () {
      final a = LiveModerationWarning.fromJson({
        'type': 'live_moderation_warning',
        'chunk_index': 5,
        'raw_transcript': 'waa doqon',
        'is_bullying': true,
        'detected_terms': ['doqon'],
      });
      final b = LiveModerationWarning.fromJson({
        'type': 'live_moderation_warning',
        'chunk_index': 5,
        'raw_transcript': 'waa doqon',
        'is_bullying': true,
        'detected_terms': ['doqon'],
      });
      expect(a.chunkIndex, b.chunkIndex);
      expect(a.contentFingerprint, b.contentFingerprint);
    });
  });

  group('buildWarningHighlightSegments', () {
    test('highlights one harmful term', () {
      final segments = buildWarningHighlightSegments(
        rawTranscript: 'kaguu waalan yahay uwaan',
        detectedTerms: const ['waalan'],
      );
      final highlighted =
          segments.where((s) => s.highlight).map((s) => s.text).toList();
      expect(highlighted, contains('WAALAN'));
      expect(segments.any((s) => s.text == 'kaguu' && !s.highlight), isTrue);
    });

    test('highlights multiple terms', () {
      final segments = buildWarningHighlightSegments(
        rawTranscript: 'waa doqon iyo nacas',
        detectedTerms: const ['doqon', 'nacas'],
      );
      final hits =
          segments.where((s) => s.highlight).map((s) => s.text).toSet();
      expect(hits.contains('DOQON'), isTrue);
      expect(hits.contains('NACAS'), isTrue);
    });

    test('alias: highlight ASR span via censored **** alignment', () {
      final segments = buildWarningHighlightSegments(
        rawTranscript: 'waa toqon',
        detectedTerms: const ['doqon'],
        censoredTranscript: 'waa ****',
      );
      final hits =
          segments.where((s) => s.highlight).map((s) => s.text).toList();
      expect(hits, contains('TOQON'));
    });
  });
}
