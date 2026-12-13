import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';


import 'tg_group_auth.dart';

/// TG 鉴权绑定页（2026-12-12 用户令）：机器人发注册 ID、软件填。
///
/// 分步说明 + 注册 ID 输入框 + 2 分钟退出倒计时明示。未验证通过时
/// 倒计时走完 App 直接退出，验证通过倒计时消失。
class TgGroupAuthPage extends StatefulWidget {
  const TgGroupAuthPage({super.key});

  @override
  State<TgGroupAuthPage> createState() => _TgGroupAuthPageState();
}

class _TgGroupAuthPageState extends State<TgGroupAuthPage> {
  final _regIdController = TextEditingController();
  bool _busy = false;
  String? _hint;

  /// 自动认绑定（12.118）：验证页只要还盖着就每 5 秒查一次，
  /// 不管绑定是从一键自动注册、面板菜单还是机器人私聊办的，
  /// 面板显已绑定壳就自动解锁撤页，不用手点「重新检查」、
  /// 不用重启。旧口径只在点过一键自动注册后才轮询，面板里
  /// 绑好的人回来对着弹窗干等（重复弹窗定根）。
  Timer? _autoTimer;
  bool _autoWaiting = false;

  @override
  void initState() {
    super.initState();
    _scheduleAutoCheck();
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    _regIdController.dispose();
    super.dispose();
  }

  void _scheduleAutoCheck() {
    _autoTimer?.cancel();
    _autoTimer = Timer(const Duration(seconds: 5), () async {
      if (!mounted) return;
      final auth = TgGroupAuth.instance;
      if (!auth.enforced) return;
      if (auth.state.value != TgAuthState.unlocked) {
        await auth.checkNow();
      }
      if (!mounted) return;
      if (auth.state.value == TgAuthState.unlocked) {
        setState(() {
          _autoWaiting = false;
          _hint = '已自动注册并解锁，直接使用即可。';
        });
        return;
      }
      _scheduleAutoCheck();
    });
  }

  /// 一键自动注册：带上本机 device_id 打开机器人面板（Mini App），
  /// 面板内自动绑定 -> 这里轮询到已绑定即解锁。全程不用复制粘贴 ID。
  Future<void> _autoRegister() async {
    final auth = TgGroupAuth.instance;
    final deviceId = await auth.deviceId();
    final uri = tgAuthAutoBindUri(deviceId);
    var opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!mounted) return;
    if (!opened) {
      setState(() => _hint = '打不开 Telegram，确认已装 TG 后再点一次。');
      return;
    }
    setState(() {
      _autoWaiting = true;
      _hint = '已打开 Telegram：点面板里的「直接注册/打开面板」，绑好回来自动解锁'
          '（本页每 5 秒自动查一次，不用手点）。';
    });
    _scheduleAutoCheck();
  }

  Future<void> _run(Future<void> Function() task) async {
    setState(() => _busy = true);
    try {
      await task();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _countdownText(int seconds) =>
      '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final auth = TgGroupAuth.instance;
    return Scaffold(
      appBar: AppBar(title: const Text('TG 鉴权')),
      body: ValueListenableBuilder<TgAuthState>(
        valueListenable: auth.state,
        builder: (context, state, _) {
          final statusText = switch (state) {
            TgAuthState.dormant => '未启用（空壳版不鉴权）',
            TgAuthState.unlocked => '已验证通过（TG ${auth.tgId ?? ''} 在鸿蒙群内）',
            TgAuthState.unbound => '未验证，内置源已锁定',
            TgAuthState.locked => '不在鸿蒙群内或凭证过期，内置源已锁定',
          };
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(statusText, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              // 2 分钟退出倒计时明示（用户令）：未验证时常驻显示。
              ValueListenableBuilder<int?>(
                valueListenable: auth.remainingSeconds,
                builder: (context, remaining, _) {
                  if (remaining == null) return const SizedBox.shrink();
                  return Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '未验证通过，${_countdownText(remaining)} 后自动退出软件。'
                      '请在倒计时结束前完成下面三步验证。',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onErrorContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 16),
              const Text(
                '绑定说明（照着做，一次即可）：\n'
                '① 最快：点下面「一键自动注册」，跳到 Telegram 点一下面板就绑好，'
                '回来自动解锁——不用复制、不用粘贴注册 ID。\n'
                '② 也可以手动：私聊机器人 $kTgAuthBotUsername 点「直接注册」，'
                '把注册 ID 复制回下面输入框点验证。\n\n'
                '之后每次启动自动查在不在鸿蒙群：在群正常用，'
                '退鸿蒙群内置源锁死；凭证 24 小时过期，过期联网自动续期，'
                '没续上同样 2 分钟后退出。',
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _busy || !auth.enforced ? null : _autoRegister,
                child: Text(_autoWaiting ? '等待自动绑定…' : '一键自动注册（不用填 ID）'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () =>
                    launchUrl(Uri.parse(kTgGroupInviteUrl),
                        mode: LaunchMode.externalApplication),
                child: const Text('进鸿蒙群'),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _regIdController,
                textCapitalization: TextCapitalization.characters,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: '注册 ID',
                  hintText: '把机器人发的注册 ID 粘贴到这里',
                  border: OutlineInputBorder(),
                ),
              ),
              if (_hint != null) ...[const SizedBox(height: 8), Text(_hint!)],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy || !auth.enforced
                    ? null
                    : () => _run(() async {
                        setState(() => _hint = '正在验证，最多等约 30 秒，别重复点…');
                        final result = await auth.claimRegId(
                          _regIdController.text,
                        );
                        setState(() => _hint = result.message);
                      }),
                child: Text(_busy ? '验证中…' : '填好注册 ID，验证'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: _busy || !auth.enforced
                    ? null
                    : () => _run(() async {
                        await auth.checkNow();
                        setState(
                          () => _hint = auth.state.value == TgAuthState.unlocked
                              ? '验证通过，内置源已解锁'
                              : '还没通过：确认在鸿蒙群内，并填机器人刚发的注册 ID',
                        );
                      }),
                child: const Text('重新检查验证状态'),
              ),
              if (state == TgAuthState.unlocked) ...[
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                          await auth.unbindLocal();
                          setState(() => _hint = '已解绑本机，2 分钟内重新验证');
                        }),
                  child: const Text('解绑本机'),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
