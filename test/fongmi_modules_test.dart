
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/js_bridge.dart';
import 'dart:typed_data';

import 'package:fqapp/services/js_catvod_runtime.dart';
import 'dart:math';

import 'package:fqapp/services/ocr_service.dart';
import 'package:fqapp/services/voice_activity.dart';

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

  group('语音段检测 VAD', () {
    Uint8List pcm(List<(int, int)> spansMs, int totalMs) {
      const rate = 16000;
      final samples = totalMs * rate ~/ 1000;
      final bytes = Uint8List(samples * 2);
      final data = ByteData.sublistView(bytes);
      for (var i = 0; i < samples; i++) {
        final ms = i * 1000 ~/ rate;
        final loud = spansMs.any((s) => ms >= s.$1 && ms < s.$2);
        final v = loud ? (sin(i * 0.11) * 9000).round() : 20;
        data.setInt16(i * 2, v, Endian.little);
      }
      return bytes;
    }

    test('检出两段语音并合并短停顿', () {
      final segs = const VoiceActivityDetector().detect(
        pcm([(500, 1500), (1700, 2600), (4000, 5200)], 6000),
      );
      expect(segs.length, 2);
      expect(segs[0].startMs, lessThan(600));
      expect(segs[0].endMs, greaterThan(2500));
      expect(segs[1].startMs, inInclusiveRange(3800, 4100));
    });

    test('全静音无段', () {
      expect(const VoiceActivityDetector().detect(pcm([], 2000)), isEmpty);
    });

    test('WAV PCM16 解析与双声道混音', () {
      final body = pcm([(0, 100)], 100);
      final wav = Uint8List(44 + body.length);
      final d = ByteData.sublistView(wav);
      wav.setRange(0, 4, 'RIFF'.codeUnits);
      d.setUint32(4, 36 + body.length, Endian.little);
      wav.setRange(8, 12, 'WAVE'.codeUnits);
      wav.setRange(12, 16, 'fmt '.codeUnits);
      d.setUint32(16, 16, Endian.little);
      d.setUint16(20, 1, Endian.little);
      d.setUint16(22, 1, Endian.little);
      d.setUint32(24, 16000, Endian.little);
      d.setUint32(28, 32000, Endian.little);
      d.setUint16(32, 2, Endian.little);
      d.setUint16(34, 16, Endian.little);
      wav.setRange(36, 40, 'data'.codeUnits);
      d.setUint32(40, body.length, Endian.little);
      wav.setRange(44, wav.length, body);
      final parsed = VoiceActivityDetector.parseWavPcm16(wav);
      expect(parsed?.sampleRate, 16000);
      expect(parsed?.pcm16.length, body.length);
      expect(VoiceActivityDetector.parseWavPcm16(Uint8List(10)), isNull);
    });
  });
}
