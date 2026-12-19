import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'proxy_config.dart';

/// DLsite 官方评论数据模型（移植自 RLPlayer）。
class DlsiteReview {
  const DlsiteReview({
    required this.name,
    required this.rating,
    required this.date,
    required this.comment,
    this.title,
  });

  final String name;
  final int? rating; // 1-5
  final String? date;
  final String comment;
  final String? title;
}

/// DLsite 产品 AJAX 元数据（移植自 RLPlayer `net_meta_service.dart`）。
class DlsiteProductMeta {
  const DlsiteProductMeta({
    required this.rjCode,
    this.title,
    this.circle,
    this.vas = const [],
    this.tags = const [],
    this.releaseDate,
    this.rateAverage,
    this.rateCount,
  });

  final String rjCode;
  final String? title;
  final String? circle;
  final List<String> vas;
  final List<String> tags;
  final DateTime? releaseDate;
  final double? rateAverage;
  final int? rateCount;
}

/// DLsite 元数据兜底 + 官方评论 API 服务（支持独立代理与连通自检）。
class DlsiteService {
  DlsiteService._() {
    try {
      _dio.httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () {
          final client = HttpClient();
          client.findProxy = _findProxy;
          return client;
        },
      );
    } catch (_) {
      // 忽略不支持 IO adapter 的环境
    }
  }

  static final DlsiteService instance = DlsiteService._();

  static const String prefProxyKey = 'pref_dlsite_proxy';

  /// 最近一次评论请求诊断信息（空态排障用）。
  String lastReviewDiag = '';

  String _cachedIndependentProxy = '';
  bool _proxyLoaded = false;

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 10),
      headers: const {
        'User-Agent':
            'Mozilla/5.0 (Linux; Android 12) AppleWebKit/537.36 Mobile Safari/537.36',
        'Accept': 'application/json',
        'Cookie': 'adultchecked=1; age_check=1; is_over18=1; locale=zh-cn',
        'Referer': 'https://www.dlsite.com/maniax/',
      },
      validateStatus: (status) => status != null && status < 500,
    ),
  );

  String _findProxy(Uri uri) {
    final normalized = ProxyConfig.normalizeAddress(_cachedIndependentProxy);
    if (normalized != null) {
      return 'PROXY $normalized';
    }
    return ProxyConfig.findProxyFor(uri);
  }

  Future<String> getProxy() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = (prefs.getString(prefProxyKey) ?? '').trim();
    _cachedIndependentProxy = saved;
    _proxyLoaded = true;
    return saved;
  }

  Future<void> setProxy(String proxy) async {
    final prefs = await SharedPreferences.getInstance();
    final trimmed = proxy.trim();
    _cachedIndependentProxy = trimmed;
    _proxyLoaded = true;
    if (trimmed.isEmpty) {
      await prefs.remove(prefProxyKey);
    } else {
      await prefs.setString(prefProxyKey, trimmed);
    }
  }

  Future<void> _ensureProxyLoaded() async {
    if (!_proxyLoaded) {
      await getProxy();
    }
  }

  /// 提取标准 RJ/BJ/VJ 编号（非 DLsite 编号返回空字符串）。
  static String extractDlsiteCode(String raw) {
    final match =
        RegExp(r'(RJ|BJ|VJ)(\d{6,})', caseSensitive: false).firstMatch(raw);
    if (match == null) return '';
    return '${match.group(1)!.toUpperCase()}${match.group(2)!}';
  }

  /// 拉取 DLsite 官方产品元数据（`/maniax/product/info/ajax`）。
  Future<DlsiteProductMeta?> fetchProductMeta(String rawCode) async {
    final code = extractDlsiteCode(rawCode);
    if (code.isEmpty) return null;

    try {
      await _ensureProxyLoaded();
      final response = await _dio.get(
        'https://www.dlsite.com/maniax/product/info/ajax',
        queryParameters: {'product_id': code},
      );
      final data = response.data;
      if (data is! Map) return null;

      final numeric = code.replaceFirst(RegExp(r'^(RJ|BJ|VJ)'), '');
      final workJson = (data[code] ?? data['RJ$numeric']) as Map?;
      if (workJson == null) return null;

      final workName = (workJson['work_name'] ?? '').toString().trim();
      final makerName = (workJson['maker_name'] ?? '').toString().trim();
      if (workName.isEmpty && makerName.isEmpty) return null;

      final vas = ((workJson['authors'] ?? const []) as List)
          .whereType<Map>()
          .where((a) => (a['role'] ?? '').toString().contains('声優'))
          .map((a) => (a['name'] ?? '').toString().trim())
          .where((n) => n.isNotEmpty)
          .toList();

      final tags = ((workJson['genres'] ?? const []) as List)
          .whereType<Map>()
          .map((g) => (g['name'] ?? '').toString().trim())
          .where((n) => n.isNotEmpty)
          .toList();

      return DlsiteProductMeta(
        rjCode: code,
        title: workName.isEmpty ? null : workName,
        circle: makerName.isEmpty ? null : makerName,
        vas: vas,
        tags: tags,
        releaseDate: DateTime.tryParse(
          (workJson['regist_date'] ?? '').toString().split(' ').first,
        ),
        rateAverage: (workJson['rate_average_2dp'] as num?)?.toDouble(),
        rateCount: (workJson['rate_count'] as num?)?.toInt(),
      );
    } catch (e) {
      debugPrint('[DlsiteService] fetchProductMeta 失败 ($code): $e');
      return null;
    }
  }

  /// 抓取 DLsite 官方评论列表（`/maniax/api/review`）。
  Future<List<DlsiteReview>> fetchReviews(
    String rawCode, {
    int limit = 30,
  }) async {
    final code = extractDlsiteCode(rawCode);
    if (code.isEmpty) {
      lastReviewDiag = '非 DLsite 编号: $rawCode';
      return const [];
    }

    try {
      await _ensureProxyLoaded();
      final response = await _dio.get(
        'https://www.dlsite.com/maniax/api/review',
        queryParameters: {
          'product_id': code,
          'limit': limit,
          'mix_pickup': false,
          'page': 1,
          'order': 'regist_d',
          'locale': 'ja_JP',
        },
        options: Options(headers: const {
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
                  '(KHTML, like Gecko) Chrome/126.0 Safari/537.36',
        }),
      );
      final data = response.data;
      if (data is! Map || data['is_success'] != true) {
        lastReviewDiag = 'API 非成功状态: HTTP ${response.statusCode}';
        return const [];
      }

      final list = (data['review_list'] as List?) ?? const [];
      final reviews = <DlsiteReview>[];
      for (final item in list) {
        if (item is! Map) continue;
        final text = (item['review_text'] ?? '').toString();
        final title = (item['review_title'] ?? '').toString();
        if (text.isEmpty && title.isEmpty) continue;
        reviews.add(DlsiteReview(
          name: (item['nick_name'] ?? '').toString(),
          rating: int.tryParse((item['rate'] ?? '').toString()),
          date: (item['regist_date'] as String?)?.split(' ').first,
          title: title.isEmpty ? null : title,
          comment: text,
        ));
      }
      lastReviewDiag =
          'ok count=${reviews.length} total=${data['total_count'] ?? data['review_total'] ?? '?'}';
      return reviews;
    } catch (e) {
      lastReviewDiag = '异常: $e';
      debugPrint('[DlsiteService] fetchReviews 失败 ($code): $e');
      return const [];
    }
  }

  /// DLsite 连通性自检。
  Future<String> healthCheck() async {
    try {
      await _ensureProxyLoaded();
      final sw = Stopwatch()..start();
      final response = await _dio.get(
        'https://www.dlsite.com/maniax/product/info/ajax',
        queryParameters: {'product_id': 'RJ01000000'},
      );
      sw.stop();
      if (response.statusCode != null && response.statusCode! < 500) {
        return 'DLsite 可达（${sw.elapsedMilliseconds}ms）';
      }
      return 'DLsite 返回异常（HTTP ${response.statusCode}）';
    } catch (e) {
      return 'DLsite 不可达：$e';
    }
  }
}
