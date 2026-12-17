import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/amount_parser.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/error_text.dart';
import '../../../domain/finance/models.dart';
import '../../../l10n/l10n.dart';
import '../../../shared/widgets/animated_counter.dart';
import '../../../shared/widgets/bottom_sheet_scaffold.dart';
import '../../../shared/widgets/pressable.dart';
import '../../../shared/widgets/shimmer_loading.dart';
import '../../../shared/widgets/sparkline.dart';
import '../../../shared/widgets/spring_bottom_sheet.dart';
import '../../providers/insights_providers.dart';
import '../../transactions/widgets/transaction_form_parts.dart';
import 'net_worth_hero.dart' show HeroAurora;

/// The Home showcase: what this month has cost so far, how that compares
/// with the same point last month, the running total, and what today may
/// still cost under the monthly limit.
///
/// Dark in both themes, like a statement card; text inside uses fixed
/// light colors.
class SpendingHero extends ConsumerWidget {
  const SpendingHero({super.key, required this.period});

  /// This month, or null while it loads.
  final SpendingPeriod? period;

  static const _textHigh = AppColors.textPrimaryDark;
  static const _textLow = AppColors.textSecondaryDark;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Rad.xl),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: 0.14),
            Colors.white.withValues(alpha: 0.03),
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.expense.withValues(alpha: 0.08),
            blurRadius: 40,
            spreadRadius: -8,
            offset: const Offset(0, 18),
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 30,
            spreadRadius: -10,
            offset: const Offset(0, 20),
          ),
        ],
      ),
      padding: const EdgeInsets.all(1),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Rad.xl - 1),
        child: ColoredBox(
          color: AppColors.heroSurface(context),
          child: Stack(
            children: [
              const Positioned.fill(child: HeroAurora()),
              Padding(
                padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.xl, Sp.xl, Sp.lg),
                child: period == null
                    ? Theme(
                        data: Theme.of(
                          context,
                        ).copyWith(brightness: Brightness.dark),
                        child: _skeleton(),
                      )
                    : _content(context, ref, period!),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, WidgetRef ref, SpendingPeriod p) {
    final l = context.l10n;
    final palette = FlourishPalette.dark;
    final now = DateTime.now();
    String fmt(double v) => CurrencyFormatter.format(v, currency: p.currency);
    final change = p.changeVsPrevious(now);
    // Running total, so the line climbs through the month.
    final cumulative = <double>[];
    var sum = 0.0;
    for (final d in p.daily.take(p.elapsedDays(now).clamp(1, p.days))) {
      cumulative.add(sum += d.toDouble());
    }
    final limit = ref.watch(monthlyLimitProvider);
    final allowance = limit == null ? null : p.allowance(limit, now);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Pressable(
          scale: 0.98,
          onTap: () {
            ref.read(selectedMonthProvider.notifier).state = p.start;
            context.go('/insights?tab=spending');
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l.spentThisMonthCaps,
                      style: AppTextStyles.eyebrow.copyWith(color: _textLow),
                    ),
                  ),
                  const Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: _textLow,
                  ),
                ],
              ),
              const SizedBox(height: Sp.md),
              SizedBox(
                height: 46,
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: AnimatedCounter(
                      value: p.spending.toDouble(),
                      format: fmt,
                      exactText: fmt(p.spending.rounded().toDouble()),
                      style: AppTextStyles.numberHero.copyWith(
                        color: _textHigh,
                      ),
                    ),
                  ),
                ),
              ),
              if (change != null) ...[
                const SizedBox(height: Sp.xs),
                Row(
                  children: [
                    Icon(
                      change.abs() < 1
                          ? Icons.trending_flat_rounded
                          : change > 0
                          ? Icons.trending_up_rounded
                          : Icons.trending_down_rounded,
                      size: 16,
                      color: change.abs() < 1
                          ? _textLow
                          : change > 0
                          ? palette.expense
                          : palette.income,
                    ),
                    const SizedBox(width: Sp.xs),
                    Expanded(
                      child: Text(
                        change.abs() < 1
                            ? l.vsLastMonthSame
                            : change > 0
                            ? l.vsLastMonthMore('${change.round()}')
                            : l.vsLastMonthLess('${(-change).round()}'),
                        style: AppTextStyles.caption.copyWith(color: _textLow),
                      ),
                    ),
                  ],
                ),
              ],
              if (cumulative.length > 1 && cumulative.last > 0) ...[
                const SizedBox(height: Sp.md),
                Sparkline(
                  values: cumulative,
                  color: palette.expense,
                  height: 48,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: Sp.lg),
        Container(height: 1, color: Colors.white.withValues(alpha: 0.07)),
        const SizedBox(height: Sp.md),
        Pressable(
          scale: 0.98,
          semanticLabel: limit == null ? l.setMonthlyLimit : l.monthlyLimit,
          onTap: () => showSpringBottomSheet(
            context: context,
            builder: (_) => MonthlyLimitSheet(
              currency: p.currency,
              current: limit,
              suggestion: p.previousSpending > Amount.zero
                  ? p.previousSpending
                  : null,
            ),
          ),
          child: allowance == null
              ? _SetLimit(
                  // A limit exists but the month shown is not running.
                  hasLimit: limit != null,
                )
              : _Allowance(allowance: allowance, format: fmt),
        ),
      ],
    );
  }

  Widget _skeleton() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ShimmerLoading.block(width: 110, height: 11),
      const SizedBox(height: Sp.lg),
      ShimmerLoading.block(width: 200, height: 40, radius: Rad.md),
      const SizedBox(height: Sp.lg),
      ShimmerLoading.block(width: double.infinity, height: 48, radius: Rad.md),
      const SizedBox(height: Sp.xl),
      ShimmerLoading.block(width: 220, height: 24),
    ],
  );
}

class _SetLimit extends StatelessWidget {
  const _SetLimit({required this.hasLimit});

  final bool hasLimit;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.08),
            shape: BoxShape.circle,
          ),
          child: const Icon(
            Icons.today_rounded,
            size: 18,
            color: SpendingHero._textHigh,
          ),
        ),
        const SizedBox(width: Sp.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                hasLimit ? l.monthlyLimit : l.setMonthlyLimit,
                style: AppTextStyles.bodyMedium.copyWith(
                  color: SpendingHero._textHigh,
                ),
              ),
              Text(
                l.setMonthlyLimitHint,
                style: AppTextStyles.caption.copyWith(
                  color: SpendingHero._textLow,
                ),
              ),
            ],
          ),
        ),
        const Icon(
          Icons.chevron_right_rounded,
          size: 18,
          color: SpendingHero._textLow,
        ),
      ],
    );
  }
}

/// "EGP 420 left today", the per-day figure, what is left for the month and
/// a bar of the limit used so far.
class _Allowance extends StatelessWidget {
  const _Allowance({required this.allowance, required this.format});

  final DailyAllowance allowance;
  final String Function(double) format;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final palette = FlourishPalette.dark;
    final a = allowance;
    final overMonth = a.left < Amount.zero;
    final overToday = a.leftToday < Amount.zero;
    final headline = overMonth
        ? l.limitOver(format((-a.left).toDouble()), format(a.limit.toDouble()))
        : overToday
        ? l.overToday(format((-a.leftToday).toDouble()))
        : l.leftToday(format(a.leftToday.toDouble()));
    final tone = overMonth || overToday ? palette.expense : palette.income;
    final used = a.used.clamp(0.0, 1.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              l.dailyAllowance.toUpperCase(),
              style: AppTextStyles.eyebrow.copyWith(
                color: SpendingHero._textLow,
              ),
            ),
            const Spacer(),
            Text(
              l.daysLeft(a.daysLeft),
              style: AppTextStyles.caption.copyWith(
                color: SpendingHero._textLow,
              ),
            ),
          ],
        ),
        const SizedBox(height: Sp.sm),
        Text(
          headline,
          style: AppTextStyles.title.copyWith(color: tone),
          maxLines: 2,
        ),
        const SizedBox(height: Sp.xs),
        if (!overMonth)
          Text(
            l.allowanceDetail(
              format(a.perDay.toDouble()),
              format(a.left.toDouble()),
            ),
            style: AppTextStyles.caption.copyWith(color: SpendingHero._textLow),
          ),
        const SizedBox(height: Sp.md),
        ClipRRect(
          borderRadius: BorderRadius.circular(Rad.full),
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: used),
            duration: Motion.of(context, Motion.chart),
            curve: Motion.enter,
            builder: (context, v, _) => LinearProgressIndicator(
              value: v,
              minHeight: 6,
              backgroundColor: Colors.white.withValues(alpha: 0.08),
              valueColor: AlwaysStoppedAnimation(
                a.used > 1
                    ? palette.expense
                    : a.used > 0.85
                    ? palette.warning
                    : palette.income,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Sets or removes the monthly spending limit behind the daily allowance.
class MonthlyLimitSheet extends ConsumerStatefulWidget {
  const MonthlyLimitSheet({
    super.key,
    required this.currency,
    this.current,
    this.suggestion,
  });

  final String currency;
  final Amount? current;

  /// Prefilled when there is no limit yet: last month's spending.
  final Amount? suggestion;

  @override
  ConsumerState<MonthlyLimitSheet> createState() => _MonthlyLimitSheetState();
}

class _MonthlyLimitSheetState extends ConsumerState<MonthlyLimitSheet> {
  late final _controller = TextEditingController(
    text:
        (widget.current ?? widget.suggestion)
            ?.rounded(CurrencyFormatter.decimalsFor(widget.currency))
            .toString() ??
        '',
  );
  String? _error;
  SubmitState _state = SubmitState.idle;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save(Amount? limit) async {
    if (_state != SubmitState.idle) return;
    if (limit == null && widget.current == null) return;
    setState(() => _state = SubmitState.busy);
    try {
      await setMonthlyLimit(limit);
    } catch (e) {
      if (mounted) {
        setState(() {
          _state = SubmitState.idle;
          _error = describeError(e);
        });
      }
      return;
    }
    Haptics.success();
    if (!mounted) return;
    setState(() => _state = SubmitState.done);
    await Future<void>.delayed(Motion.of(context, Motion.base));
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final palette = FlourishPalette.of(context);
    return BottomSheetScaffold(
      title: l.monthlyLimit,
      headerTrailing: widget.current == null
          ? null
          : TextButton(
              onPressed: _state == SubmitState.idle ? () => _save(null) : null,
              style: TextButton.styleFrom(foregroundColor: palette.danger),
              child: Text(l.removeLimit),
            ),
      children: [
        Text(
          l.monthlyLimitHelp,
          style: AppTextStyles.body.copyWith(color: palette.textLow),
        ),
        const SizedBox(height: Sp.xl),
        AmountInput(
          controller: _controller,
          currency: widget.currency,
          color: palette.accent,
          errorText: _error,
          autofocus: true,
          onChanged: (_) => setState(() => _error = null),
        ),
        const SizedBox(height: Sp.xl),
        SubmitButton(
          label: l.save,
          color: palette.accent,
          state: _state,
          onPressed: () {
            final parsed = AmountParser.parse(
              _controller.text,
              currency: widget.currency,
            );
            if (!parsed.isValid) {
              setState(() => _error = parsed.error);
              return;
            }
            _save(parsed.value);
          },
        ),
      ],
    );
  }
}
