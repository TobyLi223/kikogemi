import 'package:flutter/material.dart';

import '../services/dlsite_service.dart';

/// 作品详情页中的 DLsite 评论区（移植自 RLPlayer，按需展开抓取）。
class DlsiteReviewSection extends StatefulWidget {
  const DlsiteReviewSection({
    super.key,
    required this.rjCode,
  });

  final String rjCode;

  @override
  State<DlsiteReviewSection> createState() => _DlsiteReviewSectionState();
}

class _DlsiteReviewSectionState extends State<DlsiteReviewSection> {
  bool _expanded = false;
  bool _loading = false;
  bool _loaded = false;
  List<DlsiteReview> _reviews = const [];
  String _diag = '';

  String get _dlsiteCode => DlsiteService.extractDlsiteCode(widget.rjCode);

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
    });
    final list = await DlsiteService.instance.fetchReviews(_dlsiteCode);
    if (!mounted) return;
    setState(() {
      _reviews = list;
      _diag = DlsiteService.instance.lastReviewDiag;
      _loaded = true;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_dlsiteCode.isEmpty) {
      return const SizedBox.shrink();
    }

    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Card(
      margin: const EdgeInsets.only(top: 16),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          ListTile(
            leading: Icon(Icons.rate_review_outlined,
                color: colorScheme.primary),
            title: Text('DLsite 评论 ($_dlsiteCode)'),
            subtitle: _loaded
                ? Text(_reviews.isEmpty ? '暂无评论（$_diag）' : '共 ${_reviews.length} 条评论')
                : const Text('展开后自动从 DLsite 官方 API 加载'),
            trailing: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
            onTap: () {
              setState(() {
                _expanded = !_expanded;
              });
              if (_expanded && !_loaded && !_loading) {
                _load();
              }
            },
          ),
          if (_expanded) ...[
            const Divider(height: 1),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_reviews.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Text(
                      '未获取到评论\n$_diag',
                      textAlign: TextAlign.center,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: _load,
                      icon: const Icon(Icons.refresh, size: 18),
                      label: const Text('重试'),
                    ),
                  ],
                ),
              )
            else
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                padding: const EdgeInsets.all(12),
                itemCount: _reviews.length,
                separatorBuilder: (_, __) => const Divider(height: 16),
                itemBuilder: (context, index) {
                  final r = _reviews[index];
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              r.name.isEmpty ? '匿名用户' : r.name,
                              style: textTheme.labelLarge,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (r.rating != null) ...[
                            Icon(Icons.star, size: 14, color: Colors.amber[700]),
                            const SizedBox(width: 2),
                            Text('${r.rating}', style: textTheme.labelMedium),
                            const SizedBox(width: 8),
                          ],
                          if (r.date != null && r.date!.isNotEmpty)
                            Text(
                              r.date!,
                              style: textTheme.labelSmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                      if (r.title != null && r.title!.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          r.title!,
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      if (r.comment.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        SelectableText(
                          r.comment,
                          style: textTheme.bodyMedium,
                        ),
                      ],
                    ],
                  );
                },
              ),
          ],
        ],
      ),
    );
  }
}
