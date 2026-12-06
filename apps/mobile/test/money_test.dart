import 'package:bmkg/core/money.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('formatRupiah groups thousands and drops zero cents', () {
    expect(formatRupiah('150000.00'), 'Rp 150.000');
    expect(formatRupiah('4850000.00'), 'Rp 4.850.000');
    expect(formatRupiah('0.00'), 'Rp 0');
    expect(formatRupiah('999.00'), 'Rp 999');
    expect(formatRupiah('1500000.5'), 'Rp 1.500.000,50');
    expect(formatRupiah('9999999999999.99'), 'Rp 9.999.999.999.999,99');
    expect(formatRupiah('-25000.00'), '-Rp 25.000');
  });

  test('parseRupiahInput accepts grouped digits and rejects junk', () {
    expect(parseRupiahInput('1.500.000'), '1500000');
    expect(parseRupiahInput('Rp 25.000'), '25000');
    expect(parseRupiahInput('0'), '0');
    expect(parseRupiahInput('007'), '7');
    expect(parseRupiahInput(''), isNull);
    expect(parseRupiahInput('-5'), isNull);
    expect(parseRupiahInput('12,5'), isNull);
    expect(parseRupiahInput('99999999999999'), isNull); // 14 digits > DECIMAL(15,2)
  });

  test('groupThousands', () {
    expect(groupThousands('1'), '1');
    expect(groupThousands('1000'), '1.000');
    expect(groupThousands('1234567'), '1.234.567');
  });

  test('toCents / fromCents are exact for DECIMAL(15,2) strings', () {
    expect(toCents('150000.50'), 15000050);
    expect(toCents('-25000.5'), -2500050);
    expect(toCents('7'), 700);
    expect(fromCents(toCents('0.10') + toCents('0.20')), '0.30');
    expect(fromCents(-15000000), '-150000.00');
    expect(fromCents(toCents('9999999999999.99')), '9999999999999.99');
  });

  test('formatRupiahCompact: jt/rb/M untuk tooltip grafik, tanpa double', () {
    expect(formatRupiahCompact('1240000.00'), 'Rp 1,24 jt');
    expect(formatRupiahCompact('1200000.00'), 'Rp 1,2 jt');
    expect(formatRupiahCompact('2000000.00'), 'Rp 2 jt');
    expect(formatRupiahCompact('850000.00'), 'Rp 850 rb');
    expect(formatRupiahCompact('1500.00'), 'Rp 1,5 rb');
    expect(formatRupiahCompact('999.00'), 'Rp 999');
    expect(formatRupiahCompact('0.00'), 'Rp 0');
    expect(formatRupiahCompact('2500000000.00'), 'Rp 2,5 M');
    expect(formatRupiahCompact('-1240000.00'), '-Rp 1,24 jt');
  });
}
