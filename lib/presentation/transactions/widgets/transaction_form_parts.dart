import 'package:flourish/shared/category_label.dart';
import 'package:flourish/l10n/l10n.dart';
import 'package:flourish/core/utils/amount_parser.dart';
import 'package:flourish/core/finance/payment_methods.dart';
import 'package:flourish/core/utils/currency_formatter.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:flourish/core/motion/motion.dart';
import 'package:flourish/core/theme/app_colors.dart';
import 'package:flourish/core/theme/app_spacing.dart';
import 'package:flourish/core/theme/app_text_styles.dart';
import 'package:flourish/data/database/database.dart';
import 'package:flourish/shared/widgets/category_icon_widget.dart';
import 'package:flourish/shared/widgets/pressable.dart';
import 'package:flourish/shared/widgets/amount_calculator_button.dart';

/// Building blocks shared by the Add and Edit transaction sheets.

/// Accent for a transaction mode: expense coral, income mint, transfer jade.
Color modeColor(BuildContext context, String mode) {
  final palette = FlourishPalette.of(context);
  return switch (mode) {
    'income' => palette.income,
    'expense' => palette.expense,
    _ => palette.accent,
  };
}

/// Small uppercase section label inside a sheet.
class FormLabel extends StatelessWidget {
  const FormLabel(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: Sp.sm, start: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text.toUpperCase(),
              style: AppTextStyles.eyebrow.copyWith(
                color: FlourishPalette.of(context).textLow,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Large centered amount entry under a currency-code label. The digits take
/// the mode color, cross-fading
/// when the mode changes.
class AmountInput extends StatelessWidget {
  const AmountInput({
    super.key,
    required this.controller,
    required this.currency,
    required this.color,
    this.errorText,
    this.autofocus = false,
    this.onChanged,
  });

  final TextEditingController controller;
  final String currency;
  final Color color;
  final String? errorText;
  final bool autofocus;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = FlourishPalette.of(context);
    return Column(
      children: [
        Text(
          currency,
          style: AppTextStyles.eyebrow.copyWith(color: palette.textLow),
        ),
        const SizedBox(height: Sp.xs),
        TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: color),
          duration: Motion.of(context, Motion.base),
          curve: Motion.morph,
          builder: (context, tint, _) => TextField(
            controller: controller,
            autofocus: autofocus,
            textAlign: TextAlign.center,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [AmountInputFormatter()],
            cursorColor: tint,
            style: AppTextStyles.numberHero.copyWith(color: tint),
            decoration: InputDecoration(
              suffixIcon: AmountCalculatorButton(
                controller: controller,
                decimalPlaces: CurrencyFormatter.decimalsFor(currency),
                onChanged: onChanged,
              ),
              hintText: CurrencyFormatter.decimalsFor(currency) == 0
                  ? '0'
                  : '0.${'0' * CurrencyFormatter.decimalsFor(currency)}',
              hintStyle: AppTextStyles.numberHero.copyWith(
                color: palette.textLow.withValues(alpha: 0.35),
              ),
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              errorBorder: InputBorder.none,
              focusedErrorBorder: InputBorder.none,
              errorText: errorText,
              errorStyle: AppTextStyles.caption.copyWith(
                color: FlourishPalette.of(context).danger,
              ),
              contentPadding: const EdgeInsets.symmetric(vertical: Sp.sm),
            ),
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}

/// Horizontally scrolling account pills; the selected one gets a tinted ring.
class AccountChips extends StatelessWidget {
  const AccountChips({
    super.key,
    required this.accounts,
    required this.selectedId,
    required this.onSelected,
    required this.color,
  });

  final List<Account> accounts;
  final int? selectedId;
  final ValueChanged<int> onSelected;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final palette = FlourishPalette.of(context);
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: accounts.length,
        separatorBuilder: (_, _) => const SizedBox(width: Sp.sm),
        itemBuilder: (context, i) {
          final a = accounts[i];
          final selected = a.id == selectedId;
          // Builder gives each chip its own context so the selected one can
          // be scrolled into view.
          return Builder(
            builder: (chipContext) {
              // Bring a preselected chip into view (no-op once visible).
              if (selected) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!chipContext.mounted) return;
                  Scrollable.ensureVisible(
                    chipContext,
                    alignmentPolicy:
                        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
                  );
                });
              }
              return Pressable(
                haptic: false,
                scale: 0.95,
                semanticLabel: a.name,
                onTap: () {
                  if (selected) return;
                  Haptics.select();
                  onSelected(a.id);
                  Scrollable.ensureVisible(
                    chipContext,
                    alignment: 0.5,
                    duration: Motion.of(chipContext, Motion.base),
                    curve: Motion.morph,
                  );
                },
                child: AnimatedContainer(
                  duration: Motion.of(context, Motion.base),
                  curve: Motion.morph,
                  padding: const EdgeInsets.symmetric(horizontal: Sp.lg),
                  decoration: BoxDecoration(
                    color: selected
                        ? color.withValues(alpha: 0.14)
                        : AppColors.mutedSurface(context),
                    borderRadius: BorderRadius.circular(Rad.full),
                    border: Border.all(
                      color: selected
                          ? color.withValues(alpha: 0.6)
                          : palette.stroke,
                      width: selected ? 1.5 : 1,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        a.name,
                        style: AppTextStyles.bodyMedium.copyWith(
                          color: selected ? palette.textHigh : palette.textLow,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        a.currency,
                        style: AppTextStyles.caption.copyWith(
                          color: selected ? color : palette.textLow,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// Four-column category picker. Selection springs a tinted ring around the
/// tile and nudges it up in scale. When [onAdd] is set, a trailing tile
/// lets the person create a category without leaving the form.
class CategoryGrid extends StatelessWidget {
  const CategoryGrid({
    super.key,
    required this.categories,
    required this.selectedId,
    required this.onSelected,
    this.onAdd,
    this.onMore,
  });

  final List<Category> categories;
  final int? selectedId;
  final ValueChanged<int> onSelected;
  final VoidCallback? onAdd;

  /// When set, the last tile shows the rest of the categories instead of
  /// adding a new one.
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final palette = FlourishPalette.of(context);
    final addTile = onMore ?? onAdd;
    final more = onMore != null;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      itemCount: categories.length + (addTile == null ? 0 : 1),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        mainAxisSpacing: Sp.sm,
        crossAxisSpacing: Sp.sm,
        mainAxisExtent: 84,
      ),
      itemBuilder: (context, i) {
        if (addTile != null && i == categories.length) {
          return Pressable(
            haptic: false,
            scale: 0.92,
            semanticLabel: more
                ? context.l10n.showMoreCategories
                : context.l10n.addCategory,
            onTap: addTile,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Rad.md),
                border: Border.all(color: palette.stroke),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      more ? Icons.expand_more_rounded : Icons.add_rounded,
                      size: 20,
                      color: AppColors.primary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    more
                        ? context.l10n.showMoreCategories
                        : context.l10n.newCategory,
                    maxLines: 1,
                    style: AppTextStyles.caption.copyWith(
                      fontSize: 11,
                      color: palette.textLow,
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        final c = categories[i];
        final selected = c.id == selectedId;
        final tint = Color(c.color);
        return Pressable(
          haptic: false,
          scale: 0.92,
          semanticLabel: c.displayName,
          onTap: () {
            if (selected) return;
            Haptics.select();
            onSelected(c.id);
          },
          child: AnimatedContainer(
            duration: Motion.of(context, Motion.base),
            curve: Motion.morph,
            decoration: BoxDecoration(
              color: selected
                  ? tint.withValues(alpha: 0.12)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(Rad.md),
              border: Border.all(
                color: selected ? tint.withValues(alpha: 0.7) : palette.stroke,
                width: selected ? 1.5 : 1,
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedScale(
                  scale: selected ? 1.1 : 1,
                  duration: Motion.of(context, Motion.slow),
                  curve: Motion.springSnappy,
                  child: CategoryIconWidget(
                    iconName: c.icon,
                    color: tint,
                    size: 36,
                    iconSize: 18,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  c.displayName,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.caption.copyWith(
                    fontSize: 11,
                    color: selected ? palette.textHigh : palette.textLow,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Date row with quick Today / Yesterday pills and a full picker.
/// Picking a date keeps the original time of day.
class DatePills extends StatelessWidget {
  const DatePills({super.key, required this.value, required this.onChanged});

  final DateTime value;
  final ValueChanged<DateTime> onChanged;

  static DateTime _withTime(DateTime day, DateTime time) =>
      DateTime(day.year, day.month, day.day, time.hour, time.minute);

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(value.year, value.month, value.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final isToday = day == today, isYesterday = day == yesterday;
    final other = !isToday && !isYesterday;

    return Row(
      children: [
        _Pill(
          label: context.l10n.today,
          selected: isToday,
          onTap: () => onChanged(_withTime(today, value)),
        ),
        const SizedBox(width: Sp.sm),
        _Pill(
          label: context.l10n.yesterday,
          selected: isYesterday,
          onTap: () => onChanged(_withTime(yesterday, value)),
        ),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: _Pill(
            icon: Icons.calendar_today_rounded,
            label: other
                ? DateFormat('EEE, MMM d, y').format(value)
                : context.l10n.pick,
            selected: other,
            onTap: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: value,
                firstDate: now.subtract(const Duration(days: 365 * 5)),
                lastDate: now.add(const Duration(days: 365 * 5)),
              );
              if (picked != null) onChanged(_withTime(picked, value));
            },
          ),
        ),
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final palette = FlourishPalette.of(context);
    final fg = selected ? palette.textHigh : palette.textLow;
    return Pressable(
      scale: 0.95,
      onTap: () {
        Haptics.select();
        onTap();
      },
      haptic: false,
      child: AnimatedContainer(
        duration: Motion.of(context, Motion.base),
        curve: Motion.morph,
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: Sp.md),
        decoration: BoxDecoration(
          color: selected ? palette.raised : AppColors.mutedSurface(context),
          borderRadius: BorderRadius.circular(Rad.full),
          border: Border.all(
            color: selected ? palette.highlight : palette.stroke,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.caption.copyWith(color: fg),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum SubmitState { idle, busy, done }

/// Primary action that tints with the mode and morphs label → spinner → ✓.
class SubmitButton extends StatelessWidget {
  const SubmitButton({
    super.key,
    required this.label,
    required this.color,
    required this.state,
    required this.onPressed,
  });

  final String label;
  final Color color;
  final SubmitState state;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final onColor =
        ThemeData.estimateBrightnessForColor(color) == Brightness.dark
        ? Colors.white
        : AppColors.backgroundDark;
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: color),
      duration: Motion.of(context, Motion.base),
      curve: Motion.morph,
      builder: (context, tint, _) => FilledButton(
        onPressed: state == SubmitState.idle ? onPressed : () {},
        style: FilledButton.styleFrom(
          backgroundColor: tint,
          foregroundColor: onColor,
          minimumSize: const Size.fromHeight(54),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Rad.full),
          ),
          textStyle: AppTextStyles.subtitle,
        ),
        child: AnimatedSwitcher(
          duration: Motion.of(context, Motion.base),
          switchInCurve: Motion.settle,
          transitionBuilder: (child, animation) => ScaleTransition(
            scale: animation,
            child: FadeTransition(opacity: animation, child: child),
          ),
          child: switch (state) {
            SubmitState.idle => Text(label, key: const ValueKey('label')),
            SubmitState.busy => SizedBox(
              key: const ValueKey('busy'),
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2.4,
                color: onColor,
              ),
            ),
            SubmitState.done => Icon(
              Icons.check_rounded,
              key: const ValueKey('done'),
              size: 28,
              color: onColor,
            ),
          },
        ),
      ),
    );
  }
}

/// Future-dated entries change balances immediately; make sure that is
/// intended. Returns false when the user backs out.
Future<bool> confirmFutureDate(BuildContext context, DateTime date) async {
  final now = DateTime.now();
  if (!DateTime(
    date.year,
    date.month,
    date.day,
  ).isAfter(DateTime(now.year, now.month, now.day))) {
    return true;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(context.l10n.futureDateTitle),
      content: Text(ctx.l10n.futureDateBody(DateFormat.yMMMd().format(date))),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(context.l10n.changeDate),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(context.l10n.saveAnyway),
        ),
      ],
    ),
  );
  return ok == true;
}

/// What paid for an entry: one of the account's saved cards/wallets, or a
/// general method that fits the account. Selecting the active chip clears it.
class PaidWithChips extends StatelessWidget {
  const PaidWithChips({
    super.key,
    required this.account,
    required this.instruments,
    required this.instrumentId,
    required this.method,
    required this.onChanged,
    required this.color,
  });

  final Account account;
  final List<PaymentInstrument> instruments;
  final int? instrumentId;
  final String? method;
  final void Function(int? instrumentId, String? method) onChanged;
  final Color color;

  static List<String> genericMethods(String accountType) =>
      switch (accountType) {
        'cash' => const ['cash'],
        'credit' => const ['credit_card'],
        'ewallet' => const ['mobile_wallet', 'instapay'],
        _ => const ['debit_card', 'bank_transfer', 'instapay'],
      };

  @override
  Widget build(BuildContext context) {
    final mine = instruments
        .where((i) => i.accountId == account.id && !i.archived)
        .toList();
    // Generic methods already covered by a saved card are not repeated.
    final generic = genericMethods(
      account.type,
    ).where((m) => !mine.any((i) => i.kind == m)).toList();
    Widget chip(String label, bool selected, VoidCallback onTap) => ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      selectedColor: color.withValues(alpha: 0.16),
      side: BorderSide(color: selected ? color : Colors.transparent),
      showCheckmark: false,
    );
    return Wrap(
      spacing: Sp.sm,
      runSpacing: Sp.sm,
      children: [
        for (final i in mine)
          chip(
            i.label,
            instrumentId == i.id,
            () => instrumentId == i.id
                ? onChanged(null, null)
                : onChanged(i.id, i.kind),
          ),
        for (final m in generic)
          chip(
            PaymentMethods.label(m),
            instrumentId == null && method == m,
            () => instrumentId == null && method == m
                ? onChanged(null, null)
                : onChanged(null, m),
          ),
      ],
    );
  }
}
