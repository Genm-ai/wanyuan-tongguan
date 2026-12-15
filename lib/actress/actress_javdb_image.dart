import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'actress_adapter_http.dart' show ContentHttp;
import 'actress_javdb_api.dart' show javdbDecryptImageBytes, javdbIsImageUrl;

/// 演员库通用网络图：JavDB 图床（jdbstatic.com /
/// spfcas.com）的图字节带
/// XOR 加密，必须先取字节解密再显示（普通 Image.network 解
/// 不出）；其余图走 Image.network。两种路径都带加载占位与
/// 失败占位（失败显示深色块 + 可选点按重试），不许出现「看
/// 起来像没图」的无声空白（2026-11-27 sigl-020 海报实报：
/// 地址完好、弱网卡在加载中，旧页没进度没重试像没封面）。
class ActressNetImage extends StatelessWidget {
  const ActressNetImage({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.onRetry,
    this.fallbackUrl = '',
  });

  final String url;
  final BoxFit fit;

  /// 图在框内的对齐（详情背景 contain 完整显示时顶对齐）。
  final Alignment alignment;

  /// 失败占位上的点按回调（海报位传重载，其余可不传）。
  final VoidCallback? onRetry;

  /// 主图取不到时的备用图（如 JavDB cover 失败落 thumb/
  /// 剧照）：备用图也失败才显占位，不许一图失败就没封面
  /// （129 自动化离线发现卡片封面全占位实报）。
  final String fallbackUrl;

  @override
  Widget build(BuildContext context) {
    if (url.isEmpty) {
      return fallbackUrl.isNotEmpty && fallbackUrl != url
          ? ActressNetImage(url: fallbackUrl, fit: fit,
              alignment: alignment, onRetry: onRetry)
          : const _ImagePlaceholder();
    }
    if (javdbIsImageUrl(url)) {
      return _JavdbDecodedImage(url: url, fit: fit, alignment: alignment,
          onRetry: onRetry, fallbackUrl: fallbackUrl);
    }
    final origin = Uri.tryParse(url);
    return Image.network(
      url,
      fit: fit,
      alignment: alignment,
      // 普通图床（JavPK/1wk/LTXlib 封面）多有防盗链：带
      // 浏览器 UA + 同源 Referer，不带常被回绝只剩占位。
      headers: {
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
            'AppleWebKit/537.36 (KHTML, like Gecko) '
            'Chrome/126.0 Safari/537.36',
        if (origin != null && origin.host.isNotEmpty)
          'Referer': '${origin.scheme}://${origin.host}/',
      },
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return const _ImagePlaceholder(loading: true);
      },
      errorBuilder: (context, error, stack) =>
          fallbackUrl.isNotEmpty && fallbackUrl != url
              ? ActressNetImage(url: fallbackUrl, fit: fit,
                  alignment: alignment, onRetry: onRetry)
              : _ImagePlaceholder(onRetry: onRetry),
    );
  }
}

class _ImagePlaceholder extends StatelessWidget {
  const _ImagePlaceholder({this.loading = false, this.onRetry});

  final bool loading;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onRetry,
      child: Container(
        color: const Color(0xFF1B1426),
        alignment: Alignment.center,
        child: loading
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(
                onRetry == null
                    ? Icons.image_not_supported_outlined
                    : Icons.refresh_rounded,
                color: Colors.white24,
                size: 26,
              ),
      ),
    );
  }
}

/// JavDB 图床图：取原始字节 → XOR 解密 → 内存图。进程内简
/// 单缓存（同一地址不重复取）。
class _JavdbDecodedImage extends StatefulWidget {
  const _JavdbDecodedImage({
    required this.url,
    required this.fit,
    this.alignment = Alignment.center,
    this.onRetry,
    this.fallbackUrl = '',
  });

  final String url;
  final BoxFit fit;
  final Alignment alignment;
  final VoidCallback? onRetry;
  final String fallbackUrl;

  @override
  State<_JavdbDecodedImage> createState() => _JavdbDecodedImageState();
}

class _JavdbDecodedImageState extends State<_JavdbDecodedImage> {
  static final _cache = <String, Uint8List>{};
  static ContentHttp? _http;

  Uint8List? _bytes;
  var _failed = false;
  var _stamp = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_JavdbDecodedImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _load();
  }

  Future<void> _load() async {
    final url = widget.url;
    final cached = _cache[url];
    if (cached != null) {
      setState(() {
        _bytes = cached;
        _failed = false;
      });
      return;
    }
    final stamp = ++_stamp;
    // 取图多路重试：带 Referer（jar 版 picProxy 口径）→
    // 不带 → 镜像 Referer；任一路拿到真图字节（解密后魔数
    // 对）即用。129 实报发现卡片封面全占位：单路取图被图
    // 床回绝/回挑战页就没图，且回的非图字节旧链不验魔数
    // 直接缓存、Image.memory 解不出也只剩占位。
    const headerVariants = <Map<String, String>>[
      {'Referer': 'https://javdb.com/'},
      {},
      {'Referer': 'https://javdb580.com/'},
    ];
    for (final headers in headerVariants) {
      try {
        final http = _http ??= ContentHttp();
        final raw = await http.getRaw(
          url,
          headers: headers,
          timeout: const Duration(seconds: 10),
        );
        if (!mounted || stamp != _stamp) return;
        if (raw.statusCode < 200 || raw.statusCode >= 300) continue;
        final decoded = javdbDecryptImageBytes(raw.bodyBytes);
        if (!_looksLikeImage(decoded)) continue;
        _cache[url] = decoded;
        setState(() {
          _bytes = decoded;
          _failed = false;
        });
        return;
      } catch (_) {
        if (!mounted || stamp != _stamp) return;
      }
    }
    if (!mounted || stamp != _stamp) return;
    setState(() => _failed = true);
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes != null) {
      return Image.memory(
        bytes,
        fit: widget.fit,
        alignment: widget.alignment,
        errorBuilder: (context, error, stack) =>
            _ImagePlaceholder(onRetry: widget.onRetry),
      );
    }
    if (_failed) {
      if (widget.fallbackUrl.isNotEmpty &&
          widget.fallbackUrl != widget.url) {
        return ActressNetImage(
          url: widget.fallbackUrl,
          fit: widget.fit,
          alignment: widget.alignment,
          onRetry: widget.onRetry,
        );
      }
      return _ImagePlaceholder(
        onRetry:
            widget.onRetry ??
            () {
              setState(() => _failed = false);
              _load();
            },
      );
    }
    return const _ImagePlaceholder(loading: true);
  }
}


/// 解密后是不是真图（JPEG/PNG/GIF/WEBP 魔数）：图床回挑战
/// 页/错误页时字节不是图，不许缓存冒充封面。
bool _looksLikeImage(Uint8List b) {
  if (b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) {
    return true;
  }
  if (b.length >= 4 && b[0] == 0x89 && b[1] == 0x50 &&
      b[2] == 0x4E && b[3] == 0x47) {
    return true;
  }
  if (b.length >= 4 && b[0] == 0x47 && b[1] == 0x49 &&
      b[2] == 0x46 && b[3] == 0x38) {
    return true;
  }
  if (b.length >= 12 && b[0] == 0x52 && b[1] == 0x49 &&
      b[2] == 0x46 && b[3] == 0x46 && b[8] == 0x57 &&
      b[9] == 0x45 && b[10] == 0x42 && b[11] == 0x50) {
    return true;
  }
  return false;
}
