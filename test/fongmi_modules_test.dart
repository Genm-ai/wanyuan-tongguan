
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/js_bridge.dart';
import 'dart:typed_data';

import 'package:fqapp/services/js_catvod_runtime.dart';
import 'package:fqapp/services/ocr_service.dart';

void main() {
  group('Node.js 片源兼容层', () {
    test('Node 风格识别', () {
      expect(isNodeStyleScript("const x=require('crypto');"), isTrue);
      expect(isNodeStyleScript('module.exports={homeContent(){}}'), isTrue);
      expect(isNodeStyleScript('Buffer.from("a")'), isTrue);
      expect(isNodeStyleScript('function homeContent(){return {}}'), isFalse);
    });

    test('垫片含核心模块与 module/exports', () {
      for (final needle in [
        'globalThis.Buffer',
        'globalThis.process',
        'globalThis.require',
        'module.exports',
      ]) {
        expect(nodeCompatPrelude, contains(needle), reason: needle);
      }
    });

    test('驱动脚本从 module.exports 找函数', () {
      final driver = buildJsDriverScript(
        script: 'module.exports={homeContent(){return {list:[]}}}',
        operation: 'home',
      );
      expect(driver, contains('module.exports'));
      expect(driver, contains('exp[name]'));
    });
  });

  group('OCR', () {
    test('验证码清洗与 SRT 时间轴', () {
      expect(OcrService.captchaText(' aB 3-4 x! '), 'aB34x');
      expect(OcrService.srtTimestamp(3723004), '01:02:03,004');
      expect(OcrService.srtTimestamp(-5), '00:00:00,000');
    });

    test('图形字幕转 SRT 跳过空识别', () async {
      final cues = [
        GraphicSubtitleCue(
          startMs: 1000,
          endMs: 2500,
          imageBytes: Uint8List.fromList([1]),
        ),
        GraphicSubtitleCue(
          startMs: 3000,
          endMs: 4000,
          imageBytes: Uint8List.fromList([2]),
        ),
      ];
      var call = 0;
      final srt = await OcrService.graphicCuesToSrt(
        cues,
        recognizer: (bytes) async => OcrResult(
          text: call++ == 0 ? '你好世界' : '  ',
          lines: const [],
        ),
      );
      expect(srt, contains('00:00:01,000 --> 00:00:02,500'));
      expect(srt, contains('你好世界'));
      expect(srt, isNot(contains('00:00:03,000')));
    });
  });
}
