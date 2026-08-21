import 'package:cybersafe/services/media_moderation_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Create Post video upload decision', () {
    test('classifier-only bullying with empty detected_terms allows original',
        () {
      final moderation = <String, dynamic>{
        'is_bullying': true,
        'detected_terms': <String>[],
        'term_matches': <dynamic>[],
        'censored_media_url': null,
        'censor_scope': 'none',
      };

      expect(MediaModerationService.hasMatchedBadWords(moderation), isFalse);
      expect(
        moderation['is_bullying'] == true &&
            MediaModerationService.hasMatchedBadWords(moderation),
        isFalse,
      );
    });

    test('matched bad words still require the beep-censored path', () {
      final moderation = <String, dynamic>{
        'is_bullying': true,
        'detected_terms': <String>['doqon'],
        'censored_media_url': '/censored/job_censored.mp4',
        'censor_scope': 'word_segments',
      };

      expect(MediaModerationService.hasMatchedBadWords(moderation), isTrue);
      expect(
        moderation['is_bullying'] == true &&
            MediaModerationService.hasMatchedBadWords(moderation),
        isTrue,
      );
    });

    test('non-bullying does not require censored upload', () {
      final moderation = <String, dynamic>{
        'is_bullying': false,
        'detected_terms': <String>[],
        'censored_media_url': null,
      };

      expect(
        moderation['is_bullying'] == true &&
            MediaModerationService.hasMatchedBadWords(moderation),
        isFalse,
      );
    });
  });
}
