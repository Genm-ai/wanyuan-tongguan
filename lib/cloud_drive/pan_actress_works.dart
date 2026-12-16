/// 网盘多媒体刮削女优作品关联（2026-12-14 用户报障：
/// 「网盘多媒体刮削出来的女优作品没有数据，点开头像是播放
/// 详情页，不是视频网格卡片视频列表，多媒体网盘那边刮削
/// 出来的演员也要关联网盘里面的番号生成 strm 302 跳转播放
/// 链接」）。
///
/// 定根：刮削把女优文件夹刮成一张头像卡（identityKey
/// `actress:<折叠名>`、meta.actresses=[规范名]），她名下
/// 的番号文件各自刮成有码/未识别条目，两边从来没有关联
/// 层——墙上「女优作品」段只有头像卡、没有作品数据，点
/// 头像走通用点卡链直达播放详情页（文件夹种条目后详情
/// 列子视频），不是作品网格；.strm 虚拟库只抄
/// meta.actresses，番号条目 meta 里女优为空（文件名兜底
/// 刮削不填女优）或写的是文件夹原名变体时，女优维度
/// 一条都挂不上。
///
/// 修法（本文件是关联层，纯本地数据，不重刮网盘、不撞
/// 115 限流，存量记录直接补关联）：
/// - 关联三路任一命中即认：①作品 meta.actresses 与女优
///   名比对键相交（假名折叠/罗马音，复用
///   [panActressNameKeys]）；②作品记录 folderPath 的任一
///   段是她的名字（用户按女优分文件夹的存量靠这条补，
///   meta 没女优也挂得上）；③文件名/标题折叠形包含她的
///   名字（「麻美ゆま SSIS-001.mp4」形存量）。
/// - 头像卡判定 [panIsActressPersonEntry]：点开进作品网
///   格列表 [PanActressWorksPage]，点网格卡才进播放详情。
/// - .strm 虚拟库生成时用本关联富集 actresses（见
///   pan_strm_virtual_library），番号条目以 strm 虚拟条
///   目落库、播放时解析网盘直链 302 跳转。
library;

import 'package:flutter/material.dart';

import '../models/media_item.dart';
import '../widgets/home/home_media_card.dart';
import '../widgets/home/home_shelf.dart';
import 'cloud_drive_types.dart';
import 'pan_media_wall.dart';
import 'pan_scrape_actress.dart';

/// 是不是女优本人卡（头像卡）：刮削认出的女优文件夹/裸名
/// 条目。identityKey `actress:` 是主判据；欧美人名兜底归
/// 类（western、actresses=[人名]、标题即人名）的女优文件
/// 夹同理。普通作品（有番号、或标题不是人名本身）不是
/// 本人卡，点开照常进详情播放。
bool panIsActressPersonEntry(PanMediaWallEntry entry) {
  if (entry.identityKey.startsWith('actress:')) return true;
  final meta = entry.meta;
  if (meta == null || !entry.isFolder) return false;
  if (meta.code.isNotEmpty || meta.actresses.length != 1) return false;
  if (entry.categoryId != 'actress' && entry.categoryId != 'western') {
    return false;
  }
  final titleKeys = panActressNameKeys(entry.title);
  final nameKeys = panActressNameKeys(meta.actresses.first);
  return titleKeys.intersection(nameKeys).isNotEmpty;
}

/// 女优本人卡的规范名（展示与关联用）：meta 登记名优先，
/// 没有用卡面标题。
String panActressPersonName(PanMediaWallEntry entry) {
  final actresses = entry.meta?.actresses ?? const <String>[];
  if (actresses.isNotEmpty && actresses.first.trim().isNotEmpty) {
    return actresses.first.trim();
  }
  return entry.title.trim();
}

/// 作品番号：meta.code 优先，未刮到（负记录）从识别钥匙
/// `code:<番号>` / `cid:<cid>` 拆——未识别的番号文件也
/// 是她的作品，strm 条目要带番号。
String panWorkCodeOf(PanMediaWallEntry entry) {
  final code = entry.meta?.code.trim() ?? '';
  if (code.isNotEmpty) return code;
  final key = entry.identityKey;
  if (key.startsWith('code:')) {
    final body = key.substring(5);
    final at = body.lastIndexOf('@');
    return at > 0 ? body.substring(0, at) : body;
  }
  if (key.startsWith('cid:')) return key.substring(4);
  return '';
}

/// 候选作品的预计算比对键（索引构建时每条只算一次，
/// 女优多、作品多时不逐对重算折叠）。
class _WorkKeys {
  _WorkKeys(PanMediaWallEntry entry)
    : actressKeys = {
        for (final name in entry.meta?.actresses ?? const <String>[])
          ...panActressNameKeys(name),
      },
      folderKeys = {
        for (final segment in entry.folderPath.split('/'))
          if (segment.trim().isNotEmpty) ...panActressNameKeys(segment),
      },
      textKeys = {
        ...panActressNameKeys(entry.fileName),
        ...panActressNameKeys(entry.title),
      };

  final Set<String> actressKeys;
  final Set<String> folderKeys;
  final Set<String> textKeys;

  bool matches(Set<String> personKeys) {
    if (actressKeys.intersection(personKeys).isNotEmpty) return true;
    if (folderKeys.intersection(personKeys).isNotEmpty) return true;
    // 文件名/标题包含人名：折叠形包含才认，人名键至少
    // 3 字防短名误挂（两字名靠 meta/文件夹两路）。
    for (final personKey in personKeys) {
      if (personKey.length < 3) continue;
      for (final textKey in textKeys) {
        if (textKey.contains(personKey)) return true;
      }
    }
    return false;
  }
}

/// 能当女优作品的墙条目：非文件夹、非本人卡、视频类
/// （含 .strm 指针），广告形（广告扩展名/广告关键词）不
/// 进作品列表。未识别的视频文件也算（刮没刮到不影响它
/// 是她网盘里的作品）。
bool _isWorkCandidate(PanMediaWallEntry entry) {
  if (entry.isFolder || panIsActressPersonEntry(entry)) return false;
  final ext = fileExtension(entry.fileName);
  if (panAutoAdExtensions.contains(ext)) return false;
  if (panNameHasAdKeyword(entry.fileName)) return false;
  if (entry.fileName.isEmpty || ext.isEmpty) return entry.scraped;
  return kindFromExtension(entry.fileName) == CloudFileKind.video;
}

/// 女优作品关联索引：本人卡 itemKey → 她在网盘里的作品
/// 条目（按落缓存时间倒序）。数据源是整面墙（分类组＋
/// 最近加入＋未识别，广告组不进），按 itemKey 去重。
/// 纯本地计算：存量刮削记录直接补关联，不重刮、不联网。
Map<String, List<PanMediaWallEntry>> panActressWorksIndex(
  PanMediaWallData wall,
) {
  final persons = <PanMediaWallEntry>[];
  final candidates = <PanMediaWallEntry>[];
  final seen = <String>{};
  for (final entry in [
    for (final group in wall.groups) ...group.entries,
    ...wall.recent,
    ...wall.unidentified,
  ]) {
    if (!seen.add(entry.itemKey)) continue;
    if (panIsActressPersonEntry(entry)) {
      persons.add(entry);
    } else if (_isWorkCandidate(entry)) {
      candidates.add(entry);
    }
  }
  if (persons.isEmpty || candidates.isEmpty) {
    return {for (final person in persons) person.itemKey: const []};
  }
  final candidateKeys = [for (final entry in candidates) _WorkKeys(entry)];
  final index = <String, List<PanMediaWallEntry>>{};
  for (final person in persons) {
    // 本人全部名字形态：规范名＋卡面标题＋文件夹原名，
    // 变体写法（假名/罗马音）都在比对键里互通。
    final personKeys = <String>{
      ...panActressNameKeys(panActressPersonName(person)),
      ...panActressNameKeys(person.title),
      ...panActressNameKeys(person.fileName),
    };
    final works = <PanMediaWallEntry>[
      for (var i = 0; i < candidates.length; i++)
        if (candidateKeys[i].matches(personKeys)) candidates[i],
    ]..sort((a, b) => b.atMs.compareTo(a.atMs));
    index[person.itemKey] = works;
  }
  return index;
}

/// 一位女优的作品（索引的单查便捷口）。
List<PanMediaWallEntry> panActressWorksFor(
  PanMediaWallData wall,
  PanMediaWallEntry person,
) => panActressWorksIndex(wall)[person.itemKey] ?? const [];

/// 作品 itemKey → 关联到的女优规范名（.strm 虚拟库富集
/// actresses 用：meta 没女优/写变体的番号条目，靠关联
/// 补上规范名，女优维度才挂得上）。
Map<String, List<String>> panActressNamesByWorkKey(PanMediaWallData wall) {
  final personsByKey = <String, PanMediaWallEntry>{};
  for (final group in wall.groups) {
    for (final entry in group.entries) {
      if (panIsActressPersonEntry(entry)) personsByKey[entry.itemKey] = entry;
    }
  }
  for (final entry in wall.recent) {
    if (panIsActressPersonEntry(entry)) personsByKey[entry.itemKey] = entry;
  }
  final out = <String, List<String>>{};
  for (final entry in panActressWorksIndex(wall).entries) {
    final person = personsByKey[entry.key];
    if (person == null) continue;
    final name = panActressPersonName(person);
    if (name.isEmpty) continue;
    for (final work in entry.value) {
      final names = out.putIfAbsent(work.itemKey, () => []);
      if (!names.contains(name)) names.add(name);
    }
  }
  return out;
}

/// 女优作品网格页：点头像进来先看她的视频网格卡片列表，
/// 点卡才进播放详情页（[onTapWork] 走墙卡同一直达链，
/// 线路显具体网盘名、断链重取沿用既有口径）。
class PanActressWorksPage extends StatelessWidget {
  const PanActressWorksPage({
    super.key,
    required this.person,
    required this.works,
    required this.onTapWork,
    this.onLongPressWork,
    this.embedded = false,
    this.onClose,
  });

  /// 当前页内嵌形态（2026-12-16 用户令：点女优头像不跳转、
  /// 当前页看作品）：不套 Scaffold/AppBar，顶部留返回行。
  final bool embedded;
  final VoidCallback? onClose;

  final PanMediaWallEntry person;
  final List<PanMediaWallEntry> works;
  final PanMediaWallTap onTapWork;
  final PanMediaWallTap? onLongPressWork;

  @override
  Widget build(BuildContext context) {
    final name = panActressPersonName(person);
    final body = works.isEmpty
        ? Center(
            key: const ValueKey('pan-actress-works-empty'),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                '网盘里还没关联到$name的作品\n刮削到她的番号后会自动出现在这里',
                textAlign: TextAlign.center,
              ),
            ),
          )
        : CustomScrollView(
            key: const ValueKey('pan-actress-works-grid'),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    homeGutter,
                    12,
                    homeGutter,
                    4,
                  ),
                  child: Text(
                    '网盘作品 ${works.length} 部',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.all(homeGutter),
                sliver: SliverLayoutBuilder(
                  builder: (context, constraints) {
                    const columns = 3;
                    final cardWidth =
                        (constraints.crossAxisExtent -
                            (columns - 1) * homeGridGap) /
                        columns;
                    final scaler = MediaQuery.textScalerOf(context);
                    return SliverGrid(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        crossAxisSpacing: homeGridGap,
                        mainAxisSpacing: 20,
                        mainAxisExtent: homeCardExtent(
                          context,
                          cardWidth,
                          scaler,
                        ),
                      ),
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final work = works[index];
                        final code = panWorkCodeOf(work);
                        return GestureDetector(
                          key: ValueKey(
                            'pan-actress-work-wrap-${work.itemKey}',
                          ),
                          behavior: HitTestBehavior.deferToChild,
                          onLongPress: onLongPressWork == null
                              ? null
                              : () => onLongPressWork!(work),
                          child: HomeMediaCard(
                            key: ValueKey(
                              'pan-actress-work-card-${work.itemKey}',
                            ),
                            item: MediaItem(
                              id: work.itemId,
                              title: work.title,
                              cover: work.cover,
                              author: '',
                              badge: code,
                              ep: panWallSubtitle(work) ?? code,
                              kind: 'film',
                            ),
                            coverWidth: cardWidth,
                            onTap: () => onTapWork(work),
                          ),
                        );
                      }, childCount: works.length),
                    );
                  },
                ),
              ),
            ],
          );
    if (embedded) {
      return Column(
        key: const ValueKey('pan-actress-works-inline'),
        children: [
          Row(
            children: [
              IconButton(
                key: const ValueKey('pan-actress-works-inline-back'),
                tooltip: '返回列表',
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: onClose,
              ),
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          Expanded(child: body),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(name)),
      body: body,
    );
  }
}
