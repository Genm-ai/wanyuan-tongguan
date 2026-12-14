import 'package:flutter/material.dart';

import '../widgets/tab_picker_return_bar.dart';
import 'cloud_drive_screen.dart';
import 'cloud_multimedia_body.dart';
import 'mp_auto_offline_page.dart';

/// 网盘底部导航页（2026-12-14 用户令）：网盘从首页顶部分类
/// 移到底部导航栏；每个底部页签顶部只显示自己独立分类——
/// 网盘顶部只显网盘分类（多媒体/自动化离线/账号管理），
/// 短剧/影视/小说/漫画/听书等其他分类在此不可见。
class CloudTabPage extends StatefulWidget {
  const CloudTabPage({
    super.key,
    this.tabPickerIds = const [],
    this.onPickTab,
  });

  /// 返回选择页签（实验版）：可选页签序列 + 选中回调，
  /// 齐备时网盘分类上方常驻返回入口。正式版恒空。
  final List<String> tabPickerIds;
  final ValueChanged<String>? onPickTab;

  /// 网盘页顶部独立分类（顺序即显示顺序）。
  static const List<String> categories = ['多媒体', '自动化离线', '账号管理'];

  @override
  State<CloudTabPage> createState() => _CloudTabPageState();
}

class _CloudTabPageState extends State<CloudTabPage> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          if (widget.onPickTab != null)
            TabPickerReturnBar(
              currentId: 'cloud',
              tabIds: widget.tabPickerIds,
              onSelect: widget.onPickTab!,
            ),
          SizedBox(
            height: 46,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: CloudTabPage.categories.length,
              separatorBuilder: (_, _) => const SizedBox(width: 20),
              itemBuilder: (context, i) {
                final selected = i == _index;
                return GestureDetector(
                  key: ValueKey('cloud_category_$i'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _index = i),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        CloudTabPage.categories[i],
                        style: TextStyle(
                          fontSize: selected ? 17 : 15,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected
                              ? Colors.white
                              : Colors.white.withValues(alpha: 0.72),
                        ),
                      ),
                      const SizedBox(height: 5),
                      Container(
                        width: 16,
                        height: 2.5,
                        decoration: BoxDecoration(
                          color: selected
                              ? Theme.of(context).colorScheme.primary
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          Expanded(
            child: IndexedStack(
              index: _index,
              children: const [
                CloudMultimediaBody(),
                MpAutoOfflinePage(),
                // 账号管理在 Expanded 里有界高度，必须自滚；
                // embedded 是给外层 sliver 贴合用的禁滚动模式，
                // 用在这里整页滑不动、下面网盘看不到。
                CloudDriveBody(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
