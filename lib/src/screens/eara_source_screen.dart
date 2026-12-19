import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/audio_track.dart';
import '../models/work.dart';
import '../providers/audio_provider.dart';
import '../providers/home_source_provider.dart';
import '../services/dlsite_service.dart';
import '../services/eara_api_service.dart';
import '../utils/snackbar_util.dart';
import '../widgets/dlsite_review_section.dart';
import '../widgets/liquid_glass_layout.dart';

/// Eara 作品唯一键。
String earaWorkItemKey(EaraWorkItem item, EaraSearchSource source) =>
    '${source.apiPath}:${item.source}:${item.displayId}:${item.workId}';

/// 将 Eara 作品模型映射为 Kikoeru [Work]，用于统一瀑布流卡片渲染。
Work earaWorkItemToWork(
  EaraWorkItem item, {
  required EaraSearchSource source,
  bool hasSubtitle = false,
  int? idOverride,
}) {
  final displayId = item.displayId;
  final syntheticId = idOverride ??
      (item.workId > 0 ? item.workId : displayId.hashCode.abs());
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
    hasSubtitle: hasSubtitle && source == EaraSearchSource.asmrOne ? true : null,
  );
}

/// 弹出 Eara 作品音轨与 DLsite 评论面板。
void showEaraWorkTracksSheet(
  BuildContext context, {
  required EaraWorkItem item,
  required EaraSearchSource source,
}) {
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
        source: source,
        scrollController: scrollController,
      ),
    ),
  );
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
      _checkStatus = '正在并发检测 Eara 与 asmr.one 节点...';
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
                  '免登录默认源',
                  style: textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                SegmentedButton<EaraSearchSource>(
                  segments: const [
                    ButtonSegment(
                      value: EaraSearchSource.japaneseAsmr,
                      label: Text('Eara'),
                    ),
                    ButtonSegment(
                      value: EaraSearchSource.asmrOne,
                      label: Text('Kikoeru (asmr.one)'),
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
