import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'proxy_config.dart';

/// Eara 后端支持的聚合音源标识。
enum EaraSearchSource {
  asmrOne('asmr-one', 'asmr.one'),
  japaneseAsmr('jp-asmr', 'Japanese ASMR');

  const EaraSearchSource(this.apiPath, this.label);

  final String apiPath;
  final String label;
}

/// Japanese ASMR 防盗链请求头工具（移植自 EaraAsmrPlayer）。
class JapaneseAsmrAntiHotlink {
  static const String referer = 'https://japaneseasmr.com/';

  static Map<String, String> headersForUrl(String url) {
    final uri = Uri.tryParse(url);
    return headersForHost(uri?.host ?? '');
  }

  static Map<String, String> headersForHost(String host) {
    final normalized = host.toLowerCase();
    if (normalized == 'pic.weeabo0.xyz' ||
        normalized == 'japaneseasmr.com' ||
        normalized.endsWith('.japaneseasmr.com') ||
        normalized == 'v.weeab0o.xyz') {
      return const {'Referer': referer};
    }
    return const {};
  }
}

/// Eara 搜索结果单项。
class EaraWorkItem {
  const EaraWorkItem({
    required this.workId,
    required this.rj,
    required this.sourceId,
    required this.source,
    required this.pageUrl,
    required this.title,
    required this.circle,
    required this.cvs,
    required this.tags,
    required this.releaseDate,
    required this.mainCoverUrl,
    this.rateAverage,
    this.rateCount,
    this.dlCount,
    this.price,
    this.reviewCount,
  });

  final int workId;
  final String rj;
  final String sourceId;
  final String source;
  final String pageUrl;
  final String title;
  final String circle;
  final List<String> cvs;
  final List<String> tags;
  final String releaseDate;
  final String mainCoverUrl;
  final double? rateAverage;
  final int? rateCount;
  final int? dlCount;
  final int? price;
  final int? reviewCount;

  String get displayId {
    if (sourceId.trim().isNotEmpty) return sourceId.trim();
    if (rj.trim().isNotEmpty) return rj.trim();
    return workId > 0 ? 'RJ$workId' : '';
  }

  factory EaraWorkItem.fromJson(Map<String, dynamic> json) {
    List<String> readStrings(dynamic raw) {
      if (raw is! List) return const [];
      return raw
          .map((e) => e is Map ? (e['name'] ?? '').toString() : e.toString())
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
    }

    return EaraWorkItem(
      workId: (json['workId'] as num?)?.toInt() ?? 0,
      rj: (json['rj'] ?? '').toString().trim(),
      sourceId: (json['sourceId'] ?? json['source_id'] ?? '').toString().trim(),
      source: (json['source'] ?? '').toString().trim(),
      pageUrl: (json['pageUrl'] ?? '').toString().trim(),
      title: (json['title'] ?? '').toString().trim(),
      circle: (json['circle'] ?? '').toString().trim(),
      cvs: readStrings(json['cvs']),
      tags: readStrings(json['tags']),
      releaseDate: (json['releaseDate'] ?? '').toString().trim(),
      mainCoverUrl: (json['mainCoverUrl'] ?? '').toString().trim(),
      rateAverage: (json['rateAverage2dp'] as num?)?.toDouble(),
      rateCount: (json['rateCount'] as num?)?.toInt(),
      dlCount: (json['dlCount'] as num?)?.toInt(),
      price: (json['price'] as num?)?.toInt(),
      reviewCount: (json['reviewCount'] as num?)?.toInt(),
    );
  }
}

class EaraSearchResult {
  const EaraSearchResult({
    required this.items,
    required this.total,
    required this.limit,
    required this.offset,
  });

  final List<EaraWorkItem> items;
  final int total;
  final int limit;
  final int offset;
}

/// Eara 音轨树节点（兼容文件夹与音频/HLS 流）。
class EaraTrackNode {
  const EaraTrackNode({
    required this.type,
    required this.title,
    this.hash,
    this.mediaStreamUrl,
    this.mediaDownloadUrl,
    this.duration,
    this.children = const [],
  });

  final String type;
  final String title;
  final String? hash;
  final String? mediaStreamUrl;
  final String? mediaDownloadUrl;
  final double? duration;
  final List<EaraTrackNode> children;

  bool get isFolder {
    final lowerType = type.toLowerCase();
    return lowerType == 'folder' ||
        lowerType == 'directory' ||
        children.isNotEmpty;
  }

  /// 对齐 EaraAsmrPlayer `AsmrOneTrackNodeResponse.playbackUrl` 规则。
  String get playableUrl {
    final stream = (mediaStreamUrl ?? '').trim();
    if (stream.contains('#eara-chapter=')) return stream;
    final download = (mediaDownloadUrl ?? '').trim();
    if (download.isNotEmpty) return download;
    return stream;
  }

  bool get isHlsStream {
    final url = playableUrl.toLowerCase();
    return url.contains('.m3u8');
  }

  bool get isAudioLike {
    final lower = title.toLowerCase();
    final lowerType = type.toLowerCase();
    final url = playableUrl.toLowerCase();
    if (url.isEmpty) return false;
    if (isHlsStream) return true;
    const audioExts = ['.mp3', '.m4a', '.flac', '.wav', '.opus', '.ogg', '.aac', '.wma', '.mka'];
    if (audioExts.any(lower.endsWith)) return true;
    if (lowerType == 'audio' ||
        lowerType.startsWith('audio/') ||
        lowerType.contains('mpegurl')) {
      return true;
    }
    const nonAudioExts = [
      '.lrc', '.vtt', '.srt', '.ass', '.ssa', '.txt', '.pdf',
      '.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp', '.zip', '.rar', '.7z',
    ];
    final cleanPath = url.split('#').first.split('?').first;
    if (nonAudioExts.any(lower.endsWith) || nonAudioExts.any(cleanPath.endsWith)) {
      return false;
    }
    return true;
  }

  factory EaraTrackNode.fromJson(Map<String, dynamic> json) {
    List<dynamic>? rawChildren;
    for (final key in const ['children', 'child', 'items', 'tracks']) {
      final candidate = json[key];
      if (candidate is List) {
        if (candidate.isNotEmpty) {
          rawChildren = candidate;
          break;
        }
        rawChildren ??= candidate;
      }
    }
    final children = rawChildren != null
        ? rawChildren
            .whereType<Map>()
            .map((e) => EaraTrackNode.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : const <EaraTrackNode>[];

    String? pickString(List<String> keys) {
      for (final key in keys) {
        final v = json[key];
        if (v != null && v.toString().trim().isNotEmpty) {
          return v.toString().trim();
        }
      }
      return null;
    }

    final rawDuration = json['duration'];
    final parsedDuration = rawDuration is num
        ? rawDuration.toDouble()
        : double.tryParse(rawDuration?.toString() ?? '');

    return EaraTrackNode(
      type: pickString(const ['type', 'fileType', 'mimeType']) ?? '',
      title: pickString(const ['title', 'name', 'fileName', 'filename']) ?? '',
      hash: json['hash']?.toString(),
      mediaStreamUrl: pickString(const [
        'streamUrl',
        'mediaStreamUrl',
        'stream_url',
        'media_stream_url',
        'audioUrl',
        'audio_url',
        'src',
        'file',
      ]),
      mediaDownloadUrl: pickString(const [
        'mediaDownloadUrl',
        'media_download_url',
        'mediaUrl',
        'media_url',
        'downloadUrl',
        'download_url',
        'url',
      ]),
      duration: parsedDuration,
      children: children,
    );
  }

  /// 扁平化提取所有可播放音轨（保留相对目录前缀）。
  List<EaraFlatTrack> flatten({String prefix = ''}) {
    final result = <EaraFlatTrack>[];
    if (isFolder) {
      final nextPrefix = prefix.isEmpty ? title : '$prefix / $title';
      for (final child in children) {
        result.addAll(child.flatten(prefix: nextPrefix));
      }
      return result;
    }
    if (isAudioLike && playableUrl.isNotEmpty) {
      final dl = (mediaDownloadUrl ?? '').trim();
      result.add(EaraFlatTrack(
        title: title.isEmpty ? 'Track' : title,
        folder: prefix,
        url: playableUrl,
        downloadUrl: dl.isNotEmpty ? dl : playableUrl,
        hash: hash,
        durationSeconds: duration,
        isHls: isHlsStream,
      ));
    }
    return result;
  }
}

class EaraFlatTrack {
  const EaraFlatTrack({
    required this.title,
    required this.folder,
    required this.url,
    required this.downloadUrl,
    this.hash,
    this.durationSeconds,
    this.isHls = false,
  });

  final String title;
  final String folder;
  final String url;
  final String downloadUrl;
  final String? hash;
  final double? durationSeconds;
  final bool isHls;
}

class EaraTracksResult {
  const EaraTracksResult({
    required this.rj,
    required this.pageUrl,
    required this.tree,
    this.debugSummary = '',
  });

  final String rj;
  final String pageUrl;
  final List<EaraTrackNode> tree;
  final String debugSummary;

  List<EaraFlatTrack> get flatTracks =>
      tree.expand((node) => node.flatten()).toList();
}

/// Eara 后端（默认 `https://earaasmr.com`）API 客户端。
///
/// 对接接口（参照 EaraAsmrPlayer `AsmrOneAvailabilityApi.kt`）：
/// - `GET /api/asmr-one/search` / `GET /api/jp-asmr/search`
/// - `GET /api/asmr-one/tracks` / `GET /api/jp-asmr/tracks`
class EaraApiService {
  EaraApiService._() {
    try {
      _dio.httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () {
          final client = HttpClient();
          client.findProxy = ProxyConfig.findProxyFor;
          return client;
        },
      );
    } catch (_) {
      // 忽略不支持 IO adapter 的环境
    }
  }

  static final EaraApiService instance = EaraApiService._();

  static const String prefBaseUrlKey = 'pref_eara_base_url';
  static const String defaultBaseUrl = 'https://earaasmr.com';
  static const String _legacyTypoHost = 'earasmr.com';
  static const String _appHeaderValue = 'com.kikogemi.app/3.8.2 (1)';
  static const String _userAgent =
      'EaraAsmrOneAvailability/3.8.2 (KikoFlu-Custom)';

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 25),
      validateStatus: (status) => status != null && status < 500,
    ),
  );

  final String _sessionId = _generateSessionId();
  final String _deviceFingerprint = _buildFingerprint();

  Future<String> getBaseUrl() async {
    final prefs = await SharedPreferences.getInstance();
    final saved =
        (prefs.getString(prefBaseUrlKey) ?? '').trim().replaceAll(RegExp(r'/+$'), '');
    if (saved.isEmpty) return defaultBaseUrl;
    final parsed = Uri.tryParse(saved);
    if (parsed != null && parsed.host.toLowerCase() == _legacyTypoHost) {
      await prefs.setString(prefBaseUrlKey, defaultBaseUrl);
      return defaultBaseUrl;
    }
    return saved;
  }

  Future<void> setBaseUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    final normalized = url.trim().replaceAll(RegExp(r'/+$'), '');
    if (normalized.isEmpty) {
      await prefs.remove(prefBaseUrlKey);
    } else {
      await prefs.setString(prefBaseUrlKey, normalized);
    }
  }

  Map<String, String> _buildHeaders() => {
        'User-Agent': _userAgent,
        'Accept': 'application/json',
        'X-Listen-Together-App': _appHeaderValue,
        'X-Listen-Together-Client-Session-Id': _sessionId,
        'X-Listen-Together-Device-Fingerprint': _deviceFingerprint,
      };

  /// 归一化作品编号（支持 RJ / BJ / VJ / UN / UND 及纯数字）。
  static String normalizeWorkNo(String raw, {int minimumDigits = 6}) {
    final trimmed = raw.trim().toUpperCase();
    if (trimmed.isEmpty) return '';
    final prefixed =
        RegExp(r'^(RJ|BJ|VJ|UND|UN)(\d+)$').firstMatch(trimmed);
    if (prefixed != null) {
      final prefix = prefixed.group(1)!;
      final digits = prefixed.group(2)!;
      if (prefix == 'UN' || prefix == 'UND') {
        return '$prefix$digits';
      }
      return '$prefix${digits.padLeft(minimumDigits, '0')}';
    }
    final dmm = RegExp(r'^D_(\d+)$').firstMatch(trimmed);
    if (dmm != null) {
      return 'UND${dmm.group(1)!}';
    }
    final digitsOnly = RegExp(r'^(\d+)$').firstMatch(trimmed);
    if (digitsOnly != null) {
      return 'RJ${digitsOnly.group(1)!.padLeft(minimumDigits, '0')}';
    }
    return trimmed;
  }

  Future<EaraSearchResult> search({
    required String keyword,
    required EaraSearchSource source,
    int limit = 20,
    int offset = 0,
    String sort = 'release',
    bool hasSubtitle = false,
    bool allAges = false,
  }) async {
    final baseUrl = await getBaseUrl();
    final params = <String, dynamic>{
      'q': keyword.trim(),
      'limit': limit.clamp(1, 100),
      'offset': offset < 0 ? 0 : offset,
      'sort': source == EaraSearchSource.japaneseAsmr
          ? 'release'
          : (sort.trim().isEmpty ? 'release' : sort.trim()),
    };
    if (hasSubtitle && source == EaraSearchSource.asmrOne) {
      params['hasSubtitle'] = 'true';
    }
    if (allAges) {
      params['allAges'] = 'true';
    }

    final response = await _dio.get(
      '$baseUrl/api/${source.apiPath}/search',
      queryParameters: params,
      options: Options(headers: _buildHeaders()),
    );

    if (response.statusCode != 200) {
      final snippet = _formatErrorBody(response.data);
      throw Exception(
        '${source.label} 搜索失败: HTTP ${response.statusCode}$snippet',
      );
    }
    final data = _tryDecodeJson(response.data);
    if (data is! Map) {
      throw Exception('${source.label} 返回格式异常');
    }

    final rawItems = (data['items'] as List?) ?? const [];
    final items = rawItems
        .whereType<Map>()
        .map((e) => EaraWorkItem.fromJson(Map<String, dynamic>.from(e)))
        .toList();

    return EaraSearchResult(
      items: items,
      total: (data['total'] as num?)?.toInt() ?? items.length,
      limit: (data['limit'] as num?)?.toInt() ?? limit,
      offset: (data['offset'] as num?)?.toInt() ?? offset,
    );
  }

  Future<EaraTracksResult> getTracks({
    required String rj,
    required EaraSearchSource source,
  }) async {
    final normalized = normalizeWorkNo(rj);
    if (normalized.isEmpty) {
      throw ArgumentError('无效的作品编号: $rj');
    }
    final baseUrl = await getBaseUrl();
    final response = await _dio.get(
      '$baseUrl/api/${source.apiPath}/tracks',
      queryParameters: {'rj': normalized},
      options: Options(headers: _buildHeaders()),
    );

    if (response.statusCode == 404 &&
        response.data.toString().toLowerCase().contains('tracks_not_found')) {
      return EaraTracksResult(
        rj: normalized,
        pageUrl: '',
        tree: const [],
        debugSummary: 'HTTP 404: tracks_not_found',
      );
    }

    if (response.statusCode != 200) {
      final snippet = _formatErrorBody(response.data);
      throw Exception(
        '${source.label} 获取音轨失败: HTTP ${response.statusCode}$snippet',
      );
    }
    final data = _tryDecodeJson(response.data);
    final List<dynamic>? rawTree;
    String pageUrl = '';
    String topKeys;
    if (data is List) {
      rawTree = data;
      topKeys = '<List>';
    } else if (data is Map) {
      final candidate = data['trackTree'] ?? data['tracks'];
      rawTree = candidate is List ? candidate : null;
      pageUrl = (data['pageUrl'] ?? '').toString().trim();
      topKeys = data.keys.join(', ');
    } else {
      throw Exception('${source.label} 音轨响应格式异常');
    }
    if (rawTree == null) {
      throw Exception('${source.label} 音轨数据缺少 trackTree 列表 (keys: $topKeys)');
    }
    final tree = rawTree
        .whereType<Map>()
        .map((e) => EaraTrackNode.fromJson(Map<String, dynamic>.from(e)))
        .toList();

    final summary = _buildTracksDebugSummary(
      statusCode: response.statusCode ?? 0,
      topKeys: topKeys,
      rawTree: rawTree,
      tree: tree,
    );

    return EaraTracksResult(
      rj: normalized,
      pageUrl: pageUrl,
      tree: tree,
      debugSummary: summary,
    );
  }

  Future<String> healthCheck() async {
    final baseUrl = await getBaseUrl();
    final results = await Future.wait([
      _probeTracksEndpoint(baseUrl, EaraSearchSource.japaneseAsmr),
      _probeTracksEndpoint(baseUrl, EaraSearchSource.asmrOne),
    ]);
    return results.join('\n');
  }

  Future<String> _probeTracksEndpoint(
    String baseUrl,
    EaraSearchSource source,
  ) async {
    final sw = Stopwatch()..start();
    try {
      final response = await _dio.get(
        '$baseUrl/api/${source.apiPath}/tracks',
        queryParameters: {'rj': 'RJ01000000'},
        options: Options(headers: _buildHeaders()),
      );
      sw.stop();
      final status = response.statusCode ?? 0;
      if (status == 200 || status == 404) {
        return '${source.label}：可达（HTTP $status，${sw.elapsedMilliseconds}ms）';
      }
      final snippet = _formatErrorBody(response.data);
      return '${source.label}：异常（HTTP $status，${sw.elapsedMilliseconds}ms）$snippet';
    } catch (e) {
      sw.stop();
      return '${source.label}：不可达（${sw.elapsedMilliseconds}ms）：$e';
    }
  }

  static dynamic _tryDecodeJson(dynamic raw) {
    if (raw is! String) return raw;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return raw;
    }
  }

  static String _buildTracksDebugSummary({
    required int statusCode,
    required String topKeys,
    required List<dynamic> rawTree,
    required List<EaraTrackNode> tree,
  }) {
    if (tree.isEmpty) {
      return 'trackTree 为空 (HTTP $statusCode, keys: $topKeys)';
    }
    final flatCount = tree.expand((node) => node.flatten()).length;
    final firstNode = rawTree.first;
    final firstKeys = firstNode is Map
        ? firstNode.keys.join(', ')
        : firstNode.runtimeType.toString();
    final firstParsed = tree.first;
    String childHint = '';
    if (firstParsed.children.isNotEmpty) {
      final c = firstParsed.children.first;
      childHint =
          ' | 首子节点: type="${c.type}", title="${c.title}", '
          'hasStream=${(c.mediaStreamUrl ?? '').isNotEmpty}, '
          'hasDownload=${(c.mediaDownloadUrl ?? '').isNotEmpty}, '
          'children=${c.children.length}';
    } else {
      childHint =
          ' | 首节点: type="${firstParsed.type}", title="${firstParsed.title}", '
          'hasStream=${(firstParsed.mediaStreamUrl ?? '').isNotEmpty}, '
          'hasDownload=${(firstParsed.mediaDownloadUrl ?? '').isNotEmpty}';
    }
    return 'HTTP $statusCode, 根节点=${tree.length}, 可播放=$flatCount, '
        'keys=[$firstKeys]$childHint';
  }

  static String _formatErrorBody(dynamic data) {
    if (data == null) return '';
    final raw = data.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (raw.isEmpty) return '';
    final clipped = raw.length > 140 ? '${raw.substring(0, 140)}...' : raw;
    return ' ($clipped)';
  }

  static String _generateSessionId() {
    final rand = Random.secure();
    final bytes = List<int>.generate(16, (_) => rand.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static String _buildFingerprint() {
    const seed = 'kikoflu-custom|eara-client|3.8.2';
    final digest = sha256.convert(utf8.encode(seed)).toString();
    return digest.substring(0, 16);
  }
}
