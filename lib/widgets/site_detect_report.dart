// 一键检测报告弹窗（2026-12-08 用户令「检测完弹报告」）。
//
// 检测是后台静默跑的，站点库弹窗可能已经关了，所以报告走
// **根导航**：主程序首帧后把导航键 bind 进来（main.dart，与
// ExternalIntakePresenter 同点位），弹窗从根上出，不依赖是谁点的。
// 没有根键时（测试/单页）退回调用方给的 context。

import 'package:flutter/material.dart';

import '../services/site_detect_batch.dart';
import '../services/source_detect.dart';
import '../services/source_purge.dart';
import 'xp/xp_dialog.dart';

class SiteDetectReportPresenter {
  SiteDetectReportPresenter._();

  static final SiteDetectReportPresenter instance =
      SiteDetectReportPresenter._();

  /// 测试用新实例（生产只用 [instance] 单例）。
  @visibleForTesting
  factory SiteDetectReportPresenter.testInstance() =>
      SiteDetectReportPresenter._();

  GlobalKey<NavigatorState>? _navigatorKey;

  /// 绑定根导航键（幂等，只认第一次）。
  void bind(GlobalKey<NavigatorState> navigatorKey) {
    _navigatorKey ??= navigatorKey;
  }

  Future<void> show(
    List<DetectOutcome> outcomes, {
    BuildContext? fallbackContext,
  }) async {
    if (outcomes.isEmpty) return;
    final navigatorContext = _navigatorKey?.currentState?.overlay?.context;
    final context = navigatorContext ?? fallbackContext;
    if (context == null || !context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => SiteDetectReportDialog(outcomes: outcomes),
    );
  }
}

/// 检测报告：有几个可用、几个部分可用、几个失效，失效的逐条列名。
class SiteDetectReportDialog extends StatelessWidget {
  const SiteDetectReportDialog({super.key, required this.outcomes});

  final List<DetectOutcome> outcomes;

  @override
  Widget build(BuildContext context) {
    final usable = [
      for (final outcome in outcomes)
        if (outcome.state == DetectState.ok) outcome,
    ];
    final partial = [
      for (final outcome in outcomes)
        if (outcome.state == DetectState.part) outcome,
    ];
    final dead = [
      for (final outcome in outcomes)
        if (outcome.state == DetectState.dead) outcome,
    ];
    final unknown = [
      for (final outcome in outcomes)
        if (outcome.state == DetectState.none) outcome,
    ];
    return XpAlertDialog(
      key: const ValueKey('site-detect-report'),
      title: const Text('检测完成'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '共检测 ${outcomes.length} 个站：可用 ${usable.length} · '
                '部分可用 ${partial.length} · 失效 ${dead.length}'
                '${unknown.isEmpty ? '' : ' · 无法判定 ${unknown.length}'}',
                style: const TextStyle(fontSize: 13),
              ),
              if (dead.isNotEmpty) ...[
                const SizedBox(height: 10),
                const Text(
                  '失效站（点下方「卸载失效站」移入回收站卸载，可恢复）',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                for (final outcome in dead)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '· ${outcome.name}　${outcome.detail}',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
              ],
              if (usable.isNotEmpty || partial.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  '有效站已置顶：'
                  '${[...usable, ...partial].map((o) => o.name).join('、')}',
                  style: const TextStyle(fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (dead.isNotEmpty) ...[
          TextButton(
            key: const ValueKey('site-detect-report-uninstall-dead'),
            onPressed: () async {
              // 失效站卸载删除（2026-12-16 用户令）：移入回收站
              // 软删可恢复；盾挡不删、断网整批不删（见
              // uninstallDeadOutcomes）。
              final messenger = ScaffoldMessenger.maybeOf(context);
              final navigator = Navigator.of(context);
              final result = await uninstallDeadOutcomes(outcomes);
              if (result.networkAbort) {
                messenger?.showSnackBar(
                  const SnackBar(content: Text('多数站点连接失败，疑似断网，未卸载任何站')),
                );
                return;
              }
              await SiteDetectResults.instance.clearDead();
              navigator.pop();
              messenger?.showSnackBar(
                SnackBar(
                  content: Text(
                    result.shieldedSkipped > 0
                        ? '已卸载 ${result.removed} 个失效站进回收站，'
                              '${result.shieldedSkipped} 个被盾挡未删'
                        : '已卸载 ${result.removed} 个失效站进回收站，可恢复',
                  ),
                ),
              );
            },
            child: Text(
              '卸载失效站（${dead.length}）',
              style: const TextStyle(color: Color(0xFFD9534F)),
            ),
          ),
          TextButton(
            key: const ValueKey('site-detect-report-clear-dead'),
            onPressed: () {
              SiteDetectResults.instance.clearDead();
              Navigator.of(context).pop();
            },
            child: const Text('清掉失效标记'),
          ),
        ],
        TextButton(
          key: const ValueKey('site-detect-report-ok'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('知道了'),
        ),
      ],
    );
  }
}
