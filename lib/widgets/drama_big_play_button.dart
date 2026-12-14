import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

/// 中间短剧全屏视频流大播放按钮（鸿蒙影视实验版，2026-12-14
/// 用户令「要大播放器按钮」）：画面中央 88dp 磨砂圆盘大钮，
/// 暂停时显大播放三角（全不透明），播放时显暂停双杠（半透明
/// 不挡画面），点按切换播放/暂停。正式版不用此件，零变化。
class DramaBigPlayButton extends StatelessWidget {
  const DramaBigPlayButton({
    super.key,
    required this.playing,
    required this.onTap,
  });

  final bool playing;
  final VoidCallback onTap;

  static const double size = 88;

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      opacity: playing ? 0.45 : 1.0,
      child: Material(
        color: const Color(0x59000000),
        shape: const CircleBorder(
          side: BorderSide(color: Color(0x4DFFFFFF), width: 1.5),
        ),
        elevation: 8,
        shadowColor: const Color(0x33000000),
        child: InkWell(
          key: const Key('drama_big_play_button'),
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: size,
            height: size,
            child: Center(
              child: Padding(
                padding: EdgeInsets.only(left: playing ? 0 : 5),
                child: Icon(
                  playing ? LucideIcons.pause : LucideIcons.play,
                  size: 44,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
