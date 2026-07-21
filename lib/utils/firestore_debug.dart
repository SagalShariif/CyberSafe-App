import 'package:firebase_core/firebase_core.dart';

import 'package:flutter/foundation.dart';



final RegExp _firestoreIndexUrlPattern = RegExp(

  r'https://console\.firebase\.google\.com[^\s\)\]]+',

);



/// Extracts a Firebase console index-creation URL from an error, if present.

String? extractFirestoreIndexUrl(Object error) {

  final candidates = <String>[

    if (error is FirebaseException) error.message ?? '',

    error.toString(),

  ];



  for (final candidate in candidates) {

    final match = _firestoreIndexUrlPattern.firstMatch(candidate);

    if (match != null) {

      return match.group(0);

    }

  }



  return null;

}



/// Whether the error indicates a missing Firestore composite index.

bool isFirestoreIndexError(Object error) {

  if (error is FirebaseException && error.code == 'failed-precondition') {

    return extractFirestoreIndexUrl(error) != null;

  }

  return extractFirestoreIndexUrl(error) != null;

}



/// Formats a Firestore error for display in the UI (no internal URLs).

String formatFirestoreErrorForUi(Object error) {

  if (isFirestoreIndexError(error)) {

    return 'Unable to load data. Please try again.';

  }



  if (error is FirebaseException) {

    return error.message ?? 'Something went wrong. Please try again.';

  }



  return 'Something went wrong. Please try again.';

}



/// User-friendly message for conversation list failures.

String formatConversationsErrorForUi(Object error) {

  if (isFirestoreIndexError(error)) {

    return 'Unable to load conversations. Please try again.';

  }

  return formatFirestoreErrorForUi(error);

}



/// Logs a stream failure to the debug console (development only).
///
/// UI should keep user-friendly messages; full exception details go to the terminal.
void debugLogStreamError(
  String streamName,
  Object error, [
  StackTrace? stackTrace,
]) {
  debugPrint('$streamName error: $error');

  if (error is FirebaseException) {
    debugPrint('Firebase code: ${error.code}');
    debugPrint('Firebase message: ${error.message}');
    final indexUrl = extractFirestoreIndexUrl(error);
    if (indexUrl != null) {
      debugPrint('Firestore index URL: $indexUrl');
    }
  }

  if (stackTrace != null) {
    debugPrintStack(stackTrace: stackTrace);
  }
}

/// Logs full Firestore/stream error details to the debug console.
void logFirestoreStreamError(
  String context,
  Object error, [
  StackTrace? stackTrace,
]) {
  debugLogStreamError(context, error, stackTrace);
}



void logOperationTiming(String operation, Stopwatch stopwatch) {

  debugPrint('[timing] $operation: ${stopwatch.elapsedMilliseconds}ms');

}



String postTextExcerpt(String? text, {int maxLen = 40}) {

  if (text == null || text.trim().isEmpty) return '';

  final trimmed = text.trim();

  if (trimmed.length <= maxLen) return "'$trimmed'";

  return "'${trimmed.substring(0, maxLen)}…'";

}


