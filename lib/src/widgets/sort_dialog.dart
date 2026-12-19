import 'package:flutter/material.dart';
import '../../l10n/app_localizations.dart';
import '../models/sort_options.dart';
import '../utils/l10n_extensions.dart';
import 'radio_option_group.dart';
import 'responsive_dialog.dart';
import 'settings_option_dialog.dart';

/// 通用排序对话框
///
/// 支持两种使用模式：
/// 1. 回调模式：提供 currentOption, currentDirection 和 onSort 回调
/// 2. 直接模式：选择后自动关闭对话框并触发回调
///
/// 自动适配横屏/竖屏布局：
/// - 横屏：两列布局（左：排序字段，右：排序方向）
/// - 竖屏：单列布局
class CommonSortDialog extends StatefulWidget {
  final SortOrder currentOption;
  final SortDirection currentDirection;
  final Function(SortOrder, SortDirection) onSort;
  final String? title;
  final bool autoClose;
  final List<SortOrder>? availableOptions;

  const CommonSortDialog({
    super.key,
    required this.currentOption,
    required this.currentDirection,
    required this.onSort,
    this.title,
    this.autoClose = true,
    this.availableOptions,
  });

  @override
  State<CommonSortDialog> createState() => _CommonSortDialogState();
}

class _CommonSortDialogState extends State<CommonSortDialog> {
  late SortOrder _currentOption;
  late SortDirection _currentDirection;

  @override
  void initState() {
    super.initState();
    _currentOption = widget.currentOption;
    _currentDirection = widget.currentDirection;
  }

  void _handleSort(SortOrder option, SortDirection direction) {
    setState(() {
      _currentOption = option;
      _currentDirection = direction;
    });
    widget.onSort(option, direction);
    if (widget.autoClose) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final options = widget.availableOptions ?? SortOrder.values;
    final orderSection = _SortSection<SortOrder>(
      key: const ValueKey('sort-field-section'),
      title: S.of(context).sortField,
      value: _currentOption,
      options: options,
      labelBuilder: (option) => option.localizedLabel(context),
      onChanged: (value) => _handleSort(value, _currentDirection),
    );
    final directionSection = _SortSection<SortDirection>(
      key: const ValueKey('sort-direction-section'),
      title: S.of(context).sortDirection,
      value: _currentDirection,
      options: SortDirection.values,
      labelBuilder: (direction) => direction.localizedLabel(context),
      onChanged: (value) => _handleSort(_currentOption, value),
    );

    return ResponsiveDialog(
      maxWidth: isLandscape ? 640 : 420,
      titlePadding: const EdgeInsets.fromLTRB(20, 14, 8, 0),
      contentPadding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      title: Row(
        children: [
          Icon(
            Icons.sort,
            size: 22,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              widget.title ?? S.of(context).sortOptions,
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).pop(),
            tooltip: S.of(context).close,
          ),
        ],
      ),
      content: SizedBox(
        width: isLandscape ? 600 : 360,
        child: isLandscape
            ? IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: orderSection),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12),
                      child: VerticalDivider(width: 1),
                    ),
                    Expanded(child: directionSection),
                  ],
                ),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  orderSection,
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 10),
                    child: Divider(height: 1),
                  ),
                  directionSection,
                ],
              ),
      ),
    );
  }
}

class _SortSection<T> extends StatelessWidget {
  const _SortSection({
    super.key,
    required this.title,
    required this.value,
    required this.options,
    required this.labelBuilder,
    required this.onChanged,
  });

  final String title;
  final T value;
  final List<T> options;
  final String Function(T value) labelBuilder;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 8, bottom: 4),
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        CompactRadioOptionGroup<T>(
          groupValue: value,
          options: [
            for (final option in options)
              RadioOption(value: option, title: Text(labelBuilder(option))),
          ],
          onChanged: onChanged,
        ),
      ],
    );
  }
}

/// 弹出统一的排序与筛选 BottomSheet（并列展示排序字段与方向，并收口字幕/全年龄筛选）。
Future<void> showUnifiedSortFilterSheet({
  required BuildContext context,
  required SortOrder currentOption,
  required SortDirection currentDirection,
  required List<SortOrder> availableOptions,
  required void Function(SortOrder option, SortDirection direction)
      onSortChanged,
  String? title,
  bool sortEnabled = true,
  String? sortDisabledHint,
  bool showDirectionSection = true,
  String? directionDisabledHint,
  bool hasSubtitle = false,
  ValueChanged<bool>? onHasSubtitleChanged,
  bool subtitleSupported = true,
  String? subtitleDisabledHint,
  bool showAllAgesFilter = false,
  bool allAges = false,
  ValueChanged<bool>? onAllAgesChanged,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetContext) => UnifiedSortFilterSheet(
      title: title,
      currentOption: currentOption,
      currentDirection: currentDirection,
      availableOptions: availableOptions,
      onSortChanged: onSortChanged,
      sortEnabled: sortEnabled,
      sortDisabledHint: sortDisabledHint,
      showDirectionSection: showDirectionSection,
      directionDisabledHint: directionDisabledHint,
      hasSubtitle: hasSubtitle,
      onHasSubtitleChanged: onHasSubtitleChanged,
      subtitleSupported: subtitleSupported,
      subtitleDisabledHint: subtitleDisabledHint,
      showAllAgesFilter: showAllAgesFilter,
      allAges: allAges,
      onAllAgesChanged: onAllAgesChanged,
    ),
  );
}

class UnifiedSortFilterSheet extends StatefulWidget {
  const UnifiedSortFilterSheet({
    super.key,
    required this.currentOption,
    required this.currentDirection,
    required this.availableOptions,
    required this.onSortChanged,
    this.title,
    this.sortEnabled = true,
    this.sortDisabledHint,
    this.showDirectionSection = true,
    this.directionDisabledHint,
    this.hasSubtitle = false,
    this.onHasSubtitleChanged,
    this.subtitleSupported = true,
    this.subtitleDisabledHint,
    this.showAllAgesFilter = false,
    this.allAges = false,
    this.onAllAgesChanged,
  });

  final String? title;
  final SortOrder currentOption;
  final SortDirection currentDirection;
  final List<SortOrder> availableOptions;
  final void Function(SortOrder option, SortDirection direction) onSortChanged;
  final bool sortEnabled;
  final String? sortDisabledHint;
  final bool showDirectionSection;
  final String? directionDisabledHint;
  final bool hasSubtitle;
  final ValueChanged<bool>? onHasSubtitleChanged;
  final bool subtitleSupported;
  final String? subtitleDisabledHint;
  final bool showAllAgesFilter;
  final bool allAges;
  final ValueChanged<bool>? onAllAgesChanged;

  @override
  State<UnifiedSortFilterSheet> createState() => _UnifiedSortFilterSheetState();
}

class _UnifiedSortFilterSheetState extends State<UnifiedSortFilterSheet> {
  late SortOrder _option;
  late SortDirection _direction;
  late bool _hasSubtitle;
  late bool _allAges;

  @override
  void initState() {
    super.initState();
    _option = widget.currentOption;
    _direction = widget.currentDirection;
    _hasSubtitle = widget.hasSubtitle;
    _allAges = widget.allAges;
  }

  void _updateSort(SortOrder option, SortDirection direction) {
    setState(() {
      _option = option;
      _direction = direction;
    });
    widget.onSortChanged(option, direction);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasFilters =
        widget.onHasSubtitleChanged != null || widget.showAllAgesFilter;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.78;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          16 + MediaQuery.paddingOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.tune_rounded, size: 20, color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.title ?? '排序与筛选',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 20),
                  tooltip: S.of(context).close,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            if (hasFilters) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (widget.onHasSubtitleChanged != null)
                    FilterChip(
                      selected: _hasSubtitle,
                      avatar: const Icon(Icons.closed_caption, size: 18),
                      label: const Text('有字幕'),
                      onSelected: widget.subtitleSupported
                          ? (value) {
                              setState(() => _hasSubtitle = value);
                              widget.onHasSubtitleChanged?.call(value);
                            }
                          : null,
                    ),
                  if (widget.showAllAgesFilter)
                    FilterChip(
                      selected: _allAges,
                      avatar: const Icon(Icons.shield_outlined, size: 18),
                      label: const Text('全年龄'),
                      onSelected: (value) {
                        setState(() => _allAges = value);
                        widget.onAllAgesChanged?.call(value);
                      },
                    ),
                ],
              ),
              if (!widget.subtitleSupported &&
                  widget.subtitleDisabledHint != null) ...[
                const SizedBox(height: 4),
                Text(
                  widget.subtitleDisabledHint!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: Divider(height: 1),
              ),
            ],
            if (!widget.sortEnabled && widget.sortDisabledHint != null) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  widget.sortDisabledHint!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
            IgnorePointer(
              ignoring: !widget.sortEnabled,
              child: Opacity(
                opacity: widget.sortEnabled ? 1.0 : 0.45,
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        flex: 3,
                        child: _SortSection<SortOrder>(
                          key: const ValueKey('sheet-sort-field-section'),
                          title: S.of(context).sortField,
                          value: _option,
                          options: widget.availableOptions,
                          labelBuilder: (option) =>
                              option.localizedLabel(context),
                          onChanged: (value) => _updateSort(value, _direction),
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 10),
                        child: VerticalDivider(width: 1),
                      ),
                      Expanded(
                        flex: 2,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            IgnorePointer(
                              ignoring: !widget.showDirectionSection,
                              child: Opacity(
                                opacity: widget.showDirectionSection ? 1.0 : 0.45,
                                child: _SortSection<SortDirection>(
                                  key: const ValueKey(
                                    'sheet-sort-direction-section',
                                  ),
                                  title: S.of(context).sortDirection,
                                  value: _direction,
                                  options: SortDirection.values,
                                  labelBuilder: (direction) =>
                                      direction.localizedLabel(context),
                                  onChanged: (value) =>
                                      _updateSort(_option, value),
                                ),
                              ),
                            ),
                            if (!widget.showDirectionSection &&
                                widget.directionDisabledHint != null)
                              Padding(
                                padding: const EdgeInsets.only(
                                  left: 8,
                                  top: 4,
                                ),
                                child: Text(
                                  widget.directionDisabledHint!,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                    fontSize: 11,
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
          ],
        ),
      ),
    );
  }
}
