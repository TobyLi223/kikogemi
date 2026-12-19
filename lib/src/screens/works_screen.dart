import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../models/sort_options.dart';
import '../models/work.dart';
import '../providers/auth_provider.dart';
import '../providers/home_source_provider.dart';
import '../providers/works_provider.dart';
import '../services/eara_api_service.dart';
import '../utils/l10n_extensions.dart';
import '../utils/scroll_optimization.dart';
import '../utils/subtitle_filter.dart';
import '../utils/system_ui_style.dart';
import '../utils/ui_tokens.dart';
import '../widgets/async_state_view.dart';
import '../widgets/download_fab.dart';
import '../widgets/enhanced_work_card.dart';
import '../widgets/floating_feed_toolbar.dart';
import '../widgets/sort_dialog.dart';
import '../widgets/works_grid_view.dart';
import 'eara_source_screen.dart';

class WorksScreen extends ConsumerStatefulWidget {
  const WorksScreen({super.key});

  @override
  ConsumerState<WorksScreen> createState() => _WorksScreenState();
}

class _WorksScreenState extends ConsumerState<WorksScreen>
    with AutomaticKeepAliveClientMixin {
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  bool _toolbarVisible = true;
  double _lastScrollOffset = 0.0;
  final Map<DisplayMode, double> _scrollPositions = {
    for (final mode in DisplayMode.values) mode: 0.0,
  };

  // 统一瀑布流中的 Eara 源状态
  late EaraSearchSource _earaSource;
  SortOrder _earaSort = SortOrder.release;
  bool _earaHasSubtitle = false;
  bool _earaAllAges = false;
  bool _earaInitialized = false;
  List<EaraWorkItem> _earaItems = const [];
  List<Work> _earaWorks = const [];
  final Map<int, EaraWorkItem> _earaById = {};
  final Map<int, String> _earaKeyById = {};
  int _earaRawOffset = 0;
  bool _earaHasMore = false;
  bool _earaLoading = false;
  bool _earaLoadingMore = false;
  String? _earaError;
  int _earaSearchSeq = 0;

  static const int _earaPageSize = 20;

  @override
  bool get wantKeepAlive => true;

  EaraSearchSource _effectiveEaraSource(HomeFeedSource homeSource) =>
      homeSource == HomeFeedSource.kikoeru
          ? EaraSearchSource.asmrOne
          : EaraSearchSource.japaneseAsmr;

  bool _isUsingEaraBackend(HomeFeedSource homeSource, bool hasKikoeruHost) =>
      homeSource == HomeFeedSource.eara || !hasKikoeruHost;

  @override
  void initState() {
    super.initState();
    _earaSource = _effectiveEaraSource(ref.read(homeSourceProvider));
    _searchFocusNode.addListener(_handleSearchFocusChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final homeSource = ref.read(homeSourceProvider);
      final host = (ref.read(authProvider).host ?? '').trim();
      if (_isUsingEaraBackend(homeSource, host.isNotEmpty)) {
        _earaInitialized = true;
        _searchEara(reset: true, source: _effectiveEaraSource(homeSource));
        return;
      }
      final worksState = ref.read(worksProvider);
      if (worksState.works.isEmpty) {
        ref.read(worksProvider.notifier).loadWorks(refresh: true);
      }
    });
  }

  @override
  void dispose() {
    _searchFocusNode.removeListener(_handleSearchFocusChanged);
    _searchFocusNode.dispose();
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _handleSearchFocusChanged() {
    if (_searchFocusNode.hasFocus && !_toolbarVisible && mounted) {
      setState(() => _toolbarVisible = true);
    }
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0 ||
        notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is ScrollUpdateNotification) {
      if (_searchFocusNode.hasFocus) return false;
      final offset = notification.metrics.pixels;
      final delta = notification.scrollDelta ?? (offset - _lastScrollOffset);
      _lastScrollOffset = offset;

      if (offset <= 36) {
        if (!_toolbarVisible) {
          setState(() => _toolbarVisible = true);
        }
      } else if (delta > 8) {
        if (_toolbarVisible) {
          setState(() => _toolbarVisible = false);
        }
      } else if (delta < -8) {
        if (!_toolbarVisible) {
          setState(() => _toolbarVisible = true);
        }
      }
    }
    return false;
  }

  void _scrollToTop() {
    _lastScrollOffset = 0.0;
    if (!_toolbarVisible) {
      setState(() => _toolbarVisible = true);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.jumpTo(0);
    });
  }

  int _allocateUniqueEaraId(
    EaraWorkItem item,
    String key,
    Set<int> usedIds,
  ) {
    var candidate =
        item.workId > 0 ? item.workId : (key.hashCode & 0x7fffffff);
    if (candidate == 0) candidate = 1;
    while (!usedIds.add(candidate)) {
      candidate = (candidate + 1) & 0x7fffffff;
      if (candidate == 0) candidate = 1;
    }
    return candidate;
  }

  void _rebuildEaraWorkCache(
    List<EaraWorkItem> items,
    EaraSearchSource source,
  ) {
    _earaById.clear();
    _earaKeyById.clear();
    final usedIds = <int>{};
    final works = <Work>[];
    for (final item in items) {
      final key = earaWorkItemKey(item, source);
      final id = _allocateUniqueEaraId(item, key, usedIds);
      _earaById[id] = item;
      _earaKeyById[id] = key;
      works.add(
        earaWorkItemToWork(
          item,
          source: source,
          hasSubtitle: _earaHasSubtitle,
          idOverride: id,
        ),
      );
    }
    _earaWorks = works;
  }

  Future<void> _searchEara({
    required bool reset,
    EaraSearchSource? source,
  }) async {
    final targetSource =
        source ?? _effectiveEaraSource(ref.read(homeSourceProvider));
    if (!reset &&
        targetSource == _earaSource &&
        (_earaLoading || _earaLoadingMore || !_earaHasMore)) {
      return;
    }
    final seq = ++_earaSearchSeq;
    final offset = reset ? 0 : _earaRawOffset;
    _earaInitialized = true;

    if (reset) {
      _scrollToTop();
      setState(() {
        _earaSource = targetSource;
        if (_earaSource == EaraSearchSource.japaneseAsmr) {
          _earaHasSubtitle = false;
          _earaSort = SortOrder.release;
        }
        _earaLoading = true;
        _earaLoadingMore = false;
        _earaError = null;
        _earaItems = const [];
        _earaWorks = const [];
        _earaById.clear();
        _earaKeyById.clear();
        _earaRawOffset = 0;
        _earaHasMore = false;
      });
    } else {
      setState(() {
        _earaLoadingMore = true;
        _earaError = null;
      });
    }

    try {
      final res = await EaraApiService.instance.search(
        keyword: _searchController.text,
        source: targetSource,
        limit: _earaPageSize,
        offset: offset,
        sort: targetSource == EaraSearchSource.japaneseAsmr
            ? SortOrder.release.value
            : _earaSort.value,
        hasSubtitle: _earaHasSubtitle,
        allAges: _earaAllAges,
      );
      if (!mounted || seq != _earaSearchSeq) return;
      final merged =
          reset ? <EaraWorkItem>[] : List<EaraWorkItem>.of(_earaItems);
      final seen =
          merged.map((e) => earaWorkItemKey(e, targetSource)).toSet();
      for (final item in res.items) {
        if (seen.add(earaWorkItemKey(item, targetSource))) {
          merged.add(item);
        }
      }
      final addedCount = merged.length - (reset ? 0 : _earaItems.length);
      final nextOffset = offset + res.items.length;
      setState(() {
        _earaItems = merged;
        _rebuildEaraWorkCache(merged, targetSource);
        _earaRawOffset = nextOffset;
        _earaHasMore =
            res.items.isNotEmpty && addedCount > 0 && nextOffset < res.total;
        _earaError = null;
      });
    } catch (e) {
      if (!mounted || seq != _earaSearchSeq) return;
      setState(() {
        _earaError = e.toString();
      });
    } finally {
      if (mounted && seq == _earaSearchSeq) {
        setState(() {
          _earaLoading = false;
          _earaLoadingMore = false;
        });
      }
    }
  }

  void _submitSearch(String keyword) {
    final trimmed = keyword.trim();
    if (_searchController.text != trimmed) {
      _searchController.text = trimmed;
      _searchController.selection = TextSelection.collapsed(
        offset: trimmed.length,
      );
    }
    _searchFocusNode.unfocus();
    final homeSource = ref.read(homeSourceProvider);
    final hasHost = (ref.read(authProvider).host ?? '').trim().isNotEmpty;
    if (_isUsingEaraBackend(homeSource, hasHost)) {
      _searchEara(reset: true, source: _effectiveEaraSource(homeSource));
    } else {
      _scrollToTop();
      ref.read(worksProvider.notifier).setSearchKeyword(trimmed);
    }
  }

  void _clearSearch() {
    _searchController.clear();
    _searchFocusNode.unfocus();
    final homeSource = ref.read(homeSourceProvider);
    final hasHost = (ref.read(authProvider).host ?? '').trim().isNotEmpty;
    if (_isUsingEaraBackend(homeSource, hasHost)) {
      _searchEara(reset: true, source: _effectiveEaraSource(homeSource));
    } else {
      _scrollToTop();
      ref.read(worksProvider.notifier).setSearchKeyword('');
    }
  }

  void _selectSource(HomeFeedSource nextSource) {
    final currentSource = ref.read(homeSourceProvider);
    if (currentSource == nextSource) return;
    _scrollToTop();
    ref.read(homeSourceProvider.notifier).setSource(nextSource);
  }

  void _selectDisplayMode(DisplayMode mode) {
    final homeSource = ref.read(homeSourceProvider);
    final hasHost = (ref.read(authProvider).host ?? '').trim().isNotEmpty;
    if (_isUsingEaraBackend(homeSource, hasHost)) {
      if (mode == DisplayMode.all || !hasHost) return;
      ref.read(homeSourceProvider.notifier).setSource(HomeFeedSource.kikoeru);
      ref.read(worksProvider.notifier).setDisplayMode(mode);
      _scrollToTop();
      return;
    }

    final currentMode = ref.read(worksProvider).displayMode;
    if (currentMode == mode) return;

    if (_scrollController.hasClients) {
      _scrollPositions[currentMode] = _scrollController.offset;
    }
    ref.read(worksProvider.notifier).setDisplayMode(mode);
  }

  void _restoreScrollPosition(DisplayMode mode) {
    final targetOffset = _scrollPositions[mode] ?? 0;
    _lastScrollOffset = targetOffset;
    if (!_toolbarVisible && mounted) {
      setState(() => _toolbarVisible = true);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final maxExtent = _scrollController.position.maxScrollExtent;
      final safeMax = maxExtent.isFinite ? maxExtent : targetOffset;
      final clamped = targetOffset.clamp(0.0, safeMax).toDouble();
      _scrollController.jumpTo(clamped);
    });
  }

  void _showUnifiedSortFilterSheet(
    BuildContext context,
    HomeFeedSource homeSource,
    bool hasKikoeruHost,
    WorksState worksState,
  ) {
    if (_isUsingEaraBackend(homeSource, hasKikoeruHost)) {
      final activeEaraSource = _effectiveEaraSource(homeSource);
      final isAsmrOne = activeEaraSource == EaraSearchSource.asmrOne;
      showUnifiedSortFilterSheet(
        context: context,
        title: isAsmrOne
            ? '排序与筛选（Kikoeru / asmr.one）'
            : '排序与筛选（Eara）',
        currentOption: isAsmrOne ? _earaSort : SortOrder.release,
        currentDirection: SortDirection.desc,
        availableOptions: const [
          SortOrder.release,
          SortOrder.dlCount,
          SortOrder.rating,
          SortOrder.review,
          SortOrder.price,
          SortOrder.createDate,
          SortOrder.randomSeed,
          SortOrder.nsfw,
        ],
        sortEnabled: isAsmrOne,
        sortDisabledHint: 'Eara 源仅支持按发布日期排序',
        showDirectionSection: false,
        directionDisabledHint: 'Eara 聚合源固定降序',
        hasSubtitle: isAsmrOne && _earaHasSubtitle,
        subtitleSupported: isAsmrOne,
        subtitleDisabledHint: 'Eara 源暂不支持字幕筛选',
        onHasSubtitleChanged: (value) {
          setState(() => _earaHasSubtitle = value);
          _searchEara(reset: true, source: activeEaraSource);
        },
        showAllAgesFilter: true,
        allAges: _earaAllAges,
        onAllAgesChanged: (value) {
          setState(() => _earaAllAges = value);
          _searchEara(reset: true, source: activeEaraSource);
        },
        onSortChanged: (option, _) {
          if (!isAsmrOne || _earaSort == option) return;
          setState(() => _earaSort = option);
          _searchEara(reset: true, source: activeEaraSource);
        },
      );
      return;
    }

    final isRecommendMode = worksState.displayMode == DisplayMode.popular ||
        worksState.displayMode == DisplayMode.recommended;
    showUnifiedSortFilterSheet(
      context: context,
      title: '排序与筛选',
      currentOption: worksState.sortOption,
      currentDirection: worksState.sortDirection,
      availableOptions: SortOrder.values
          .where((option) => option != SortOrder.updatedAt)
          .toList(),
      sortEnabled: !isRecommendMode,
      sortDisabledHint: worksState.displayMode == DisplayMode.popular
          ? S.of(context).popularNoSort
          : (worksState.displayMode == DisplayMode.recommended
              ? S.of(context).recommendedNoSort
              : null),
      hasSubtitle: SubtitleFilterMode.fromValue(worksState.subtitleFilter)
          .isActive,
      subtitleSupported: true,
      onHasSubtitleChanged: (value) {
        _scrollToTop();
        ref.read(worksProvider.notifier).setSubtitleFilter(value ? 1 : 0);
      },
      showAllAgesFilter: false,
      onSortChanged: (option, direction) {
        _scrollToTop();
        ref.read(worksProvider.notifier).setSort(option, direction);
      },
    );
  }

  String _shortModeLabel(BuildContext context, DisplayMode mode) {
    return switch (mode) {
      DisplayMode.all => '全部',
      DisplayMode.popular => '热门',
      DisplayMode.recommended => '推荐',
    };
  }

  IconData _modeIcon(DisplayMode mode) {
    return switch (mode) {
      DisplayMode.all => Icons.grid_view_rounded,
      DisplayMode.popular => Icons.local_fire_department_rounded,
      DisplayMode.recommended => Icons.auto_awesome_rounded,
    };
  }

  (String badge, Color color, String label) _sourceIndicator(
    BuildContext context,
    HomeFeedSource homeSource,
    bool hasKikoeruHost,
  ) {
    final cs = Theme.of(context).colorScheme;
    if (homeSource == HomeFeedSource.kikoeru) {
      return (
        'K',
        cs.primary,
        hasKikoeruHost ? 'Kikoeru (asmr.one)' : 'Kikoeru (asmr.one · 免登录)',
      );
    }
    return ('E', cs.secondary, 'Eara');
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    ref.listen<WorksState>(
      worksProvider,
      (previous, next) {
        if (!mounted || previous == null) return;
        final hasHost = (ref.read(authProvider).host ?? '').trim().isNotEmpty;
        if (previous.displayMode != next.displayMode &&
            !_isUsingEaraBackend(ref.read(homeSourceProvider), hasHost)) {
          _restoreScrollPosition(next.displayMode);
        }
      },
    );

    ref.listen<String>(
      authProvider.select((s) => (s.host ?? '').trim()),
      (previous, next) {
        if (!mounted || previous == next) return;
        if (ref.read(homeSourceProvider) != HomeFeedSource.kikoeru) return;
        if (next.isEmpty) {
          _searchEara(reset: true, source: EaraSearchSource.asmrOne);
        } else {
          final ws = ref.read(worksProvider);
          if (ws.works.isEmpty && !ws.isLoading) {
            ref.read(worksProvider.notifier).loadWorks(refresh: true);
          }
        }
      },
    );

    ref.listen<HomeFeedSource>(
      homeSourceProvider,
      (previous, next) {
        if (!mounted || previous == next) return;
        final hasHost = (ref.read(authProvider).host ?? '').trim().isNotEmpty;
        if (_isUsingEaraBackend(next, hasHost)) {
          final targetSub = _effectiveEaraSource(next);
          if (!_earaInitialized || _earaSource != targetSub) {
            _searchEara(reset: true, source: targetSub);
          }
        } else {
          final keyword = _searchController.text.trim();
          final notifier = ref.read(worksProvider.notifier);
          final ws = ref.read(worksProvider);
          if (ws.searchKeyword != keyword) {
            notifier.setSearchKeyword(keyword);
          } else if (ws.works.isEmpty && !ws.isLoading) {
            notifier.loadWorks(refresh: true);
          }
        }
      },
    );

    ref.listen<int>(earaConfigVersionProvider, (prev, next) {
      if (prev != null && prev != next && mounted) {
        final homeSource = ref.read(homeSourceProvider);
        final hasHost = (ref.read(authProvider).host ?? '').trim().isNotEmpty;
        if (_isUsingEaraBackend(homeSource, hasHost)) {
          _searchEara(
            reset: true,
            source: _effectiveEaraSource(homeSource),
          );
        }
      }
    });

    final homeSource = ref.watch(homeSourceProvider);
    final hasKikoeruHost = (ref.watch(authProvider).host ?? '').trim().isNotEmpty;
    final worksState = ref.watch(worksProvider);

    final horizontalPadding = FloatingToolbarLayout.horizontalPadding(context);
    final topPadding = MediaQuery.paddingOf(context).top;
    final toolbarTop = topPadding + 8;
    final contentTopPadding = toolbarTop + 56;
    final showDownloadFab = !_isUsingEaraBackend(homeSource, hasKikoeruHost);
    final systemOverlayStyle =
        transparentSystemBarsForBrightness(Theme.of(context).brightness);

    return AnnotatedRegion(
      value: systemOverlayStyle,
      child: Scaffold(
        floatingActionButton: showDownloadFab ? const DownloadFab() : null,
        body: Stack(
          children: [
            Positioned.fill(
              child: NotificationListener<ScrollNotification>(
                onNotification: _handleScrollNotification,
                child: _buildUnifiedFeed(
                  context,
                  homeSource: homeSource,
                  hasKikoeruHost: hasKikoeruHost,
                  worksState: worksState,
                  padding: EdgeInsets.fromLTRB(
                    horizontalPadding,
                    contentTopPadding,
                    horizontalPadding,
                    horizontalPadding,
                  ),
                ),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 180),
                  opacity: _toolbarVisible ? 1.0 : 0.45,
                  child: ProgressiveTopScrim(
                    height: _toolbarVisible ? topPadding + 68 : topPadding + 20,
                  ),
                ),
              ),
            ),
            Positioned(
              top: toolbarTop,
              left: horizontalPadding,
              right: horizontalPadding,
              child: AnimatedSlide(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                offset: _toolbarVisible ? Offset.zero : const Offset(0, -1.6),
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 180),
                  opacity: _toolbarVisible ? 1.0 : 0.0,
                  child: IgnorePointer(
                    ignoring: !_toolbarVisible,
                    child: _buildUnifiedTopBar(
                      context,
                      homeSource: homeSource,
                      hasKikoeruHost: hasKikoeruHost,
                      worksState: worksState,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUnifiedTopBar(
    BuildContext context,
    {
    required HomeFeedSource homeSource,
    required bool hasKikoeruHost,
    required WorksState worksState,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final useEara = _isUsingEaraBackend(homeSource, hasKikoeruHost);
    final activeEaraSource = _effectiveEaraSource(homeSource);
    final activeMode = useEara ? DisplayMode.all : worksState.displayMode;
    final hasActiveFilter = useEara
        ? (_earaAllAges ||
            (activeEaraSource == EaraSearchSource.asmrOne && _earaHasSubtitle))
        : SubtitleFilterMode.fromValue(worksState.subtitleFilter).isActive;
    final sourceInfo = _sourceIndicator(context, homeSource, hasKikoeruHost);

    return FloatingToolbarGlassGroup(
      child: SizedBox(
        height: 46,
        child: Row(
          children: [
            // 左段：模式选择（全部 / 热门 / 推荐）
            FloatingToolbarSurface(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
              child: PopupMenuButton<DisplayMode>(
                tooltip: useEara
                    ? (hasKikoeruHost
                        ? '切换模式（热门/推荐将切回 Kikoeru）'
                        : '热门/推荐需登录 Kikoeru 服务器')
                    : '切换浏览模式',
                position: PopupMenuPosition.under,
                initialValue: activeMode,
                onSelected: _selectDisplayMode,
                itemBuilder: (context) => [
                  for (final mode in DisplayMode.values)
                    PopupMenuItem<DisplayMode>(
                      value: mode,
                      enabled: mode == DisplayMode.all || hasKikoeruHost,
                      child: Row(
                        children: [
                          Icon(
                            _modeIcon(mode),
                            size: 18,
                            color: mode == activeMode
                                ? colorScheme.primary
                                : colorScheme.onSurfaceVariant.withValues(
                                    alpha: (mode == DisplayMode.all ||
                                            hasKikoeruHost)
                                        ? 1.0
                                        : 0.4,
                                  ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              (mode != DisplayMode.all && !hasKikoeruHost)
                                  ? '${mode.localizedLabel(context)}（需登录）'
                                  : mode.localizedLabel(context),
                            ),
                          ),
                          if (mode == activeMode)
                            Icon(
                              Icons.check_rounded,
                              size: 16,
                              color: colorScheme.primary,
                            ),
                        ],
                      ),
                    ),
                ],
                child: SizedBox(
                  height: 42,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 10, right: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _modeIcon(activeMode),
                          size: 16,
                          color: colorScheme.primary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _shortModeLabel(context, activeMode),
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        Icon(
                          Icons.arrow_drop_down_rounded,
                          size: 18,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            // 中段：长胶囊搜索框（含清除与排序/筛选按钮）
            Expanded(
              child: FloatingToolbarSurface(
                padding: const EdgeInsets.only(left: 10, right: 2),
                child: SizedBox(
                  height: 42,
                  child: Row(
                    children: [
                      Icon(
                        Icons.search_rounded,
                        size: 18,
                        color: colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: TextField(
                          controller: _searchController,
                          focusNode: _searchFocusNode,
                          textInputAction: TextInputAction.search,
                          onSubmitted: _submitSearch,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontSize: 13.5,
                          ),
                          decoration: InputDecoration.collapsed(
                            hintText: useEara
                                ? (activeEaraSource == EaraSearchSource.asmrOne
                                    ? '搜索 Kikoeru / asmr.one / RJ / 声优'
                                    : '搜索 Eara / RJ / 声优')
                                : '搜索作品 / 声优 / 标签 / RJ',
                            hintStyle: theme.textTheme.bodyMedium?.copyWith(
                              fontSize: 13,
                              color: colorScheme.onSurfaceVariant
                                  .withValues(alpha: 0.78),
                            ),
                          ),
                        ),
                      ),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _searchController,
                        builder: (context, value, _) {
                          if (value.text.isEmpty) {
                            return const SizedBox.shrink();
                          }
                          return IconButton(
                            icon: const Icon(Icons.close_rounded, size: 17),
                            tooltip: '清除搜索',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 30,
                              minHeight: 36,
                            ),
                            style: const ButtonStyle(
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: _clearSearch,
                          );
                        },
                      ),
                      IconButton(
                        tooltip: '排序与筛选',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 36,
                          minHeight: 36,
                        ),
                        style: const ButtonStyle(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => _showUnifiedSortFilterSheet(
                          context,
                          homeSource,
                          hasKikoeruHost,
                          worksState,
                        ),
                        icon: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Icon(
                              Icons.tune_rounded,
                              size: 19,
                              color: hasActiveFilter
                                  ? colorScheme.primary
                                  : colorScheme.onSurfaceVariant,
                            ),
                            if (hasActiveFilter)
                              Positioned(
                                right: -2,
                                top: -2,
                                child: Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: colorScheme.primary,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            // 右段：切源圆钮（Kikoeru / asmr.one 与 Eara）
            FloatingToolbarSurface(
              padding: EdgeInsets.zero,
              child: PopupMenuButton<HomeFeedSource>(
                tooltip: '当前源：${sourceInfo.$3}（点击切换）',
                position: PopupMenuPosition.under,
                initialValue: homeSource,
                onSelected: _selectSource,
                itemBuilder: (context) => [
                  _buildSourceMenuItem(
                    context,
                    value: HomeFeedSource.kikoeru,
                    active: homeSource == HomeFeedSource.kikoeru,
                    title: 'Kikoeru',
                    subtitle: hasKikoeruHost
                        ? 'asmr.one · 主站直连'
                        : 'asmr.one · Eara 免登录通道',
                    dotColor: colorScheme.primary,
                  ),
                  _buildSourceMenuItem(
                    context,
                    value: HomeFeedSource.eara,
                    active: homeSource == HomeFeedSource.eara,
                    title: 'Eara',
                    subtitle: 'earaasmr.com · 免登录',
                    dotColor: colorScheme.secondary,
                  ),
                ],
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Center(
                    child: Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: sourceInfo.$2.withValues(alpha: 0.16),
                        border: Border.all(
                          color: sourceInfo.$2.withValues(alpha: 0.65),
                          width: 1.2,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        sourceInfo.$1,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: sourceInfo.$2,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  PopupMenuItem<HomeFeedSource> _buildSourceMenuItem(
    BuildContext context, {
    required HomeFeedSource value,
    required bool active,
    required String title,
    required String subtitle,
    required Color dotColor,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return PopupMenuItem<HomeFeedSource>(
      value: value,
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  subtitle,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontSize: 11,
                      ),
                ),
              ],
            ),
          ),
          if (active)
            Icon(Icons.check_rounded, size: 16, color: colorScheme.primary),
        ],
      ),
    );
  }

  Widget _buildUnifiedFeed(
    BuildContext context, {
    required HomeFeedSource homeSource,
    required bool hasKikoeruHost,
    required WorksState worksState,
    required EdgeInsetsGeometry padding,
  }) {
    if (_isUsingEaraBackend(homeSource, hasKikoeruHost)) {
      return _buildEaraFeed(context, worksState, padding);
    }
    return _buildKikoeruFeed(context, worksState, padding);
  }

  Widget _buildEaraFeed(
    BuildContext context,
    WorksState worksState,
    EdgeInsetsGeometry padding,
  ) {
    return WorksGridView(
      works: _earaWorks,
      layoutType: worksState.layoutType,
      scrollController: _scrollController,
      padding: padding,
      physics: ScrollOptimization.physics,
      useDefaultPrefetch: false,
      itemIdBuilder: (work) => _earaKeyById[work.id] ?? work.id,
      itemBuilder: (context, work, index, crossAxisCount, isListLayout) {
        final item = _earaById[work.id] ??
            (index >= 0 && index < _earaItems.length ? _earaItems[index] : null);
        if (item == null) {
          return EnhancedWorkCard(
            key: ValueKey(work.id),
            work: work,
            crossAxisCount: crossAxisCount,
            isListLayout: isListLayout,
          );
        }
        final key = _earaKeyById[work.id] ?? earaWorkItemKey(item, _earaSource);
        final cover = item.mainCoverUrl;
        return EnhancedWorkCard(
          key: ValueKey(key),
          work: work,
          crossAxisCount: crossAxisCount,
          isListLayout: isListLayout,
          coverUrlOverride: cover,
          coverHeadersOverride: JapaneseAsmrAntiHotlink.headersForUrl(cover),
          coverCacheKeyOverride: 'eara_cover_$key',
          heroTagOverride: 'eara_hero_$key',
          disableLongPress: true,
          checkLocalSubtitle: false,
          onTap: () => showEaraWorkTracksSheet(
            context,
            item: item,
            source: _earaSource,
          ),
          onVaTap: (va) => _submitSearch(va.name),
          onTagTap: (tag) => _submitSearch(tag.name),
        );
      },
      isLoading: _earaLoading,
      isRefreshing: _earaLoading && _earaItems.isNotEmpty,
      isLoadingMore: _earaLoadingMore,
      hasMore: _earaHasMore,
      error: _earaItems.isEmpty ? _earaError : null,
      loadMoreError: _earaItems.isNotEmpty ? _earaError : null,
      onRefresh: () => _searchEara(reset: true),
      onLoadMore: _earaHasMore ? () => _searchEara(reset: false) : null,
      onRetry: () => _searchEara(reset: _earaItems.isEmpty),
      pagination: null,
      showEndMessage: !_earaHasMore && _earaItems.isNotEmpty,
      loadingBuilder: (context) => AsyncStateView(
        icon: const CircularProgressIndicator(),
        message: Text(S.of(context).loading),
        iconToTitleSpacing: UiSpacing.large,
      ),
      errorBuilder: (context, error, retry) => AsyncStateView(
        icon: Icon(
          Icons.error_outline,
          size: 64,
          color: Theme.of(context).colorScheme.error,
        ),
        title: Text(
          S.of(context).loadFailed,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        message: Text(
          error.toString(),
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
          textAlign: TextAlign.center,
        ),
        action: ElevatedButton.icon(
          onPressed: retry,
          icon: const Icon(Icons.refresh),
          label: Text(S.of(context).retry),
        ),
      ),
      emptyBuilder: (context) => AsyncStateView(
        icon: Icon(
          Icons.audiotrack,
          size: 64,
          color: Theme.of(context).colorScheme.outline,
        ),
        title: Text(
          '未找到匹配作品',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        message: Text(
          '请尝试调整关键词、筛选条件或切换源',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
      ),
      endBuilder: (context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.check_circle_outline,
              size: 16,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Text(
              S.of(context).reachedEnd,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildKikoeruFeed(
    BuildContext context,
    WorksState worksState,
    EdgeInsetsGeometry padding,
  ) {
    final notifier = ref.read(worksProvider.notifier);
    return WorksGridView(
      works: worksState.works,
      layoutType: worksState.layoutType,
      scrollController: _scrollController,
      padding: padding,
      physics: ScrollOptimization.physics,
      isLoading: worksState.isLoading,
      isRefreshing: worksState.isRefreshing && worksState.works.isNotEmpty,
      isLoadingMore: worksState.isLoadingMore,
      hasMore: worksState.hasMore,
      error: worksState.error,
      loadMoreError: worksState.loadMoreError,
      onLoadMore: worksState.hasMore ? notifier.loadMore : null,
      onRetry: () => notifier.refresh(resetPage: true),
      onRefresh: () => notifier.refresh(resetPage: true),
      pagination: null,
      showEndMessage: worksState.isLastPage,
      loadingBuilder: (context) => AsyncStateView(
        icon: const CircularProgressIndicator(),
        message: Text(S.of(context).loading),
        iconToTitleSpacing: UiSpacing.large,
      ),
      errorBuilder: (context, error, retry) => AsyncStateView(
        icon: Icon(
          Icons.error_outline,
          size: 64,
          color: Theme.of(context).colorScheme.error,
        ),
        title: Text(
          S.of(context).loadFailed,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        message: Text(
          error.toString(),
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
          textAlign: TextAlign.center,
        ),
        action: ElevatedButton.icon(
          onPressed: retry,
          icon: const Icon(Icons.refresh),
          label: Text(S.of(context).retry),
        ),
      ),
      emptyBuilder: (context) => AsyncStateView(
        icon: Icon(
          Icons.audiotrack,
          size: 64,
          color: Theme.of(context).colorScheme.outline,
        ),
        title: Text(
          S.of(context).noWorks,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        message: Text(
          S.of(context).checkNetworkOrRetry,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
      ),
      endBuilder: (context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.check_circle_outline,
                  size: 16,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Text(
                  S.of(context).reachedEnd,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
            if (worksState.rawWorks.length > worksState.works.length) ...[
              const SizedBox(height: 8),
              Text(
                S.of(context).excludedNWorks(
                      worksState.rawWorks.length - worksState.works.length,
                    ),
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 12,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
