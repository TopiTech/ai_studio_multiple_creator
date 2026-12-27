import 'dart:io';

import 'package:flutter/foundation.dart';

/// True only when executing under `flutter test` in non-release, non-web builds.
bool get isFlutterTestEnvironment =>
    !kReleaseMode && !kIsWeb && Platform.environment['FLUTTER_TEST'] == 'true';

final RegExp _controlAndBidiChars = RegExp(
  r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F-\x9F\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]',
);
final RegExp _whitespaceCollapse = RegExp(r'[\r\n\t ]+');
final RegExp _googleApiKeyPattern = RegExp(r'AIza[0-9A-Za-z_\-]{20,}');

/// Truncates [raw] to at most [maxLength] UTF-16 code units without splitting
/// a surrogate pair.
String truncateUtf16Safely(String raw, int maxLength) {
  if (maxLength <= 0) return '';
  if (raw.length <= maxLength) return raw;
  var end = maxLength;
  if (end > 0 && end < raw.length) {
    final prev = raw.codeUnitAt(end - 1);
    final next = raw.codeUnitAt(end);
    if (prev >= 0xD800 && prev <= 0xDBFF && next >= 0xDC00 && next <= 0xDFFF) {
      end--;
    }
  }
  return raw.substring(0, end);
}

/// Flattens whitespace, strips control/bidi characters, redacts secrets, and
/// truncates [raw] safely for UI notices and logs.
String sanitizeTextForDisplay(
  String raw, {
  int maxLength = 220,
  String? secretToRedact,
  String ellipsis = '…',
}) {
  var text = raw;
  final trimmedSecret = secretToRedact?.trim() ?? '';
  if (trimmedSecret.isNotEmpty) {
    text = text.replaceAll(trimmedSecret, '[REDACTED]');
    final encodedSecret = Uri.encodeQueryComponent(trimmedSecret);
    if (encodedSecret != trimmedSecret) {
      text = text.replaceAll(encodedSecret, '[REDACTED]');
    }
  }
  text = text.replaceAll(_googleApiKeyPattern, '[REDACTED]');
  text = text.replaceAll(_controlAndBidiChars, '');
  text = text.replaceAll(_whitespaceCollapse, ' ').trim();
  if (text.isEmpty || maxLength <= 0) return '';
  if (text.length <= maxLength) return text;
  return '${truncateUtf16Safely(text, maxLength)}$ellipsis';
}

/// Formats an arbitrary error object for user-facing notices without exposing
/// raw OS paths, secrets, control characters, or excessive payloads.
String sanitizeErrorForUi(
  Object error, {
  int maxLength = 220,
  String? secretToRedact,
  String ellipsis = '…',
}) {
  if (error is FileSystemException) {
    final code = error.osError?.errorCode;
    return code != null
        ? 'ファイル操作に失敗しました (code: $code)'
        : 'ファイル操作に失敗しました';
  }
  final raw = error.toString();
  final sanitized = sanitizeTextForDisplay(
    raw,
    maxLength: maxLength,
    secretToRedact: secretToRedact,
    ellipsis: ellipsis,
  );
  return sanitized.isEmpty ? error.runtimeType.toString() : sanitized;
}
