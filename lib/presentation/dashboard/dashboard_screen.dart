import 'package:flourish/shared/widgets/tap_bounce.dart';
import '../../shared/widgets/global_search_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/category_icon_widget.dart';
import '../../shared/category_label.dart';
import '../providers/insights_providers.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/motion/motion.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/currency_formatter.dart';
import '../../data/database/database.dart';
import '../../shared/widgets/animated_list_item.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/pressable.dart';
import '../../shared/widgets/spring_bottom_sheet.dart';
import '../../shared/widgets/share_row.dart' show ChangeBadge;
import '../../shared/widgets/transaction_swipe_tile.dart';
import '../providers/finance_providers.dart';
import '../providers/account_providers.dart';
import '../providers/category_providers.dart';
import '../providers/transaction_providers.dart';
import '../providers/theme_providers.dart';
import '../transactions/widgets/add_transaction_sheet.dart';
import 'widgets/setup_checklist.dart';
import 'widgets/spending_hero.dart';
import '../../l10n/l10n.dart';
import '../providers/locale_providers.dart';
import 'package:intl/intl.dart' show DateFormat;

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});
  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  Future<void> _refresh() async {
    final currency = ref.read(defaultCurrencyProvider);
    final market = ref.read(marketDataProvider);
    // Fills in exchange rates that foreign-currency spending needs.
    await market.refresh(reportingCurrency: currency, force: true);
    ref.invalidate(spendingPeriodProvider);
    if (!mounted) return;
    if (market.warnings.isEmpty) {
      Haptics.success();
    } else {
      Haptics.warning();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(market.warnings.join('\n'))));
    }
  }

  static String _greeting(BuildContext context) {
    final l = context.l10n;
    final hour = DateTime.now().hour;
    if (hour < 5) return l.greetingNight;
    if (hour < 12) return l.greetingMorning;
    if (hour < 18) return l.greetingAfternoon;
    return l.greetingEvening;
  }

  @override
  Widget build(BuildContext context) {
    final loadedTx = ref.watch(transactionsProvider).valueOrNull;
    final tx = loadedTx ?? const <Transaction>[];
    final categories = {
      for (final c in ref.watch(categoriesProvider).valueOrNull ?? <Category>[])
        c.id: c,
    };
    final accounts = {
      for (final a in ref.watch(accountsProvider).valueOrNull ?? <Account>[])
        a.id: a,
    };
    final currency = ref.watch(defaultCurrencyProvider);
    final expenses = tx
        .where((t) => t.type == 'expense' && t.linkedTransactionId == null)
        .take(8)
        .toList();
    final month = ref
        .watch(spendingPeriodProvider(ref.watch(currentMonthProvider)))
        .valueOrNull;

    final toReview = ref.watch(pendingDetectionsProvider).valueOrNull ?? 0;
    final sections = <Widget>[
      if (toReview > 0) ...[
        AppCard(
          onTap: () => context.push('/inbox'),
          padding: const EdgeInsets.symmetric(
            horizontal: Sp.lg,
            vertical: Sp.md,
          ),
          child: Row(
            children: [
              const Icon(Icons.mark_email_unread_rounded),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Text(
                  context.l10n.paymentsToReview(toReview),
                  style: AppTextStyles.bodyMedium,
                ),
              ),
              const Icon(Icons.chevron_right_rounded),
            ],
          ),
        ),
        const SizedBox(height: Sp.lg),
      ],
      const SetupChecklist(),
      SpendingHero(period: month),
      const SizedBox(height: Sp.xxl),
      _SectionHeader(
        title: context.l10n.whereItWent,
        action: month == null || month.categories.isEmpty
            ? null
            : context.l10n.seeAll,
        onAction: () {
          ref.read(selectedMonthProvider.notifier).state = ref.read(
            currentMonthProvider,
          );
          context.go('/insights?tab=spending');
        },
      ),
      const SizedBox(height: Sp.sm),
      _WhereItWent(month: month),
      const SizedBox(height: Sp.xxl),
      const _QuickActions(),
      const SizedBox(height: Sp.xxl + Sp.xs),
      _SectionHeader(
        title: context.l10n.recentExpenses,
        action: tx.isEmpty ? null : context.l10n.seeAll,
        onAction: () => context.go('/transactions'),
      ),
      const SizedBox(height: Sp.md),
      if (expenses.isEmpty)
        const _GetStarted()
      else
        _RecentActivity(
          transactions: expenses,
          categories: categories,
          accounts: accounts,
          currency: currency,
        ),
    ];

    return Scaffold(
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        slivers: [
          SliverSafeArea(
            bottom: false,
            sliver: SliverToBoxAdapter(
              child: _Header(greeting: _greeting(context)),
            ),
          ),
          CupertinoSliverRefreshControl(onRefresh: _refresh),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              Sp.screenH,
              Sp.sm,
              Sp.screenH,
              Sp.bottomNavClear + Sp.lg,
            ),
            sliver: SliverList.list(
              children: [
                // Sections enter in sequence: hero → pills → actions → list.
                for (var i = 0; i < sections.length; i++)
                  sections[i] is SizedBox
                      ? sections[i]
                      : AnimatedListItem(index: i ~/ 2, child: sections[i]),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Greeting and today's date on the left; amount privacy and settings on
/// the right. Sits directly under the status bar.
class _Header extends ConsumerWidget {
  const _Header({required this.greeting});

  final String greeting;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final palette = FlourishPalette.of(context);
    final hidden = ref.watch(hideAmountsProvider);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(
        Sp.screenH,
        Sp.md,
        Sp.sm,
        Sp.md,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  DateFormat.MMMMEEEEd().format(DateTime.now()).toUpperCase(),
                  style: AppTextStyles.eyebrow.copyWith(color: palette.textLow),
                ),
                const SizedBox(height: Sp.xs),
                Text(
                  greeting,
                  style: AppTextStyles.headline.copyWith(
                    color: palette.textHigh,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const GlobalSearchButton(),
          TapBounce(
            child: IconButton(
              tooltip: hidden ? l.showAmounts : l.hideAmounts,
              onPressed: () {
                Haptics.select();
                ref.read(hideAmountsProvider.notifier).toggle();
              },
              icon: AnimatedSwitcher(
                duration: Motion.of(context, Motion.base),
                transitionBuilder: (child, animation) =>
                    ScaleTransition(scale: animation, child: child),
                child: Icon(
                  hidden
                      ? Icons.visibility_off_rounded
                      : Icons.visibility_rounded,
                  key: ValueKey(hidden),
                ),
              ),
            ),
          ),
          TapBounce(
            child: IconButton(
              tooltip: l.settings,
              onPressed: () {
                Haptics.tap();
                context.push('/settings');
              },
              icon: const Icon(Icons.tune_rounded),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, this.action, this.onAction});

  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final palette = FlourishPalette.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: AppTextStyles.title.copyWith(color: palette.textHigh),
          ),
        ),
        if (action != null)
          TextButton(
            onPressed: () {
              Haptics.select();
              onAction?.call();
            },
            child: Text(action!),
          ),
      ],
    );
  }
}

/// This month's top categories: what each cost, its share of the month,
/// and how it compares with the same point last month.
class _WhereItWent extends ConsumerWidget {
  const _WhereItWent({required this.month});

  final SpendingPeriod? month;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = FlourishPalette.of(context);
    final l = context.l10n;
    final p = month;
    if (p == null) {
      return const SizedBox(height: 120);
    }
    if (p.categories.isEmpty) {
      return AppCard(
        padding: const EdgeInsets.all(Sp.lg),
        child: Text(
          l.noSpendingThisMonth,
          style: AppTextStyles.body.copyWith(color: palette.textLow),
        ),
      );
    }
    final total = p.spending.toDouble();
    final top = p.categories.take(5).toList();
    return AppCard(
      padding: const EdgeInsets.symmetric(vertical: Sp.xs),
      child: Column(
        children: [
          for (var i = 0; i < top.length; i++) ...[
            if (i > 0) Divider(height: 1, indent: 66, color: palette.stroke),
            _CategoryRow(
              spend: top[i],
              previous: p.previousOf(top[i]),
              share: total <= 0 ? 0 : top[i].amount.toDouble() / total,
              currency: p.currency,
              index: i,
              onTap: top[i].category == null
                  ? null
                  : () => context.go(
                      '/transactions?category=${top[i].category!.id}'
                      '&month=${p.start.year}-${p.start.month}',
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({
    required this.spend,
    required this.previous,
    required this.share,
    required this.currency,
    required this.index,
    this.onTap,
  });

  final CategorySpend spend;
  final Amount previous;
  final double share;
  final String currency;
  final int index;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = FlourishPalette.of(context);
    final l = context.l10n;
    final category = spend.category;
    final color = category != null
        ? Color(category.color)
        : Color(
            AppColors.categoryPalette[index % AppColors.categoryPalette.length],
          );
    final now = spend.amount.toDouble(), before = previous.toDouble();
    return Pressable(
      onTap: onTap,
      scale: 0.985,
      semanticLabel: category?.displayName ?? l.other,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: 10),
        child: Row(
          children: [
            CategoryIconWidget(
              iconName: category?.icon ?? 'category',
              color: color,
              size: 38,
              iconSize: 19,
            ),
            const SizedBox(width: Sp.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          category?.displayName ?? l.other,
                          style: AppTextStyles.bodyMedium.copyWith(
                            color: palette.textHigh,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        CurrencyFormatter.format(now, currency: currency),
                        style: AppTextStyles.numberSmall.copyWith(
                          color: palette.textHigh,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(Rad.full),
                          child: LinearProgressIndicator(
                            value: share.clamp(0.0, 1.0),
                            minHeight: 5,
                            backgroundColor: palette.stroke,
                            valueColor: AlwaysStoppedAnimation(color),
                          ),
                        ),
                      ),
                      const SizedBox(width: Sp.md),
                      ChangeBadge(
                        now: now,
                        before: before,
                        newLabel: l.categoryNewThisMonth,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions();

  @override
  Widget build(BuildContext context) {
    final palette = FlourishPalette.of(context);
    final l = context.l10n;
    final actions = [
      (l.budgets, '/insights?tab=budgets', Icons.track_changes_rounded),
      (l.goals, '/insights?tab=goals', Icons.flag_rounded),
      (l.recurring, '/recurring', Icons.repeat_rounded),
      (l.importAction, '/smart-import', Icons.document_scanner_rounded),
    ];
    return Row(
      children: [
        for (final (label, route, icon) in actions)
          Expanded(
            child: Pressable(
              semanticLabel: label,
              scale: 0.92,
              // Insights tabs live in the shell; pushing them would stack a
              // second navigation bar.
              onTap: () => route.startsWith('/insights')
                  ? context.go(route)
                  : context.push(route),
              child: Column(
                children: [
                  Container(
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: palette.surface,
                      border: Border.all(color: palette.stroke),
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [palette.raised, palette.surface],
                      ),
                    ),
                    child: Icon(icon, size: 22, color: palette.accent),
                  ),
                  const SizedBox(height: Sp.sm),
                  ExcludeSemantics(
                    child: Text(
                      label,
                      style: AppTextStyles.caption.copyWith(
                        color: palette.textLow,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Latest transactions grouped in one card with hairline dividers. Rows are
/// keyed by id, so a newly added transaction slides in on its own while the
/// existing rows stay put.
class _RecentActivity extends StatelessWidget {
  const _RecentActivity({
    required this.transactions,
    required this.categories,
    required this.accounts,
    required this.currency,
  });

  final List<Transaction> transactions;
  final Map<int, Category> categories;
  final Map<int, Account> accounts;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final palette = FlourishPalette.of(context);
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(Rad.lg),
        border: Border.all(color: palette.stroke),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Rad.lg),
        child: Column(
          children: [
            for (var i = 0; i < transactions.length; i++)
              KeyedSubtree(
                key: ValueKey(transactions[i].id),
                child: AnimatedListItem(
                  index: i,
                  delay: const Duration(milliseconds: 160),
                  child: Column(
                    children: [
                      if (i > 0)
                        Divider(height: 1, indent: 66, color: palette.stroke),
                      TransactionSwipeTile(
                        transaction: transactions[i],
                        category: categories[transactions[i].categoryId],
                        currency:
                            accounts[transactions[i].accountId]?.currency ??
                            currency,
                        compact: true,
                        margin: const EdgeInsets.symmetric(horizontal: Sp.xs),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _GetStarted extends StatelessWidget {
  const _GetStarted();

  @override
  Widget build(BuildContext context) {
    final palette = FlourishPalette.of(context);
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(Rad.lg),
        border: Border.all(color: palette.stroke),
      ),
      child: EmptyState(
        icon: Icons.receipt_long_rounded,
        title: context.l10n.noActivityYet,
        subtitle: context.l10n.noActivitySubtitle,
        action: FilledButton.icon(
          onPressed: () => showSpringBottomSheet(
            context: context,
            builder: (_) => const AddTransactionSheet(initialType: 'expense'),
          ),
          icon: const Icon(Icons.add_rounded),
          label: Text(context.l10n.addExpense),
        ),
      ),
    );
  }
}
