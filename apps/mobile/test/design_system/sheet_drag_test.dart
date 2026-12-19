import 'package:bmkg/design_system/sheets.dart';
import 'package:bmkg/design_system/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _open(WidgetTester t, WidgetBuilder builder) async {
  await t.pumpWidget(
    MaterialApp(
      theme: buildBmkgTheme(Brightness.dark),
      home: Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showBmkgBottomSheet<void>(ctx, builder: builder),
              child: const Text('Buka'),
            ),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text('Buka'));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('pemilih menggantikan sheet dan kembali dengan isian form utuh', (t) async {
    final name = TextEditingController(text: 'Laptop baru');
    addTearDown(name.dispose);
    await _open(
      t,
      (ctx) => BmkgSheetBody(
        title: 'Form Goal',
        children: [
          TextField(controller: name),
          TextButton(
            onPressed: () => showBmkgBottomSheet<void>(
              ctx,
              builder: (pickerContext) => BmkgSheetBody(
                title: 'Pilih Dompet',
                children: [TextButton(onPressed: () => Navigator.pop(pickerContext), child: const Text('Pilih BCA'))],
              ),
            ),
            child: const Text('Buka pemilih'),
          ),
        ],
      ),
    );
    await t.enterText(find.byType(TextField), 'Laptop kuliah');
    await t.tap(find.text('Buka pemilih'));
    await t.pumpAndSettle();
    expect(find.text('Form Goal'), findsNothing);
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('Pilih Dompet'), findsOneWidget);
    await t.tap(find.text('Pilih BCA'));
    await t.pumpAndSettle();
    expect(find.text('Form Goal'), findsOneWidget);
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('Laptop kuliah'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('sheet menutup lewat geser ke bawah dari badan (BmkgSheetBody)', (t) async {
    await _open(t, (_) => const BmkgSheetBody(title: 'Judul', children: [Text('Isi pendek'), SizedBox(height: 40)]));
    expect(find.text('Judul'), findsOneWidget);
    await t.fling(find.text('Isi pendek'), const Offset(0, 500), 1500);
    await t.pumpAndSettle();
    expect(find.text('Judul'), findsNothing);
  });

  testWidgets('sheet menutup lewat geser dari ruang kosong di antara teks', (t) async {
    await _open(t, (_) => const BmkgSheetBody(title: 'Judul', children: [Text('Isi pendek'), SizedBox(height: 60)]));
    final p = t.getBottomLeft(find.text('Isi pendek')) + const Offset(20, 30);
    final g = await t.startGesture(p, kind: PointerDeviceKind.touch);
    await g.moveBy(const Offset(0, 120));
    await g.moveBy(const Offset(0, 200));
    await g.up();
    await t.pumpAndSettle();
    expect(find.text('Judul'), findsNothing);
  });

  testWidgets('isi panjang tetap bisa digulir tanpa menutup sheet', (t) async {
    await _open(t, (_) => BmkgSheetBody(title: 'Judul', children: [for (var i = 0; i < 40; i++) Text('Baris $i')]));
    await t.drag(find.text('Baris 3'), const Offset(0, -200));
    await t.pumpAndSettle();
    expect(find.text('Judul'), findsOneWidget);
    expect(t.state<ScrollableState>(find.byType(Scrollable).last).position.pixels, greaterThan(0));
  });
}
