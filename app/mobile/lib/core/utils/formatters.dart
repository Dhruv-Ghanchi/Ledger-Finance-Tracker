import 'dart:math' as math;
import 'package:intl/intl.dart';

/// Indian INR formatting with compact (L/Cr) support, mirroring the web app.
///
/// Whole rupees stay clean (`₹1,23,456`); any paise show as two digits
/// (`₹1,250.50`, never `₹1,250.5` or a rounded `₹1,251`), matching the web app.
String formatINR(num? value, {bool compact = false, bool sign = false, int decimals = 2}) {
  final rupees = (value ?? 0).toDouble();
  final abs = rupees.abs();
  final prefix = sign && rupees > 0 ? '+' : rupees < 0 ? '-' : '';

  if (compact) {
    if (abs >= 10000000) {
      return '$prefix₹${(abs / 10000000).toStringAsFixed(2)} Cr';
    }
    if (abs >= 100000) {
      return '$prefix₹${(abs / 100000).toStringAsFixed(2)} L';
    }
    if (abs >= 1000) {
      return '$prefix₹${(abs / 1000).toStringAsFixed(1)}K';
    }
  }

  final hasPaise = (abs * 100).round() % 100 != 0;
  final pattern = decimals == 0
      ? '#,##,##0'
      : decimals == 1
          ? '#,##,##0.0'
          : hasPaise
              ? '#,##,##0.00'
              : '#,##,##0';
  final nf = NumberFormat(pattern, 'en_IN');
  return '$prefix₹${nf.format(abs)}';
}

/// Drop-in for the `NumberFormat` objects screens used to hold, so every
/// amount goes through [formatINR] and keeps its paise.
class InrFormat {
  const InrFormat();
  String format(num? value) => formatINR(value);
}

/// Chart axis label: one decimal below 10 units so 500 and 1,000 don't both read "1k".
String axisTick(double value) {
  final a = value.abs();
  final unit = a >= 10000000
      ? (10000000.0, 'Cr')
      : a >= 100000
          ? (100000.0, 'L')
          : a >= 1000
              ? (1000.0, 'k')
              : null;
  if (unit == null) return value.toStringAsFixed(0);
  final n = value / unit.$1;
  final txt = n.abs() < 10 ? n.toStringAsFixed(1).replaceAll(RegExp(r'\.0$'), '') : n.toStringAsFixed(0);
  return '$txt${unit.$2}';
}

String shortDate(String iso) {
  try {
    return DateFormat('dd MMM yyyy').format(DateTime.parse(iso));
  } catch (_) {
    return iso;
  }
}

/// Rounds a chart bound up to a round number (e.g. 56,300 -> 60,000) so the top
/// axis label isn't an odd value like "56k" sitting just above "50k".
double niceAxisMax(double value) {
  if (value <= 0) return 0;
  final rough = value / 5;
  final mag = math.pow(10, (math.log(rough) / math.ln10).floor()).toDouble();
  final step = [1.0, 2.0, 5.0, 10.0].map((m) => m * mag).firstWhere((s) => s >= rough);
  return (value / step).ceil() * step;
}

/// Amount as it should appear in an editable text field: no trailing ".0"
/// (12000.0 -> "12000"), at most two decimals (1500.5 -> "1500.5").
String amountInputText(Object? value) {
  final n = value is num ? value : num.tryParse('${value ?? ''}');
  if (n == null) return '';
  if (n == n.roundToDouble()) return n.round().toString();
  return n.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');
}
