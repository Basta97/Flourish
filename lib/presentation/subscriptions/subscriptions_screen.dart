import '../../core/services/usage_log.dart';
import 'package:flourish/core/finance/subscription_finder.dart';
import 'package:flourish/core/theme/app_colors.dart';
import 'package:flourish/core/theme/app_spacing.dart';
import 'package:flourish/core/theme/app_text_styles.dart';
import 'package:flourish/core/utils/currency_formatter.dart';
import 'package:flourish/core/utils/error_text.dart';
import 'package:flourish/data/database/database.dart';
import 'package:flourish/l10n/l10n.dart';
import 'package:flourish/presentation/providers/category_providers.dart';
import 'package:flourish/presentation/providers/finance_providers.dart';
import 'package:flourish/presentation/providers/theme_providers.dart';
import 'package:flourish/presentation/providers/transaction_providers.dart';
import 'package:flourish/shared/widgets/app_card.dart';
import 'package:flourish/shared/widgets/category_icon_widget.dart';
import 'package:flourish/shared/widgets/empty_state.dart';
import 'package:flourish/shared/widgets/liquid_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;

final subscriptionFinderProvider = Provider(
  (ref) => SubscriptionFinder(ref.watch(recurringServiceProvider)),
);

/// Subscriptions found in the ledger, refreshed when entries change.
final subscriptionsProvider = FutureProvider<List<SubscriptionCandidate>>((
  ref,
) {
  ref.watch(transactionsProvider);
  return ref.watch(subscriptionFinderProvider).find();
});

/// Their combined monthly cost in the reporting currency; null while a
/// rate is missing.
final subscriptionsMonthlyProvider = FutureProvider<Amount?>((ref) async {
  final found = await ref.watch(subscriptionsProvider.future);
  final currency = ref.watch(defaultCurrencyProvider);
  final valuation = ref.watch(valuationProvider);
  var total = Amount.zero;
  for (final s in found) {
    final value = await valuation.convert(s.monthly, s.currency, currency);
    if (value == null) return null;
    total += value;
  }
  return total;
});

/// Repeating charges in the ledger that are not tracked yet, with a way to
/// make each one a recurring entry or set it aside.
class SubscriptionsScreen extends ConsumerStatefulWidget {
  const SubscriptionsScreen({super.key});

  @override
  ConsumerState<SubscriptionsScreen> createState() =>
      _SubscriptionsScreenState();
}

class _SubscriptionsScreenState extends ConsumerState<SubscriptionsScreen> {
  final _busy = <String>{};

  Future<void> _act(
    SubscriptionCandidate s,
    Future<void> Function() work, {
    String? done,
  }) async {
    setState(() => _busy.add(s.key));
    try {
      await work();
      ref.invalidate(subscriptionsProvider);
      if (done != null && mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(done)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(describeError(e))));
      }
    } finally {
      if (mounted) setState(() => _busy.remove(s.key));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final found = ref.watch(subscriptionsProvider);
    final finder = ref.read(subscriptionFinderProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l.subscriptionsTitle)),
      body: LiquidPageBackground(
        child: found.when(
          loading: () =>
              const Center(child: CircularProgressIndicator.adaptive()),
          error: (e, _) => Center(child: Text(describeError(e))),
          data: (list) => list.isEmpty
              ? EmptyState(
                  icon: Icons.subscriptions_rounded,
                  title: l.subscriptionsEmptyTitle,
                  subtitle: l.subscriptionsEmptyBody,
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(
                    Sp.screenH,
                    Sp.lg,
                    Sp.screenH,
                    Sp.xxxl,
                  ),
                  children: [
                    _Summary(count: list.length),
                    for (final s in list)
                      Padding(
                        padding: const EdgeInsets.only(top: Sp.md),
                        child: _SubscriptionCard(
                          s: s,
                          busy: _busy.contains(s.key),
                          onTrack: () => _act(s, () {
                            UsageLog.event('subscription_track');
                            return finder.track(s);
                          }, done: l.subscriptionsTracked(s.name)),
                          onDismiss: () => _act(s, () => finder.dismiss(s.key)),
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _Summary extends ConsumerWidget {
  const _Summary({required this.count});
  final int count;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final monthly = ref.watch(subscriptionsMonthlyProvider).valueOrNull;
    final currency = ref.watch(defaultCurrencyProvider);
    return AppCard(
      padding: const EdgeInsets.all(Sp.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (monthly != null)
            Text(
              l.subscriptionsPerMonth(
                CurrencyFormatter.formatAmount(monthly, currency: currency),
              ),
              style: AppTextStyles.title,
            ),
          const SizedBox(height: Sp.xs),
          Text(
            l.subscriptionsFound(count),
            style: AppTextStyles.body.copyWith(
              color: AppColors.textSecondary(context),
            ),
          ),
        ],
      ),
    );
  }
}

class _SubscriptionCard extends ConsumerWidget {
  const _SubscriptionCard({
    required this.s,
    required this.busy,
    required this.onTrack,
    required this.onDismiss,
  });

  final SubscriptionCandidate s;
  final bool busy;
  final VoidCallback onTrack, onDismiss;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final palette = FlourishPalette.of(context);
    final category = (ref.watch(categoriesProvider).valueOrNull ?? const [])
        .cast<Category>()
        .where((c) => c.id == s.categoryId)
        .firstOrNull;
    final locale = Localizations.localeOf(context).toString();
    final schedule = switch (s.frequency) {
      'weekly' => l.subscriptionsWeekly,
      'yearly' => l.subscriptionsYearly,
      _ => l.subscriptionsMonthly,
    };
    final low = AppTextStyles.caption.copyWith(color: palette.textLow);
    return AppCard(
      padding: const EdgeInsets.all(Sp.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CategoryIconWidget(
                iconName: category?.icon ?? 'more_horiz',
                color: Color(category?.color ?? AppColors.fallbackColor),
                size: 42,
                iconSize: 19,
              ),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.name,
                      style: AppTextStyles.bodyMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      [
                        schedule,
                        l.subscriptionsNext(
                          DateFormat.MMMd(locale).format(s.next),
                        ),
                        l.subscriptionsCharges(s.count),
                      ].join(' · '),
                      style: low,
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    CurrencyFormatter.formatAmount(
                      s.amount,
                      currency: s.currency,
                    ),
                    textDirection: TextDirection.ltr,
                    style: AppTextStyles.number,
                  ),
                  if (s.priceChanged)
                    Text(
                      l.subscriptionsPriceUp,
                      style: low.copyWith(color: palette.warning),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: Sp.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: busy ? null : onDismiss,
                child: Text(l.subscriptionsDismiss),
              ),
              const SizedBox(width: Sp.sm),
              FilledButton(
                onPressed: busy ? null : onTrack,
                child: Text(l.subscriptionsTrack),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
