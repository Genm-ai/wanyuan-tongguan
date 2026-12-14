
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/js_bridge.dart';
import 'dart:typed_data';

import 'package:fqapp/services/js_catvod_runtime.dart';
import 'dart:io';
import 'dart:math';

import 'package:fqapp/services/ocr_service.dart';
import 'dart:convert';

import 'package:fqapp/services/bluray_iso.dart';
import 'package:fqapp/services/thunder_engine.dart';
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

  group('蓝光 ISO', () {
    // 造最小 ISO9660：根目录含 BDMV/STREAM/00001.M2TS;1 与 BDJO。
    Uint8List record(int extent, int size, int flags, String name) {
      final nameBytes = name.codeUnits;
      final len = 33 + nameBytes.length + (nameBytes.length.isEven ? 1 : 0);
      final b = Uint8List(len);
      final d = ByteData.sublistView(b);
      b[0] = len;
      d.setUint32(2, extent, Endian.little);
      d.setUint32(10, size, Endian.little);
      b[25] = flags;
      b[32] = nameBytes.length;
      b.setRange(33, 33 + nameBytes.length, nameBytes);
      return b;
    }

    Future<File> makeIso() async {
      const sector = 2048;
      final iso = Uint8List(sector * 28);
      // PVD 扇区 16
      final pvd = 16 * sector;
      iso[pvd] = 1;
      iso.setRange(pvd + 1, pvd + 6, 'CD001'.codeUnits);
      // 根目录记录指向扇区 20
      iso.setRange(pvd + 156, pvd + 156 + 34,
          record(20, sector, 2, '\x00').sublist(0, 34));
      // 根目录扇区 20: . .. BDMV
      var off = 20 * sector;
      for (final r in [
        record(20, sector, 2, '\x00'),
        record(20, sector, 2, '\x01'),
        record(21, sector, 2, 'BDMV'),
      ]) {
        iso.setRange(off, off + r.length, r);
        off += r.length;
      }
      // BDMV 扇区 21: STREAM BDJO
      off = 21 * sector;
      for (final r in [
        record(21, sector, 2, '\x00'),
        record(20, sector, 2, '\x01'),
        record(22, sector, 2, 'STREAM'),
        record(23, sector, 2, 'BDJO'),
      ]) {
        iso.setRange(off, off + r.length, r);
        off += r.length;
      }
      // STREAM 扇区 22: 主片扇区 24 起 5000 字节
      off = 22 * sector;
      for (final r in [
        record(22, sector, 2, '\x00'),
        record(21, sector, 2, '\x01'),
        record(24, 5000, 0, '00001.M2TS;1'),
      ]) {
        iso.setRange(off, off + r.length, r);
        off += r.length;
      }
      // BDJO 扇区 23
      off = 23 * sector;
      for (final r in [
        record(23, sector, 2, '\x00'),
        record(21, sector, 2, '\x01'),
        record(24, 10, 0, '00000.BDJO;1'),
      ]) {
        iso.setRange(off, off + r.length, r);
        off += r.length;
      }
      for (var i = 0; i < 5000; i++) {
        iso[24 * sector + i] = i % 251;
      }
      final file = File(
        '${Directory.systemTemp.path}/bd_test_${DateTime.now().microsecondsSinceEpoch}.iso',
      );
await file.writeAsBytes(iso);
      return file;
    }

    test('解析主片与 BD-J 检出，Range 代理可读', () async {
      final file = await makeIso();
      addTearDown(() => file.delete());
      final info = await BlurayIso.inspect(file.path);
      expect(info.hasBdJ, isTrue);
      expect(info.mainFeature?.path, 'BDMV/STREAM/00001.M2TS');
      expect(info.mainFeature?.size, 5000);
      final url = await BlurayIso.mainFeaturePlayUrl(file.path);
      HttpOverrides.global = null;
      final client = HttpClient();
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=100-199');
      final resp = await req.close();
      expect(resp.statusCode, 206);
      final body = await resp.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(body.length, 100);
      expect(body.first, 100 % 251);
      client.close(force: true);
    });
  });

  group('Thunder 点播引擎', () {
    test('磁力/thunder/ED2K 解析', () {
      final magnet = parseMagnet(
        'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567'
        '&dn=test&tr=udp%3A%2F%2Ftracker.example%3A1337%2Fannounce',
      );
      expect(magnet?.infoHashHex,
          '0123456789abcdef0123456789abcdef01234567');
      expect(magnet?.trackers.single, contains('tracker.example'));
      final thunder =
          'thunder://${base64.encode(utf8.encode('AAftp://h/f.mp4ZZ'))}';
      expect(decodeThunderUrl(thunder), 'ftp://h/f.mp4');
      final ed2k = parseEd2k(
        'ed2k://|file|movie.mp4|123456|0123456789abcdef0123456789abcdef|/',
      );
      expect(ed2k?.name, 'movie.mp4');
      expect(ed2k?.size, 123456);
      expect(isThunderPlayableUrl('magnet:?xt=urn:btih:aa'), isTrue);
      expect(isThunderPlayableUrl('https://h/v.mp4'), isFalse);
    });

    test('种子文件解析与主文件挑选', () {
      final info = <String, Object?>{
        'name': 'pack',
        'piece length': 262144,
        'pieces': Uint8List(40),
        'files': [
          {
            'length': 100,
            'path': ['readme.txt'],
          },
          {
            'length': 5000,
            'path': ['movie.mkv'],
          },
        ],
      };
      final torrent = bencode({
        'announce': 'udp://tracker.example:1337/announce',
        'info': info,
      });
      final meta = TorrentMeta.parseTorrentBytes(torrent);
      expect(meta.name, 'pack');
      expect(meta.pieceCount, 2);
      expect(meta.mainFile.path, 'movie.mkv');
      expect(meta.mainFile.offset, 100);
      expect(meta.trackers.single, contains('tracker.example'));
    });

    test('bencode 往返', () {
      final value = {
        'a': 42,
        'b': ['x', 'y'],
      };
      final decoded = bdecode(bencode(value)) as Map<String, Object?>;
      expect(decoded['a'], 42);
      expect((decoded['b'] as List).length, 2);
    });

    test('FTP Range 读取（本地假服务器）', () async {
      HttpOverrides.global = null;
      final payload = Uint8List.fromList(
        List.generate(1000, (i) => i % 253),
      );
      final dataServer = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      var restOffset = 0;
      dataServer.listen((socket) {
        socket.add(payload.sublist(restOffset));
        socket.close();
      });
      final control = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      control.listen((socket) {
        socket.write('220 ready\r\n');
        var pending = '';
        socket.listen((chunk) {
          pending += utf8.decode(chunk);
          while (pending.contains('\r\n')) {
            final index = pending.indexOf('\r\n');
            final line = pending.substring(0, index);
            pending = pending.substring(index + 2);
            if (line.startsWith('USER')) {
              socket.write('331 need pass\r\n');
            } else if (line.startsWith('PASS')) {
              socket.write('230 ok\r\n');
            } else if (line.startsWith('TYPE')) {
              socket.write('200 ok\r\n');
            } else if (line.startsWith('SIZE')) {
              socket.write('213 ${payload.length}\r\n');
            } else if (line.startsWith('PASV')) {
              final port = dataServer.port;
              socket.write(
                '227 Entering Passive Mode (127,0,0,1,${port ~/ 256},${port % 256})\r\n',
              );
            } else if (line.startsWith('REST')) {
              restOffset = int.parse(line.split(' ').last);
              socket.write('350 ok\r\n');
            } else if (line.startsWith('RETR')) {
              socket.write('150 opening\r\n');
              Future<void>.delayed(
                const Duration(milliseconds: 50),
                () => socket.write('226 done\r\n'),
              );
            }
          }
        });
      });
      addTearDown(() async {
        await control.close();
        await dataServer.close();
      });
      final source = FtpRangeSource(
        Uri.parse('ftp://127.0.0.1:${control.port}/movie.mp4'),
      );
      expect(await source.size(), 1000);
      final slice = await source.readRange(100, 199);
      expect(slice.length, 100);
      expect(slice.first, 100 % 253);
    });
  });
}
