import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/auth/preset_pool.dart';

void main() {
  test('预置30万加密池本地解密命中/不命中', () {
    final blob = File('assets/auth/preset_pool.bin').readAsBytesSync();
    expect(blob.length, 9600044);
    expect(
      presetPoolLookup(blob,
          '00008617e61850725c2cfd8453b9c6272b69c8519bface94fa88afd6b1a31c48'),
      1805196972,
    );
    expect(
      presetPoolLookup(blob,
          'ffffaac9d94565fc15dcba2a26497cfc1b29d8189202dd3ee725f8d16105d430'),
      1805196972,
    );
    expect(presetPoolLookup(blob, '00' * 32), isNull);
  });
}
