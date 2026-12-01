import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart' show Bidi;

import 'unicode_bidi_ranges.dart';

const int _maxBidiScanRunes = 256;

final _isolateControlPattern = RegExp(r'[\u2066-\u2069]');
final _rtlOppositePattern = RegExp(
  r'(?:https?://|www\.)[^\s\u0600-\u06ff]+|[A-Za-z0-9_.+\-]+@[A-Za-z0-9.\-]+|[#@]?[A-Za-z0-9][A-Za-z0-9_./:%+\-]*(?:[ \t]+[A-Za-z0-9][A-Za-z0-9_./:%+\-]*)*',
);
final _ltrOppositePattern = RegExp(
  r'[\u0620-\u063f\u0641-\u064a\u066e-\u06d3\u06fa-\u06fc][\u0620-\u065f\u066e-\u06d3\u06fa-\u06fc]*(?:[ \t]+[\u0620-\u065f\u066e-\u06d3\u06fa-\u06fc]+)*',
);
final _trailingPunctPattern = RegExp(r'[.!?:;,\)\]\}]+$');

/// UI direction and user-content direction are deliberately independent.
TextDirection contentDirection(String text, [TextDirection fallback = TextDirection.ltr]) {
  var isolateDepth = 0;
  var scanned = 0;
  for (final rune in text.runes) {
    if (rune >= 0x2066 && rune <= 0x2068) {
      isolateDepth++;
      continue;
    }
    if (rune == 0x2069) {
      if (isolateDepth > 0) isolateDepth--;
      continue;
    }
    if (isolateDepth > 0) continue;
    if (++scanned > _maxBidiScanRunes) return fallback;
    // Fast-path ASCII Latin letters before binary-searching Unicode tables.
    if ((rune >= 0x41 && rune <= 0x5A) || (rune >= 0x61 && rune <= 0x7A)) {
      return TextDirection.ltr;
    }
    if (rune < 0x80) continue;
    var low = 0, high = strongBidiRanges.length ~/ 3 - 1;
    while (low <= high) {
      final mid = (low + high) ~/ 2, at = mid * 3;
      if (rune < strongBidiRanges[at]) {
        high = mid - 1;
      } else if (rune > strongBidiRanges[at + 1]) {
        low = mid + 1;
      } else {
        return strongBidiRanges[at + 2] < 0 ? TextDirection.rtl : TextDirection.ltr;
      }
    }
  }
  return fallback;
}

String bidiIsolate(String value) => '\u2068$value\u2069';

/// Presentation only. Never insert bidi controls into editable values or API data.
/// Keep opposite-script phrases/addresses together inside mixed paragraphs.
String isolateMixedText(String value, TextDirection base) {
  if (value.isEmpty) return value;
  // Fast-path pure-ASCII strings: cannot contain RTL codepoints.
  var hasNonAscii = false;
  for (var i = 0; i < value.length; i++) {
    if (value.codeUnitAt(i) >= 0x80) {
      hasNonAscii = true;
      break;
    }
  }
  if (!hasNonAscii) return value;
  if (!Bidi.hasAnyRtl(value) || !Bidi.hasAnyLtr(value)) return value;
  // Existing interpolations already explicitly isolate their dynamic fragments.
  if (_isolateControlPattern.hasMatch(value)) return value;
  final opposite = base == TextDirection.rtl ? _rtlOppositePattern : _ltrOppositePattern;
  return value.replaceAllMapped(opposite, (m) {
    final token = m[0]!;
    // Keep sentence punctuation outside URL isolates.
    final end = _trailingPunctPattern.firstMatch(token)?.start ?? token.length;
    return '${bidiIsolate(token.substring(0, end))}${token.substring(end)}';
  });
}
