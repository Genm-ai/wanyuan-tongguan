import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 离线 OCR（ML Kit 中文模型随包，见 OcrBridge.kt）：图形字幕
/// 转文字、验证码图片识别供片源用。不联网、不依赖 Play 服务。
class OcrLine {
  const OcrLine({required this.text, this.confidence = -1});

  final String text;
  final double confidence;
}

class OcrResult {
  const OcrResult({required this.text, required this.lines});

  final String text;
  final List<OcrLine> lines;
}

/// 一条图形字幕图片（PGS/DVB 截帧）及其时间轴。
class GraphicSubtitleCue {
  const GraphicSubtitleCue({
    required this.startMs,
    required this.endMs,
    required this.imageBytes,
  });

  final int startMs;
  final int endMs;
  final Uint8List imageBytes;
}

class OcrService {
  OcrService._();

  static const _channel = MethodChannel('juhe/ocr');

  @visibleForTesting
  static bool debugProbeOnNonAndroid = false;

  static Future<bool> available() async {
    if (!Platform.isAndroid && !debugProbeOnNonAndroid) return false;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('status');
      return raw?['available'] == true;
    } catch (_) {
      return false;
    }
  }

  static Future<OcrResult> recognize(Uint8List imageBytes) async {
    if (imageBytes.isEmpty) throw StateError('OCR 图片为空');
    final raw = await _channel.invokeMapMethod<String, dynamic>(
      'recognize',
      {'bytes': imageBytes},
    );
    if (raw == null) throw StateError('OCR 无回包');
    final lines = <OcrLine>[];
    final rawLines = raw['lines'];
    if (rawLines is List) {
      for (final row in rawLines) {
        if (row is Map && row['text'] is String) {
          lines.add(
            OcrLine(
              text: row['text'] as String,
              confidence: (row['confidence'] as num?)?.toDouble() ?? -1,
            ),
          );
        }
      }
    }
    return OcrResult(text: (raw['text'] as String?) ?? '', lines: lines);
  }

  /// 验证码清洗：只留字母数字，去空格与常见误认符号。
  static String captchaText(String raw) =>
      raw.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');

  static Future<String> recognizeCaptcha(Uint8List imageBytes) async =>
      captchaText((await recognize(imageBytes)).text);

  /// 图形字幕图片序列 → SRT 文本（识别为空的条跳过，时间轴原样）。
  static Future<String> graphicCuesToSrt(
    List<GraphicSubtitleCue> cues, {
    Future<OcrResult> Function(Uint8List bytes)? recognizer,
  }) async {
    final recognizeFn = recognizer ?? recognize;
    final buffer = StringBuffer();
    var index = 0;
    for (final cue in cues) {
      final result = await recognizeFn(cue.imageBytes);
      final text = result.text.trim();
      if (text.isEmpty) continue;
      index++;
      buffer
        ..writeln(index)
        ..writeln('${srtTimestamp(cue.startMs)} --> ${srtTimestamp(cue.endMs)}')
        ..writeln(text)
        ..writeln();
    }
    return buffer.toString();
  }

  static String srtTimestamp(int ms) {
    final clamped = ms < 0 ? 0 : ms;
    final h = clamped ~/ 3600000;
    final m = (clamped % 3600000) ~/ 60000;
    final s = (clamped % 60000) ~/ 1000;
    final milli = clamped % 1000;
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(h)}:${two(m)}:${two(s)},'
        '${milli.toString().padLeft(3, '0')}';
  }
}
