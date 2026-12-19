import 'dart:convert';
import 'dart:typed_data';

import 'package:bmkg/features/inbox/inbox_repository.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

void main() {
  for (final format in ['text-only', 'jpeg', 'webp']) {
    test('OCR mobile multipart UTF-8 contract: $format', () async {
      const text = 'Total Rp 25.000 café 😀';
      final image = format == 'text-only' ? null : Uint8List.fromList([0xff, 0xd8, 0x80, 0x00]);
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) async {
            expect(options.path, '/inbox/ocr');
            final form = options.data as FormData;
            expect(form.fields.single.value, text);
            if (image == null) {
              expect(form.files, isEmpty);
            } else {
              expect(form.files.single.value.contentType.toString(), 'image/$format');
              expect(form.files.single.value.filename, format == 'webp' ? 'struk.webp' : 'struk.jpg');
            }
            final bytes = (await form.finalize().toList()).expand((b) => b).toList();
            expect(utf8.decode(bytes, allowMalformed: true), contains(text));
            expect(utf8.decode(bytes, allowMalformed: true), isNot(contains('charset=iso-8859')));
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 201,
                data: {'item': inboxJson(99, source: 'ocr')},
              ),
            );
          },
        ),
      );
      await InboxRepository(dio).uploadReceipt(text: text, image: image, format: format == 'text-only' ? 'jpeg' : format);
    });
  }
}
