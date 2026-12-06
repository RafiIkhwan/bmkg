import 'dart:ui';

import 'package:bmkg/features/scan/ocr_engine.dart';
import 'package:bmkg/features/scan/receipt_guess.dart';
import 'package:flutter_test/flutter_test.dart';

OcrLine line(String text, double left, double top) => (text: text, box: Rect.fromLTWH(left, top, 100, 20));

void main() {
  group('clusterLinesByY (spatial rows)', () {
    test('joins a two-column row left to right and orders rows top to bottom', () {
      final text = clusterLinesByY([line('22.500', 200, 102), line('TOTAL', 0, 100), line('INDOMARET', 0, 10)]);
      expect(text, 'INDOMARET\nTOTAL 22.500');
    });

    test('lines further apart than half a line height stay separate; empty input is empty', () {
      expect(clusterLinesByY([line('A', 0, 0), line('B', 0, 30)]), 'A\nB');
      expect(clusterLinesByY([]), '');
    });
  });

  group('normalizeRupiah', () {
    test('handles Indonesian and English separators', () {
      expect(normalizeRupiah('22.500'), '22500.00');
      expect(normalizeRupiah('1.250.000,50'), '1250000.50');
      expect(normalizeRupiah('1,250,000.00'), '1250000.00');
      expect(normalizeRupiah('45500'), '45500.00');
    });

    test('rejects what is not money', () {
      expect(normalizeRupiah('1.50.000'), isNull);
      expect(normalizeRupiah('0'), isNull);
      expect(normalizeRupiah('abc'), isNull);
    });
  });

  group('guessReceipt (mirror of the server parser)', () {
    final now = DateTime(2026, 12, 5, 20);

    test('reads merchant, grand total (not subtotal/cash/change), date and category', () {
      final g = guessReceipt('INDOMARET\nJl. Sudirman 12\n05/12/2026 14:30\nSubtotal 20.000\nPPN 2.500\nTOTAL 22.500\nTUNAI 50.000\nKEMBALI 27.500', now: now);
      expect(g.merchant, 'INDOMARET');
      expect(g.amount, '22500.00');
      expect(g.date, DateTime(2026, 12, 5, 14, 30));
      expect(g.categoryIcon, 'belanja');
    });

    test('a figure on the next line still counts; a bare number is not a total', () {
      expect(guessReceipt('Warung Bu Tini\nTOTAL BAYAR\n45.500', now: now).amount, '45500.00');
      expect(guessReceipt('Warung Bu Tini\n12345', now: now).amount, isNull);
    });

    test('unreadable text guesses nothing; implausible dates are ignored', () {
      expect(guessReceipt('', now: now).isEmpty, isTrue);
      expect(guessReceipt('Kopi Kenangan\nTOTAL 25.000\n05/12/2019', now: now).date, isNull);
      expect(guessReceipt('Kopi Kenangan\n31/02/2026', now: now).date, isNull);
    });
  });
}
