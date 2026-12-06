import 'package:flutter_test/flutter_test.dart';
import 'package:surepesa/widgets/code128.dart';

void main() {
  test('every symbol follows the Code 128 rules', () {
    expect(code128Patterns, hasLength(106));
    expect(code128Patterns.toSet(), hasLength(106), reason: 'patterns must be unique');
    for (final (i, p) in code128Patterns.indexed) {
      final w = p.split('').map(int.parse).toList();
      expect(w, hasLength(6), reason: 'symbol $i');
      expect(w.reduce((a, b) => a + b), 11, reason: 'symbol $i is 11 modules');
      expect(w.every((x) => x >= 1 && x <= 4), isTrue, reason: 'symbol $i widths');
      expect((w[0] + w[2] + w[4]).isEven, isTrue, reason: 'symbol $i bars add up to an even number');
    }
  });

  test('a phone number uses code set C: start, 6 digit pairs, checksum, stop', () {
    final m = code128Modules('255712000001');
    // start + 6 symbols + checksum = 8 symbols of 6 widths, plus the 7-width stop.
    expect(m, hasLength(8 * 6 + 7));
    expect(m.take(6).join(), '211232', reason: 'start C');
    // Checksum: 105 + 25*1 + 57*2 + 12*3 + 0*4 + 0*5 + 1*6 = 286; 286 % 103 = 80.
    expect(m.skip(7 * 6).take(6).join(), code128Patterns[80]);
    expect(m.skip(8 * 6).join(), '2331112', reason: 'stop');
  });

  test('text uses code set B with the right checksum', () {
    // "Wikipedia": the worked example used to explain Code 128 checksums.
    final values = [104, ...'Wikipedia'.codeUnits.map((c) => c - 32)];
    var sum = values.first;
    for (var i = 1; i < values.length; i++) {
      sum += values[i] * i;
    }
    final m = code128Modules('Wikipedia');
    expect(m.take(6).join(), '211214', reason: 'start B');
    expect(m.skip(10 * 6).take(6).join(), code128Patterns[sum % 103]);
  });
}
