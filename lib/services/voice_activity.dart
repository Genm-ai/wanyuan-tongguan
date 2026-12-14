import 'dart:math';
import 'dart:typed_data';

/// 音轨语音段检测（供音轨翻译切段）：自适应能量 + 过零率 VAD，
/// 纯 Dart 离线跑，零模型体积。Silero 本体是 ONNX 模型（MIT，
/// 模型约 2MB）但要引 ONNX Runtime 原生库（arm64 约 25MB+），
/// 与壳体积口径冲突；这里做等价功能的自研实现，接口形状与
/// Silero VAD 一致（PCM → 语音段时间轴），日后换模型不改调用方。
class VoiceSegment {
  const VoiceSegment({required this.startMs, required this.endMs});

  final int startMs;
  final int endMs;

  int get durationMs => endMs - startMs;

  @override
  String toString() => 'VoiceSegment($startMs-$endMs)';
}

class VoiceActivityDetector {
  const VoiceActivityDetector({
    this.frameMs = 30,
    this.minSpeechMs = 250,
    this.minSilenceMs = 400,
    this.padMs = 120,
  });

  final int frameMs;
  final int minSpeechMs;
  final int minSilenceMs;
  final int padMs;

  /// [pcm16] 单声道 16bit 小端 PCM；[sampleRate] 采样率（Hz）。
  /// 回语音段列表（毫秒，已合并短停顿、去掉过短噪声段、两端留垫）。
  List<VoiceSegment> detect(Uint8List pcm16, {int sampleRate = 16000}) {
    final frameSamples = sampleRate * frameMs ~/ 1000;
    if (frameSamples <= 0) return const [];
    final totalSamples = pcm16.length ~/ 2;
    final frameCount = totalSamples ~/ frameSamples;
    if (frameCount == 0) return const [];
    final data = ByteData.sublistView(pcm16);

    final energies = List<double>.filled(frameCount, 0);
    final zcrs = List<double>.filled(frameCount, 0);
    for (var f = 0; f < frameCount; f++) {
      var sumSq = 0.0;
      var crossings = 0;
      var prev = 0;
      final base = f * frameSamples;
      for (var i = 0; i < frameSamples; i++) {
        final sample = data.getInt16((base + i) * 2, Endian.little);
        sumSq += sample * sample;
        if (i > 0 && (sample >= 0) != (prev >= 0)) crossings++;
        prev = sample;
      }
      energies[f] = sqrt(sumSq / frameSamples);
      zcrs[f] = crossings / frameSamples;
    }

    // 自适应噪声底：取能量 20 分位为噪声估计，门限 = 噪声底的
    // 3.2 倍且不低于绝对下限（防全静音把底噪当语音）。
    final sorted = [...energies]..sort();
    final noiseFloor = sorted[(frameCount * 0.2).floor().clamp(0, frameCount - 1)];
    final threshold = max(noiseFloor * 3.2, 180.0);

    final speech = List<bool>.generate(frameCount, (f) {
      // 能量过门且过零率在语音常见范围（过高多为噪声/齿音爆点，
      // 单帧不判死，靠后面的最短语音段过滤）。
      return energies[f] > threshold && zcrs[f] < 0.45;
    });

    // 原始段 → 合并短停顿 → 去过短段 → 两端留垫。
    final raw = <VoiceSegment>[];
    var start = -1;
    for (var f = 0; f <= frameCount; f++) {
      final on = f < frameCount && speech[f];
      if (on && start < 0) start = f;
      if (!on && start >= 0) {
        raw.add(
          VoiceSegment(startMs: start * frameMs, endMs: f * frameMs),
        );
        start = -1;
      }
    }
    final merged = <VoiceSegment>[];
    for (final seg in raw) {
      if (merged.isNotEmpty &&
          seg.startMs - merged.last.endMs <= minSilenceMs) {
        merged[merged.length - 1] = VoiceSegment(
          startMs: merged.last.startMs,
          endMs: seg.endMs,
        );
      } else {
        merged.add(seg);
      }
    }
    final totalMs = frameCount * frameMs;
    return [
      for (final seg in merged)
        if (seg.durationMs >= minSpeechMs)
          VoiceSegment(
            startMs: max(0, seg.startMs - padMs),
            endMs: min(totalMs, seg.endMs + padMs),
          ),
    ];
  }

  /// WAV（PCM16）解析：回 (采样率, PCM 数据)，非 PCM16 回 null。
  static ({int sampleRate, Uint8List pcm16})? parseWavPcm16(
    Uint8List bytes,
  ) {
    if (bytes.length < 44) return null;
    final data = ByteData.sublistView(bytes);
    String tag(int offset) =>
        String.fromCharCodes(bytes.sublist(offset, offset + 4));
    if (tag(0) != 'RIFF' || tag(8) != 'WAVE') return null;
    var offset = 12;
    int? sampleRate;
    int? channels;
    int? bitsPerSample;
    int? audioFormat;
    while (offset + 8 <= bytes.length) {
      final id = tag(offset);
      final size = data.getUint32(offset + 4, Endian.little);
      final body = offset + 8;
      if (id == 'fmt ' && size >= 16) {
        audioFormat = data.getUint16(body, Endian.little);
        channels = data.getUint16(body + 2, Endian.little);
        sampleRate = data.getUint32(body + 4, Endian.little);
        bitsPerSample = data.getUint16(body + 14, Endian.little);
      } else if (id == 'data') {
        if (audioFormat != 1 || bitsPerSample != 16 || sampleRate == null) {
          return null;
        }
        final end = min(bytes.length, body + size);
        var pcm = Uint8List.sublistView(bytes, body, end);
        if ((channels ?? 1) == 2) {
          // 双声道混单声道。
          final mono = Uint8List(pcm.length ~/ 2);
          final src = ByteData.sublistView(pcm);
          final dst = ByteData.sublistView(mono);
          for (var i = 0; i + 4 <= pcm.length; i += 4) {
            final l = src.getInt16(i, Endian.little);
            final r = src.getInt16(i + 2, Endian.little);
            dst.setInt16(i ~/ 2, (l + r) ~/ 2, Endian.little);
          }
          pcm = mono;
        } else if ((channels ?? 1) != 1) {
          return null;
        }
        return (sampleRate: sampleRate, pcm16: pcm);
      }
      offset = body + size + (size.isOdd ? 1 : 0);
    }
    return null;
  }
}
