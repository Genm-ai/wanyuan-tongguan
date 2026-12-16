import 'dart:async';

import 'package:flutter/material.dart';

import 'actress_adapter_repository.dart';
import 'actress_adapter_store.dart';
import 'actress_av_style.dart';
import 'actress_database.dart';
import 'actress_detail_page.dart';
import 'actress_json_fallback.dart';
import 'actress_models.dart';
import 'actress_nvku_page.dart';
import 'javdb_api.dart';

/// 当前页看女优作品（2026-12-16 用户令：所有视频列表点女优
/// 头像不要跳转页面、在当前页面看作品）。
///
/// 宿主列表页（女优库名单/搜索/收藏/作品详情演员行等）点头像
/// 后把本组件摆进自己的 body 与列表 IndexedStack 同页切换，
/// 不推新路由；顶部返回行关内嵌、回原列表（原列表保活，
/// 滚动位置不丢；Visibility 保活层会挡上层点击，不用）。
///
/// 取数口径：先按名查本地女优库（归一名/别名精确命中），有人
/// 就内嵌女优详情（头像+分类+作品网格，与原详情页同一套）；
/// 本地没人（MissAV/JavDB 名册独有等）内嵌演员库主页按名搜
/// 作品流，不编造人物页。
class ActressInlineWorks extends StatefulWidget {
  const ActressInlineWorks({
    super.key,
    required this.name,
    required this.repository,
    required this.store,
    required this.onClose,
    this.database,
    this.fallback,
    this.javdbClient,
  });

  final String name;
  final AppRepository repository;
  final LocalStore store;
  final VoidCallback onClose;

  /// 本地女优库；不传用全局单例（与收藏页同口径）。
  final ActressDatabase? database;

  /// 详情页兜底加载器（女优库名单页传自己的，保地址池口径）。
  final ActressJsonFallback? fallback;

  /// JavDB 合并客户端（传了详情页才补 JavDB 作品）。
  final JavdbApiClient? javdbClient;

  @override
  State<ActressInlineWorks> createState() => _ActressInlineWorksState();
}

class _ActressInlineWorksState extends State<ActressInlineWorks> {
  ActressDatabase get _db => widget.database ?? SqfliteActressDatabase.instance;

  /// null = 还在查；0 = 本地没人（走按名搜作品）；>0 = 本地人物 id。
  int? _localId;

  @override
  void initState() {
    super.initState();
    unawaited(_resolve());
  }

  @override
  void didUpdateWidget(ActressInlineWorks old) {
    super.didUpdateWidget(old);
    if (old.name != widget.name) {
      _localId = null;
      unawaited(_resolve());
    }
  }

  Future<void> _resolve() async {
    final name = widget.name.trim();
    var localId = 0;
    if (name.isNotEmpty) {
      try {
        final hits = await _db.listPersons(
          sex: ActressSexFilter.all,
          sort: ActressSort.worksDesc,
          query: name,
          offset: 0,
          limit: 10,
        );
        final key = actressNameKey(name);
        for (final hit in hits) {
          if (actressNameKey(hit.displayName) == key ||
              hit.aliases.any((a) => actressNameKey(a) == key)) {
            localId = hit.localId;
            break;
          }
        }
      } catch (_) {
        // 库未导入/打不开：走按名搜作品流，不堵当前页。
        localId = 0;
      }
    }
    if (!mounted || widget.name.trim() != name) return;
    setState(() => _localId = localId);
  }

  @override
  Widget build(BuildContext context) {
    final localId = _localId;
    if (localId == null) {
      return ColoredBox(
        key: const ValueKey('actress-inline-works-loading'),
        color: AvStyle.bg,
        child: Column(
          children: [
            _backRow(),
            Expanded(
              child: Center(
                child: CircularProgressIndicator(color: AvStyle.accent),
              ),
            ),
          ],
        ),
      );
    }
    if (localId > 0) {
      return ActressDetailPage(
        key: ValueKey('actress-inline-works-$localId'),
        localId: localId,
        repository: widget.repository,
        store: widget.store,
        database: _db,
        fallback: widget.fallback,
        javdbClient: widget.javdbClient,
        embedded: true,
        onClose: widget.onClose,
      );
    }
    // 本地没人：演员库主页按名搜作品，内嵌形态藏它自己的
    // 顶栏/入口行，返回行归本组件。
    return ColoredBox(
      key: const ValueKey('actress-inline-works-search'),
      color: AvStyle.bg,
      child: Column(
        children: [
          _backRow(),
          Expanded(
            child: ActressNvkuPage(
              repository: widget.repository,
              store: widget.store,
              database: widget.database,
              javdbClient: widget.javdbClient,
              initialQuery: widget.name.trim(),
              embedded: true,
            ),
          ),
        ],
      ),
    );
  }

  Widget _backRow() {
    return Row(
      children: [
        IconButton(
          key: const ValueKey('actress-inline-works-back'),
          tooltip: '返回列表',
          icon: Icon(Icons.arrow_back_rounded, color: AvStyle.text),
          onPressed: widget.onClose,
        ),
        Expanded(
          child: Text(
            widget.name.trim(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: AvStyle.text,
              fontWeight: FontWeight.w800,
              fontSize: 17,
            ),
          ),
        ),
      ],
    );
  }
}
