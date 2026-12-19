import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/audio_track.dart';
import '../models/work.dart';
import '../providers/audio_provider.dart';
import '../providers/home_source_provider.dart';
import '../services/dlsite_service.dart';
import '../services/eara_api_service.dart';
import '../utils/responsive_grid_helper.dart';
import '../utils/scroll_optimization.dart';
import '../utils/snackbar_util.dart';
import '../widgets/dlsite_review_section.dart';
import '../widgets/enhanced_work_card.dart';
import '../widgets/floating_feed_toolbar.dart';
import '../widgets/liquid_glass_layout.dart';
import '../widgets/virtualized_sliver_collection.dart';

/// Eara（earaasmr.com）聚合源可嵌入浏览视图（用于首页双源切换）。
class EaraFeedView extends ConsumerStatefulWidget {
  const EaraFeedView({
    super.key,
    this.topPadding = 0,
    this.trailingTopBarInset = 0,
  });

  final double topPadding;
  final double trailingTopBarInset;

  @override
  ConsumerState<EaraFeedView> createState() => _EaraFeedViewState();
}

class _EaraFeedViewState extends ConsumerState<EaraFeedView> {
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();

  late EaraSearchSource _source;
  bool _hasSubtitle = false;
  bool _allAges = false;

  List<EaraWorkItem> _items = const [];
  int _total = 0;
  int _rawOffset = 0;
  bool _hasMore = false;
  bool _loading = false;
  bool _loadingMore = false;
  String? _error;
  int _searchSeq = 0;

  static const int _pageSize = 20;

  @override
  void initState() {
    super.initState();
    _source = ref.read(earaDefaultSubSourceProvider);
    _search(reset: true);
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  String _itemKey(EaraWorkItem item) =>
      '${_source.apiPath}:${item.source}:${item.displayId}:${item.workId}';

  Work _toWork(EaraWorkItem item) {
    final displayId = item.displayId;
    final syntheticId =
        item.workId > 0 ? item.workId : displayId.hashCode.abs();
    return Work(
      id: syntheticId,
      title: item.title.isEmpty ? displayId : item.title,
      name: item.circle.isEmpty ? null : item.circle,
      sourceId: displayId,
      sourceUrl: item.pageUrl.isEmpty ? null : item.pageUrl,
      release: item.releaseDate.isEmpty ? null : item.releaseDate,
      price: item.price,
      dlCount: item.dlCount,
      rateAverage: item.rateAverage,
      rateCount: item.rateCount,
      reviewCount: item.reviewCount,
      vas: item.cvs
          .map((name) => Va(id: 'eara_va_$name', name: name))
          .toList(),
      tags: item.tags
          .asMap()
          .entries
          .map((e) => Tag(id: -(e.key + 1), name: e.value))
          .toList(),
      hasSubtitle:
          _hasSubtitle && _source == EaraSearchSource.asmrOne ? true : null,
    );
  }

  void _searchByKeyword(String keyword) {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) return;
    _searchController.text = trimmed;
    _searchController.selection = TextSelection.collapsed(
      offset: trimmed.length,
    );
    _search(reset: true);
  }

  Future<void> _search({required bool reset}) async {
    if (!reset && (_loading || _loadingMore || !_hasMore)) return;
    final seq = ++_searchSeq;
    final offset = reset ? 0 : _rawOffset;

    if (reset) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
      setState(() {
        _loading = true;
        _loadingMore = false;
        _error = null;
        _items = const [];
        _total = 0;
        _rawOffset = 0;
        _hasMore = false;
      });
    } else {
      setState(() {
        _loadingMore = true;
        _error = null;
      });
    }

    try {
      final res = await EaraApiService.instance.search(
        keyword: _searchController.text,
        source: _source,
        limit: _pageSize,
        offset: offset,
        hasSubtitle: _hasSubtitle,
        allAges: _allAges,
      );
      if (!mounted || seq != _searchSeq) return;
      final merged = reset ? <EaraWorkItem>[] : List<EaraWorkItem>.of(_items);
      final seen = merged.map(_itemKey).toSet();
      for (final item in res.items) {
        if (seen.add(_itemKey(item))) {
          merged.add(item);
        }
      }
      final nextOffset = offset + res.items.length;
      setState(() {
        _items = merged;
        _total = res.total;
        _rawOffset = nextOffset;
        _hasMore = res.items.isNotEmpty && nextOffset < res.total;
        _error = null;
      });
    } catch (e) {
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _error = e.toString();
      });
    } finally {
      if (mounted && seq == _searchSeq) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  void _openWorkTracks(EaraWorkItem item) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.78,
        minChildSize: 0.45,
        maxChildSize: 0.95,
        builder: (context, scrollController) => _EaraWorkTracksSheet(
          item: item,
          source: _source,
          scrollController: scrollController,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(earaConfigVersionProvider, (prev, next) {
      if (prev != null && prev != next && mounted) {
        _search(reset: true);
      }
    });
    ref.listen<EaraSearchSource>(earaDefaultSubSourceProvider, (prev, next) {
      if (prev != null && prev != next && mounted && _source != next) {
        setState(() {
          _source = next;
        });
        _search(reset: true);
      }
    });

    final colorScheme = Theme.of(context).colorScheme;
    final horizontalPadding = FloatingToolbarLayout.horizontalPadding(context);
    const chipDensity = VisualDensity(horizontal: -2, vertical: -4);
    const chipTextStyle = TextStyle(fontSize: 12);
    const chipPadding = EdgeInsets.symmetric(horizontal: 6, vertical: 0);

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            widget.topPadding,
            horizontalPadding + widget.trailingTopBarInset,
            4,
          ),
          child: SizedBox(
            height: 38,
            child: TextField(
              controller: _searchController,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(reset: true),
              style: const TextStyle(fontSize: 13.5),
              decoration: InputDecoration(
                hintText: '搜索关键词 / RJ 号 / 声优 / 社团',
                hintStyle: const TextStyle(fontSize: 13),
                prefixIcon: const Icon(Icons.search, size: 18),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 36,
                  minHeight: 36,
                ),
                suffixIcon: ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _searchController,
                  builder: (context, value, _) {
                    if (value.text.isEmpty) {
                      return IconButton(
                        icon: const Icon(Icons.arrow_forward, size: 18),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 36,
                          minHeight: 36,
                        ),
                        onPressed: () => _search(reset: true),
                      );
                    }
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.close, size: 16),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 30,
                            minHeight: 36,
                          ),
                          onPressed: () {
                            _searchController.clear();
                            _search(reset: true);
                          },
                        ),
                        IconButton(
                          icon: const Icon(Icons.arrow_forward, size: 18),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 34,
                            minHeight: 36,
                          ),
                          onPressed: () => _search(reset: true),
                        ),
                      ],
                    );
                  },
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 0,
                ),
                isDense: true,
                filled: true,
                fillColor: colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.55,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(20),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
        ),
        SizedBox(
          height: 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
            children: [
              for (final src in EaraSearchSource.values) ...[
                Center(
                  child: ChoiceChip(
                    label: Text(src.label),
                    labelStyle: chipTextStyle,
                    labelPadding: chipPadding,
                    visualDensity: chipDensity,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    showCheckmark: false,
                    selected: _source == src,
                    onSelected: (selected) {
                      if (!selected || _source == src) return;
                      setState(() {
                        _source = src;
                      });
                      _search(reset: true);
                    },
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Center(
                child: FilterChip(
                  label: const Text('全年龄'),
                  labelStyle: chipTextStyle,
                  labelPadding: chipPadding,
                  visualDensity: chipDensity,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  showCheckmark: false,
                  selected: _allAges,
                  onSelected: (v) {
                    setState(() => _allAges = v);
                    _search(reset: true);
                  },
                ),
              ),
              if (_source == EaraSearchSource.asmrOne) ...[
                const SizedBox(width: 6),
                Center(
                  child: FilterChip(
                    label: const Text('带字幕'),
                    labelStyle: chipTextStyle,
                    labelPadding: chipPadding,
                    visualDensity: chipDensity,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    showCheckmark: false,
                    selected: _hasSubtitle,
                    onSelected: (v) {
                      setState(() => _hasSubtitle = v);
                      _search(reset: true);
                    },
                  ),
                ),
              ],
              if (!_loading && _total > 0) ...[
                const SizedBox(width: 8),
                Center(
                  child: Text(
                    '共 $_total 条',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                          fontSize: 11.5,
                        ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final mediaSize = MediaQuery.sizeOf(context);
              final availableWidth = constraints.hasBoundedWidth
                  ? constraints.maxWidth.clamp(0.0, mediaSize.width).toDouble()
                  : mediaSize.width;
              final availableHeight = constraints.hasBoundedHeight
                  ? constraints.maxHeight
                      .clamp(0.0, mediaSize.height)
                      .toDouble()
                  : mediaSize.height;
              final isLandscape = availableWidth > availableHeight;
              final spacing = isLandscape ? 24.0 : 8.0;
              final crossAxisCount =
                  ResponsiveGridHelper.getBigGridCrossAxisCount(
                context,
                availableWidth: availableWidth,
                availableHeight: availableHeight,
                horizontalPadding: spacing,
                crossAxisSpacing: spacing,
              );

              return VirtualizedSliverCollection<EaraWorkItem>(
                controller: _scrollController,
                physics: ScrollOptimization.physics,
                items: _items,
                itemId: _itemKey,
                layout: VirtualizedCollectionLayout.masonry,
                masonryCrossAxisCount: crossAxisCount,
                masonryCrossAxisSpacing: spacing,
                masonryMainAxisSpacing: spacing,
                padding: EdgeInsets.all(spacing),
                isInitialLoading: _loading && _items.isEmpty,
                isLoadingMore: _loadingMore,
                hasMore: _hasMore,
                error: _items.isEmpty ? _error : null,
                loadMoreError: _items.isNotEmpty ? _error : null,
                onRefresh: () => _search(reset: true),
                onLoadMore: _hasMore ? () => _search(reset: false) : null,
                onRetry: () => _search(reset: _items.isEmpty),
                loadingBuilder: (_) =>
                    const Center(child: CircularProgressIndicator()),
                errorBuilder: (_, error, retry) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SelectableText(
                          '加载失败：\n$error',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: retry,
                          icon: const Icon(Icons.refresh),
                          label: const Text('重试'),
                        ),
                      ],
                    ),
                  ),
                ),
                emptyBuilder: (_) => const Center(child: Text('未找到匹配作品')),
                itemBuilder: (context, item, index) {
                  final key = _itemKey(item);
                  final cover = item.mainCoverUrl;
                  return EnhancedWorkCard(
                    key: ValueKey(key),
                    work: _toWork(item),
                    crossAxisCount: crossAxisCount,
                    isListLayout: false,
                    coverUrlOverride: cover,
                    coverHeadersOverride:
                        JapaneseAsmrAntiHotlink.headersForUrl(cover),
                    coverCacheKeyOverride: 'eara_cover_$key',
                    heroTagOverride: 'eara_hero_$key',
                    disableLongPress: true,
                    checkLocalSubtitle: false,
                    onTap: () => _openWorkTracks(item),
                    onVaTap: (va) => _searchByKeyword(va.name),
                    onTagTap: (tag) => _searchByKeyword(tag.name),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Eara（earaasmr.com）与 DLsite 代理/连通性自检独立设置页。
class EaraSettingsScreen extends ConsumerStatefulWidget {
  const EaraSettingsScreen({super.key});

  @override
  ConsumerState<EaraSettingsScreen> createState() => _EaraSettingsScreenState();
}

class _EaraSettingsScreenState extends ConsumerState<EaraSettingsScreen> {
  final _baseUrlController = TextEditingController();
  final _proxyController = TextEditingController();

  bool _initializing = true;
  bool _saving = false;
  bool _checkingEara = false;
  bool _checkingDlsite = false;
  String _checkStatus = '';
  late EaraSearchSource _defaultSubSource;

  @override
  void initState() {
    super.initState();
    _defaultSubSource = ref.read(earaDefaultSubSourceProvider);
    _loadInitial();
  }

  Future<void> _loadInitial() async {
    final baseUrl = await EaraApiService.instance.getBaseUrl();
    final proxy = await DlsiteService.instance.getProxy();
    if (!mounted) return;
    _baseUrlController.text = baseUrl;
    _proxyController.text = proxy;
    setState(() {
      _initializing = false;
    });
  }

  @override
  void dispose() {
    _baseUrlController.dispose();
    _proxyController.dispose();
    super.dispose();
  }

  Future<void> _saveSettings() async {
    setState(() => _saving = true);
    try {
      await EaraApiService.instance.setBaseUrl(_baseUrlController.text);
      await DlsiteService.instance.setProxy(_proxyController.text);
      await ref
          .read(earaDefaultSubSourceProvider.notifier)
          .setSource(_defaultSubSource);
      ref.read(earaConfigVersionProvider.notifier).state++;
      if (!mounted) return;
      SnackBarUtil.showSuccess(context, '已保存 Eara / DLsite 设置');
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _checkEara() async {
    setState(() {
      _checkingEara = true;
      _checkStatus = '正在并发检测 Japanese ASMR 与 asmr.one 节点...';
    });
    try {
      await EaraApiService.instance.setBaseUrl(_baseUrlController.text);
      final msg = await EaraApiService.instance.healthCheck();
      if (!mounted) return;
      setState(() => _checkStatus = msg);
    } finally {
      if (mounted) {
        setState(() => _checkingEara = false);
      }
    }
  }

  Future<void> _checkDlsite() async {
    setState(() {
      _checkingDlsite = true;
      _checkStatus = '正在检测 DLsite 连通性...';
    });
    try {
      await DlsiteService.instance.setProxy(_proxyController.text);
      final msg = await DlsiteService.instance.healthCheck();
      if (!mounted) return;
      setState(() => _checkStatus = msg);
    } finally {
      if (mounted) {
        setState(() => _checkingDlsite = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final dockExtent = LiquidGlassDockScope.extentOf(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Eara / DLsite 设置'),
      ),
      body: _initializing
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + dockExtent),
              children: [
                Text(
                  'Eara 聚合源',
                  style: textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _baseUrlController,
                  decoration: const InputDecoration(
                    labelText: 'Eara 源地址',
                    hintText: EaraApiService.defaultBaseUrl,
                    helperText: '默认 ${EaraApiService.defaultBaseUrl}，留空自动恢复默认',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  '默认子源',
                  style: textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                SegmentedButton<EaraSearchSource>(
                  segments: const [
                    ButtonSegment(
                      value: EaraSearchSource.japaneseAsmr,
                      label: Text('Japanese ASMR'),
                    ),
                    ButtonSegment(
                      value: EaraSearchSource.asmrOne,
                      label: Text('asmr.one'),
                    ),
                  ],
                  selected: {_defaultSubSource},
                  onSelectionChanged: (selection) {
                    setState(() {
                      _defaultSubSource = selection.first;
                    });
                  },
                ),
                const SizedBox(height: 24),
                Text(
                  'DLsite 元数据与评论',
                  style: textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _proxyController,
                  decoration: const InputDecoration(
                    labelText: 'DLsite 独立代理（可选）',
                    hintText: '例如 127.0.0.1:7890',
                    helperText: '留空时自动跟随应用全局代理设置',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    FilledButton.icon(
                      onPressed: _saving ? null : _saveSettings,
                      icon: const Icon(Icons.save_outlined),
                      label: Text(_saving ? '保存中...' : '保存设置'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _checkingEara ? null : _checkEara,
                      icon: const Icon(Icons.network_check),
                      label: Text(_checkingEara ? '检测中...' : '检测 Eara'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _checkingDlsite ? null : _checkDlsite,
                      icon: const Icon(Icons.public),
                      label: Text(_checkingDlsite ? '检测中...' : '检测 DLsite'),
                    ),
                  ],
                ),
                if (_checkStatus.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: SelectableText(
                        _checkStatus,
                        style: textTheme.bodySmall,
                      ),
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

class _EaraWorkTracksSheet extends ConsumerStatefulWidget {
  const _EaraWorkTracksSheet({
    required this.item,
    required this.source,
    required this.scrollController,
  });

  final EaraWorkItem item;
  final EaraSearchSource source;
  final ScrollController scrollController;

  @override
  ConsumerState<_EaraWorkTracksSheet> createState() =>
      _EaraWorkTracksSheetState();
}

class _EaraWorkTracksSheetState extends ConsumerState<_EaraWorkTracksSheet> {
  bool _loading = true;
  String? _error;
  String _debugSummary = '';
  List<EaraFlatTrack> _tracks = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _debugSummary = '';
    });
    try {
      final result = await EaraApiService.instance.getTracks(
        rj: widget.item.displayId,
        source: widget.source,
      );
      if (!mounted) return;
      setState(() {
        _tracks = result.flatTracks;
        _debugSummary = result.debugSummary;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _playAt(int index) async {
    if (_tracks.isEmpty) return;
    final audioTracks = _tracks.asMap().entries.map((entry) {
      final i = entry.key;
      final t = entry.value;
      return AudioTrack(
        id: t.hash?.isNotEmpty == true
            ? t.hash!
            : 'eara_${widget.item.displayId}_$i',
        title: t.folder.isEmpty ? t.title : '${t.folder} / ${t.title}',
        url: t.url,
        artist: widget.item.cvs.isNotEmpty
            ? widget.item.cvs.join(', ')
            : widget.item.circle,
        album: widget.item.title.isEmpty
            ? widget.item.displayId
            : widget.item.title,
        artworkUrl: widget.item.mainCoverUrl.isEmpty
            ? null
            : widget.item.mainCoverUrl,
        duration: t.durationSeconds != null && t.durationSeconds! > 0
            ? Duration(milliseconds: (t.durationSeconds! * 1000).round())
            : null,
        workId: widget.item.workId > 0 ? widget.item.workId : null,
        hash: t.hash,
      );
    }).toList();

    await ref
        .read(audioPlayerControllerProvider.notifier)
        .playTracks(audioTracks, startIndex: index);
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.item.title.isEmpty
                          ? widget.item.displayId
                          : widget.item.title,
                      style: textTheme.titleMedium,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      '${widget.source.label} · ${widget.item.displayId}',
                      style: textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            controller: widget.scrollController,
            padding: const EdgeInsets.all(12),
            children: [
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      SelectableText('获取音轨失败：\n$_error'),
                      const SizedBox(height: 8),
                      TextButton.icon(
                        onPressed: _load,
                        icon: const Icon(Icons.refresh),
                        label: const Text('重试'),
                      ),
                    ],
                  ),
                )
              else if (_tracks.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: [
                      const Text('未返回可播放音轨'),
                      if (_debugSummary.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        SelectableText(
                          _debugSummary,
                          style: textTheme.bodySmall,
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ],
                  ),
                )
              else
                ..._tracks.asMap().entries.map((entry) {
                  final idx = entry.key;
                  final t = entry.value;
                  return ListTile(
                    leading: Icon(
                      t.isHls ? Icons.live_tv_outlined : Icons.play_arrow,
                    ),
                    title: Text(t.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      [
                        if (t.folder.isNotEmpty) t.folder,
                        if (t.isHls) 'HLS (.m3u8)',
                      ].join(' · '),
                    ),
                    onTap: () => _playAt(idx),
                  );
                }),
              DlsiteReviewSection(rjCode: widget.item.displayId),
            ],
          ),
        ),
      ],
    );
  }
}
