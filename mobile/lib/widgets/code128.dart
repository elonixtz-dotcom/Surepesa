import 'package:flutter/material.dart';

/// Code 128, the linear barcode on bank cards, receipts and parcels. Digit strings of even
/// length use code set C (two digits per symbol, so a phone number stays short and easy to
/// scan); anything else uses code set B (printable ASCII).
///
/// Returns the module widths, alternating bar and space and starting with a bar, ready to draw.
List<int> code128Modules(String data) {
  if (data.isEmpty) throw ArgumentError('Nothing to encode');
  final digitsOnly = RegExp(r'^\d+$').hasMatch(data) && data.length.isEven;
  final codes = <int>[];
  if (digitsOnly) {
    codes.add(_startC);
    for (var i = 0; i < data.length; i += 2) {
      codes.add(int.parse(data.substring(i, i + 2)));
    }
  } else {
    codes.add(_startB);
    for (final unit in data.codeUnits) {
      if (unit < 32 || unit > 126) throw ArgumentError('Code 128 B encodes printable ASCII only');
      codes.add(unit - 32);
    }
  }
  // Checksum: start value plus each symbol value times its position, modulo 103.
  var sum = codes.first;
  for (var i = 1; i < codes.length; i++) {
    sum += codes[i] * i;
  }
  codes.add(sum % 103);

  final modules = <int>[];
  for (final c in codes) {
    modules.addAll(_patterns[c].split('').map(int.parse));
  }
  modules.addAll(_stop.split('').map(int.parse));
  return modules;
}

const _startB = 104;
const _startC = 105;
const _stop = '2331112';

/// Bar/space widths for symbol values 0–105 (ISO/IEC 15417). Each adds up to 11 modules.
/// Visible for tests.
@visibleForTesting
const code128Patterns = _patterns;

const _patterns = [
  '212222', '222122', '222221', '121223', '121322', '131222', '122213', '122312', '132212', '221213', //
  '221312', '231212', '112232', '122132', '122231', '113222', '123122', '123221', '223211', '221132', //
  '221231', '213212', '223112', '312131', '311222', '321122', '321221', '312212', '322112', '322211', //
  '212123', '212321', '232121', '111323', '131123', '131321', '112313', '132113', '132311', '211313', //
  '231113', '231311', '112133', '112331', '132131', '113123', '113321', '133121', '313121', '211331', //
  '231131', '213113', '213311', '213131', '311123', '311321', '331121', '312113', '312311', '332111', //
  '314111', '221411', '431111', '111224', '111422', '121124', '121421', '141122', '141221', '112214', //
  '112412', '122114', '122411', '142112', '142211', '241211', '221114', '413111', '241112', '134111', //
  '111242', '121142', '121241', '114212', '124112', '124211', '411212', '421112', '421211', '212141', //
  '214121', '412121', '111143', '111341', '131141', '114113', '114311', '411113', '411311', '113141', //
  '114131', '311141', '411131', '211412', '211214', '211232', //
];

/// Draws [data] as a Code 128 barcode filling the available width, with the quiet zone
/// scanners need on each side.
class Code128Barcode extends StatelessWidget {
  const Code128Barcode({super.key, required this.data, this.color = Colors.black, this.height = 56});

  final String data;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(painter: _Code128Painter(code128Modules(data), color)),
      );
}

class _Code128Painter extends CustomPainter {
  _Code128Painter(this.modules, this.color);

  final List<int> modules;
  final Color color;

  static const _quiet = 10; // modules of blank space each side

  @override
  void paint(Canvas canvas, Size size) {
    final total = modules.fold<int>(0, (a, b) => a + b) + _quiet * 2;
    // Whole device pixels per module keep every bar crisp, so the code stays scannable.
    final ratio = WidgetsBinding.instance.platformDispatcher.views.first.devicePixelRatio;
    final unitPx = ((size.width * ratio) / total).floorToDouble().clamp(1.0, double.infinity);
    final unit = unitPx / ratio;
    final used = unit * total;
    var x = (size.width - used) / 2 + unit * _quiet;
    final paint = Paint()..color = color;
    for (var i = 0; i < modules.length; i++) {
      final w = modules[i] * unit;
      if (i.isEven) canvas.drawRect(Rect.fromLTWH(x, 0, w, size.height), paint);
      x += w;
    }
  }

  @override
  bool shouldRepaint(_Code128Painter old) => old.modules != modules || old.color != color;
}
