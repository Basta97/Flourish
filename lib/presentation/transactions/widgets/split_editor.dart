import 'package:flourish/core/theme/app_colors.dart';
import 'package:flourish/core/theme/app_spacing.dart';
import 'package:flourish/core/theme/app_text_styles.dart';
import 'package:flourish/core/utils/amount_parser.dart';
import 'package:flourish/core/utils/currency_formatter.dart';
import 'package:flourish/data/database/database.dart';
import 'package:flourish/domain/finance/models.dart';
import 'package:flourish/l10n/l10n.dart';
import 'package:flourish/shared/category_label.dart';
import 'package:flourish/shared/widgets/bottom_sheet_scaffold.dart';
import 'package:flourish/shared/widgets/category_icon_widget.dart';
import 'package:flourish/shared/widgets/spring_bottom_sheet.dart';
import 'package:flutter/material.dart';

import 'transaction_form_parts.dart';

/// One part of a split being edited: a category and its amount.
class SplitDraft {
  SplitDraft(this.category, [String amount = ''])
    : amount = TextEditingController(text: amount);
  int? category;
  final TextEditingController amount;
  void dispose() => amount.dispose();
}

/// Opens a picker of [categories] and returns the chosen id.
Future<int?> pickSplitCategory(
  BuildContext context,
  List<Category> categories,
) => showSpringBottomSheet<int>(
  context: context,
  builder: (sheet) => BottomSheetScaffold(
    title: context.l10n.splitChooseCategory,
    children: [
      CategoryGrid(
        categories: categories,
        selectedId: null,
        onSelected: (id) => Navigator.pop(sheet, id),
      ),
    ],
  ),
);

/// The parts of a split expense under the category grid. The category
/// picked in the grid is the main one and keeps what the [parts] leave of
/// the [total]; each part has its own category and amount.
class SplitEditor extends StatelessWidget {
  const SplitEditor({
    super.key,
    required this.parts,
    required this.main,
    required this.total,
    required this.currency,
    required this.categories,
    required this.onChanged,
    this.error,
  });

  final List<SplitDraft> parts;

  /// The category chosen in the grid, if any.
  final Category? main;

  /// What the amount field holds now.
  final TextEditingController total;
  final String currency;

  /// Expense categories a part can use.
  final List<Category> categories;

  /// Called after a part is added, removed or given another category.
  final VoidCallback onChanged;
  final String? error;

  /// What the main category keeps, or null while the total or a part
  /// cannot be read.
  Amount? _rest() {
    final whole = AmountParser.parse(total.text, currency: currency).value;
    if (whole == null) return null;
    var rest = whole;
    for (final p in parts) {
      if (p.amount.text.trim().isEmpty) continue;
      final value = AmountParser.parse(p.amount.text, currency: currency).value;
      if (value == null) return null;
      rest -= value;
    }
    return rest;
  }

  Category? _category(int? id) =>
      categories.where((c) => c.id == id).firstOrNull;

  /// Categories still free for the part at [index].
  List<Category> _choices(int index) => [
    for (final c in categories)
      if (c.id != main?.id &&
          !parts.indexed.any((e) => e.$1 != index && e.$2.category == c.id))
        c,
  ];

  Future<void> _pick(BuildContext context, int index) async {
    final id = await pickSplitCategory(context, _choices(index));
    if (id == null) return;
    parts[index].category = id;
    onChanged();
  }

  Future<void> _add(BuildContext context) async {
    final id = await pickSplitCategory(context, _choices(parts.length));
    if (id == null) return;
    parts.add(SplitDraft(id));
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final palette = FlourishPalette.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([total, for (final p in parts) p.amount]),
      builder: (context, _) {
        final rest = _rest();
        final over = rest != null && rest <= Amount.zero;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Row(
              category: main,
              label: main?.displayName ?? context.l10n.selectCategoryError,
              trailing: Padding(
                padding: const EdgeInsetsDirectional.only(end: Sp.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      context.l10n.splitRest,
                      style: AppTextStyles.caption.copyWith(
                        color: palette.textLow,
                      ),
                    ),
                    Text(
                      rest == null
                          ? '—'
                          : CurrencyFormatter.formatAmount(
                              rest,
                              currency: currency,
                            ),
                      style: AppTextStyles.bodyMedium.copyWith(
                        color: over ? palette.danger : palette.textHigh,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            for (final (i, part) in parts.indexed)
              _Row(
                key: ObjectKey(part),
                category: _category(part.category),
                label:
                    _category(part.category)?.displayName ??
                    context.l10n.splitChooseCategory,
                onTap: () => _pick(context, i),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 112,
                      child: TextField(
                        controller: part.amount,
                        textAlign: TextAlign.end,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: [AmountInputFormatter()],
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: context.l10n.splitPartAmount,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: context.l10n.splitRemovePart,
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () {
                        parts.removeAt(i).dispose();
                        onChanged();
                      },
                    ),
                  ],
                ),
              ),
            if (error != null || over)
              Padding(
                padding: const EdgeInsets.only(top: Sp.xs),
                child: Text(
                  error ??
                      context.l10n.splitTooMuch(
                        main?.displayName ?? context.l10n.category,
                      ),
                  style: AppTextStyles.caption.copyWith(color: palette.danger),
                ),
              ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: _choices(parts.length).isEmpty
                    ? null
                    : () => _add(context),
                icon: const Icon(Icons.add_rounded, size: 20),
                label: Text(context.l10n.splitAddCategory),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.category,
    required this.label,
    required this.trailing,
    this.onTap,
  });

  final Category? category;
  final String label;
  final Widget trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = FlourishPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: Sp.sm),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(Rad.md),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Sp.xs),
                child: Row(
                  children: [
                    CategoryIconWidget(
                      iconName: category?.icon ?? 'more_horiz',
                      color: Color(category?.color ?? AppColors.fallbackColor),
                      size: 36,
                      iconSize: 17,
                    ),
                    const SizedBox(width: Sp.md),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.bodyMedium.copyWith(
                          color: category == null
                              ? palette.textLow
                              : palette.textHigh,
                        ),
                      ),
                    ),
                    if (onTap != null)
                      Icon(
                        Icons.expand_more_rounded,
                        size: 18,
                        color: palette.textLow,
                      ),
                  ],
                ),
              ),
            ),
          ),
          trailing,
        ],
      ),
    );
  }
}
