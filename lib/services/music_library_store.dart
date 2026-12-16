import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 音乐页签的一首歌：来自音乐源站点，或用户导入的本地文件。
///
/// 麦动 KTV 是横屏电视点歌形态；本壳只借它的点歌组织方式
/// （搜索、分类、已点队列、收藏、本地曲库）自研竖屏版，
/// 不搬它的代码，也不内置它的第三方曲库/取歌协议。歌曲
/// 本身只来自用户已安装的音乐源与用户自己的本地文件。
class MusicTrack {
  const MusicTrack({
    required this.title,
    this.subtitle = '',
    this.cover = '',
    this.coverHeaders = const {},
    this.siteId = '',
    this.siteName = '',
    this.itemId = '',
    this.localPath = '',
  });

  final String title;
  final String subtitle;
  final String cover;
  final Map<String, String> coverHeaders;

  /// 音乐源站点 id；本地歌曲为空。
  final String siteId;
  final String siteName;

  /// 站内条目 id；本地歌曲为空。
  final String itemId;

  /// 本地文件路径；站点歌曲为空。
  final String localPath;

  bool get isLocal => localPath.isNotEmpty;

  /// 队列/收藏去重键：同一首歌重复点不重复排队。
  String get key => isLocal ? 'local:$localPath' : 'site:$siteId:$itemId';

  String get sourceLabel => isLocal ? '本地歌曲' : siteName;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'title': title,
    'subtitle': subtitle,
    'cover': cover,
    'coverHeaders': coverHeaders,
    'siteId': siteId,
    'siteName': siteName,
    'itemId': itemId,
    'localPath': localPath,
  };

  static MusicTrack? fromJson(Object? raw) {
    if (raw is! Map) return null;
    String text(String key) => '${raw[key] ?? ''}'.trim();
    final title = text('title');
    final siteId = text('siteId');
    final itemId = text('itemId');
    final localPath = text('localPath');
    if (title.isEmpty) return null;
    if (localPath.isEmpty && (siteId.isEmpty || itemId.isEmpty)) return null;
    final headers = <String, String>{};
    final rawHeaders = raw['coverHeaders'];
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        final value = '${entry.value}'.trim();
        if (value.isNotEmpty) headers['${entry.key}'] = value;
      }
    }
    return MusicTrack(
      title: title,
      subtitle: text('subtitle'),
      cover: text('cover'),
      coverHeaders: headers,
      siteId: siteId,
      siteName: text('siteName'),
      itemId: itemId,
      localPath: localPath,
    );
  }
}

/// 已点队列、收藏、本地曲库三张表，落 SharedPreferences。
class MusicLibraryState {
  const MusicLibraryState({
    this.queue = const [],
    this.favorites = const [],
    this.localTracks = const [],
  });

  final List<MusicTrack> queue;
  final List<MusicTrack> favorites;
  final List<MusicTrack> localTracks;

  MusicLibraryState copyWith({
    List<MusicTrack>? queue,
    List<MusicTrack>? favorites,
    List<MusicTrack>? localTracks,
  }) => MusicLibraryState(
    queue: queue ?? this.queue,
    favorites: favorites ?? this.favorites,
    localTracks: localTracks ?? this.localTracks,
  );

  bool isFavorite(MusicTrack track) =>
      favorites.any((item) => item.key == track.key);

  bool isQueued(MusicTrack track) => queue.any((item) => item.key == track.key);
}

/// 点歌入队：已在队列里不重复排，返回是否真的入了队。
({List<MusicTrack> queue, bool added}) enqueueMusicTrack(
  List<MusicTrack> queue,
  MusicTrack track,
) {
  if (queue.any((item) => item.key == track.key)) {
    return (queue: queue, added: false);
  }
  return (queue: [...queue, track], added: true);
}

/// 队列里把一首歌上移/下移一位（顶歌/调整顺序）。
List<MusicTrack> moveMusicTrack(List<MusicTrack> queue, int index, int delta) {
  final target = index + delta;
  if (index < 0 || index >= queue.length) return queue;
  if (target < 0 || target >= queue.length) return queue;
  final next = [...queue];
  final item = next.removeAt(index);
  next.insert(target, item);
  return next;
}

class MusicLibraryStore {
  MusicLibraryStore({Future<SharedPreferences> Function()? prefsFactory})
    : _prefsFactory = prefsFactory ?? SharedPreferences.getInstance;

  final Future<SharedPreferences> Function() _prefsFactory;

  static final MusicLibraryStore instance = MusicLibraryStore();

  static const _queueKey = 'music_queue_v1';
  static const _favoritesKey = 'music_favorites_v1';
  static const _localKey = 'music_local_tracks_v1';

  List<MusicTrack> _decode(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final seen = <String>{};
      return [
        for (final entry in decoded)
          if (MusicTrack.fromJson(entry) case final track?)
            if (seen.add(track.key)) track,
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<MusicLibraryState> load() async {
    final prefs = await _prefsFactory();
    return MusicLibraryState(
      queue: _decode(prefs.getString(_queueKey)),
      favorites: _decode(prefs.getString(_favoritesKey)),
      localTracks: _decode(prefs.getString(_localKey)),
    );
  }

  Future<void> save(MusicLibraryState state) async {
    final prefs = await _prefsFactory();
    String encode(List<MusicTrack> tracks) =>
        jsonEncode([for (final track in tracks) track.toJson()]);
    await prefs.setString(_queueKey, encode(state.queue));
    await prefs.setString(_favoritesKey, encode(state.favorites));
    await prefs.setString(_localKey, encode(state.localTracks));
  }
}

/// 本地歌曲文件扩展名（音频 + KTV 常见视频伴奏）。
const Set<String> kMusicLocalExtensions = <String>{
  'mp3',
  'm4a',
  'aac',
  'flac',
  'ogg',
  'wav',
  'mp4',
  'mkv',
  'mov',
  'avi',
  'ts',
  'm2ts',
};

bool isMusicLocalFileName(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return false;
  return kMusicLocalExtensions.contains(name.substring(dot + 1).toLowerCase());
}

/// 本地文件显示名：去扩展名，空名回落原名。
String musicLocalTitle(String name) {
  final dot = name.lastIndexOf('.');
  final title = dot > 0 ? name.substring(0, dot).trim() : name.trim();
  return title.isEmpty ? name : title;
}
