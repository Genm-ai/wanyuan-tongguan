import 'dart:async';
import 'dart:io';

/// 流式拷贝取消（导入加固批）：拷贝被 [copyFileStreaming] 的
/// isCancelled 喊停时抛这个，调用方按「已取消」收尾（区别于
/// 真失败，不落失败记录）。
class StreamCopyCancelled implements Exception {
  const StreamCopyCancelled();

  @override
  String toString() => 'StreamCopyCancelled';
}

/// 分块流式拷贝：整文件不进内存，进度按已落盘字节增量回调，
/// 每块之间查一次取消；失败/取消都删半截目标文件，目标不留
/// 半成品。回实际拷贝的字节数。
///
/// 导入链里大文件（GB 级 .db）落槽专用：dart:io 的
/// [File.copy] 没有进度也没有取消，长拷贝在界面上就是无声
/// 卡死，低内存机型上更分不清是慢还是死。
///
/// 背压（2026-12-14 126 导入卡死定根）：旧实现 `sink.add`
/// 不等落盘就继续读，860MB 库先整份堆进 IOSink 内存队列，
/// 进度报的是「已读」不是「已写」——进度条冲到九成多、
/// 剩余 1 秒，然后 flush 阶段真写盘要很久甚至内存吃紧假死，
/// 界面停在「正在复制数据库 已处理 0 条」不动。改
/// RandomAccessFile 逐块 await writeFrom：一块落盘才读下一
/// 块、才报进度，驻留内存恒为一块，进度与真实落盘一致。
///
/// 停滞超时：单块读或写超过 [stallTimeout] 没动静判定卡住
/// 抛 TimeoutException 明示收尾（调用方转中文报错），不许
/// 无限停在复制界面。正常逐块读写远快于此上限，不误伤慢盘。
Future<int> copyFileStreaming(
  File source,
  File dest, {
  void Function(int copiedBytes)? onProgressBytes,
  bool Function()? isCancelled,
  Duration stallTimeout = const Duration(seconds: 120),
}) async {
  await dest.parent.create(recursive: true);
  final raf = await dest.open(mode: FileMode.write);
  var copied = 0;
  // StreamIterator+moveNext 超时而非 Stream.timeout：源打开
  // 本身阻塞时 Stream.timeout 不触发（实测），Future.timeout
  // 的计时器独立、必触发，停滞才真能明示收尾。
  final iterator = StreamIterator(source.openRead());
  try {
    while (await iterator.moveNext().timeout(stallTimeout)) {
      if (isCancelled?.call() ?? false) {
        throw const StreamCopyCancelled();
      }
      final chunk = iterator.current;
      await raf.writeFrom(chunk).timeout(stallTimeout);
      copied += chunk.length;
      onProgressBytes?.call(copied);
    }
    await raf.flush().timeout(stallTimeout);
  } catch (_) {
    unawaited(iterator.cancel().catchError((_) {}));
    try {
      await raf.close();
    } catch (_) {}
    try {
      if (dest.existsSync()) await dest.delete();
    } catch (_) {}
    rethrow;
  }
  await raf.close();
  return copied;
}
