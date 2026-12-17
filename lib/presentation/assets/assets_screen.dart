import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../../core/motion/motion.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/currency_formatter.dart';
import '../../l10n/l10n.dart';
import '../../shared/widgets/animated_counter.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/global_search_button.dart';
import '../../shared/widgets/shimmer_loading.dart';
import '../../shared/widgets/spring_bottom_sheet.dart';
import '../../shared/widgets/tap_bounce.dart';
import '../../domain/finance/models.dart';
import '../providers/assets_providers.dart';
import '../providers/theme_providers.dart';
import '../wealth/widgets/asset_tile.dart';
import 'asset_form_sheet.dart';

/// Icon and tint for each asset type.
(IconData, Color) assetTypeStyle(AssetType type) => switch (type) {
  AssetType.gold => (Icons.workspace_premium_rounded, const Color(0xFFE8C46E)),
  AssetType.silver => (Icons.diamond_outlined, const Color(0xFFB8C2CF)),
  AssetType.stock => (Icons.show_chart_rounded, const Color(0xFF5B9DF5)),
  AssetType.currency => (Icons.payments_rounded, const Color(0xFF4FD1A1)),
  AssetType.crypto => (Icons.currency_bitcoin_rounded, const Color(0xFFF4A261)),
  AssetType.other => (Icons.category_rounded, const Color(0xFF8B7CF6)),
};

String assetTypeLabel(AppLocalizations l, AssetType type) => switch (type) {
  AssetType.gold => l.assetTypeGold,
  AssetType.silver => l.assetTypeSilver,
  AssetType.stock => l.assetTypeStock,
  AssetType.currency => l.assetTypeCurrency,
  AssetType.crypto => l.assetTypeCrypto,
  AssetType.other => l.assetTypeOther,
};

/// Everything owned, as one total in the main currency: gold, silver,
/// stocks, cash in other currencies, crypto and anything else, each valued
/// as quantity × live price (or a price the person typed).
class AssetsScreen extends ConsumerStatefulWidget {
  const AssetsScreen({super.key});

  @override
  ConsumerState<AssetsScreen> createState() => _AssetsScreenState();
}

class _AssetsScreenState extends ConsumerState<AssetsScreen> {
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    // Bring prices up to date on open; cached ones younger than a few
    // hours are kept, so this costs nothing most of the time.
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  Future<void> _refresh({bool force = false}) async {
    if (_refreshing || !mounted) return;
    setState(() => _refreshing = true);
    final service = ref.read(assetsServiceProvider);
    try {
      await service.refresh(ref.read(defaultCurrencyProvider), force: force);
    } catch (_) {
      // Prices stay as they were; the list says which ones are missing.
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
    if (!mounted || !force) return;
    service.warnings.isEmpty ? Haptics.success() : Haptics.warning();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          service.warnings.isEmpty
              ? context.l10n.pricesRefreshed
              : service.warnings.join('\n'),
        ),
      ),
    );
  }

  void _add([AssetType? type, String? code]) {
    Haptics.tap();
    showSpringBottomSheet(
      context: context,
      builder: (_) => AssetFormSheet(initialType: type, initialCode: code),
    );
  }

  /// Asks for the cash expenses come out of, while none follows spending
  /// in the main currency.
  Widget _cashPrompt(BuildContext context, AssetsSummary s) {
    final l = context.l10n;
    final palette = FlourishPalette.of(context);
    return AppCard(
      onTap: () => _add(AssetType.currency, s.currency),
      child: Row(
        children: [
          Icon(Icons.payments_rounded, color: palette.accent),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.cashPromptTitle, style: AppTextStyles.subtitle),
                const SizedBox(height: 2),
                Text(
                  l.cashPromptBody(s.currency),
                  style: AppTextStyles.caption.copyWith(color: palette.textLow),
                ),
              ],
            ),
          ),
          const SizedBox(width: Sp.sm),
          Icon(Icons.add_rounded, color: palette.accent),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final summary = ref.watch(assetsSummaryProvider);
    return Scaffold(
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        slivers: [
          SliverAppBar(
            pinned: true,
            title: Text(l.assets),
            actions: [
              const GlobalSearchButton(),
              TapBounce(
                child: IconButton(
                  tooltip: l.refreshPrices,
                  onPressed: () => _refresh(force: true),
                  icon: AnimatedRotation(
                    turns: _refreshing ? 1 : 0,
                    duration: Motion.of(context, Motion.chart),
                    curve: Motion.morph,
                    child: const Icon(Icons.refresh_rounded),
                  ),
                ),
              ),
              TapBounce(
                child: IconButton(
                  tooltip: l.addAsset,
                  onPressed: _add,
                  icon: const Icon(Icons.add_rounded),
                ),
              ),
              const SizedBox(width: Sp.xs),
            ],
          ),
          CupertinoSliverRefreshControl(onRefresh: () => _refresh(force: true)),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              Sp.screenH,
              Sp.sm,
              Sp.screenH,
              Sp.bottomNavClear + Sp.lg,
            ),
            sliver: SliverList.list(
              children: summary.when(
                data: (s) => _content(context, s),
                loading: () => [
                  ShimmerLoading.card(height: 170),
                  const SizedBox(height: Sp.lg),
                  for (var i = 0; i < 3; i++) ShimmerLoading.listItem(),
                ],
                error: (e, _) => [
                  EmptyState(
                    icon: Icons.error_outline_rounded,
                    title: l.somethingWentWrong,
                    action: TextButton(
                      onPressed: () => ref.invalidate(assetsSummaryProvider),
                      child: Text(l.retry),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _content(BuildContext context, AssetsSummary s) {
    final l = context.l10n;
    final hasCash = s.values.any(
      (v) => v.item.tracksSpending && v.item.code.toUpperCase() == s.currency,
    );
    final prompt = [
      if (!hasCash) ...[const SizedBox(height: Sp.lg), _cashPrompt(context, s)],
    ];
    if (s.values.isEmpty) {
      return [
        _TotalCard(summary: s),
        ...prompt,
        const SizedBox(height: Sp.xl),
        EmptyState(
          icon: Icons.savings_rounded,
          title: l.assetsEmptyTitle,
          subtitle: l.assetsEmptySubtitle,
          action: Wrap(
            alignment: WrapAlignment.center,
            spacing: Sp.sm,
            runSpacing: Sp.sm,
            children: [
              for (final type in AssetType.values)
                ActionChip(
                  avatar: Icon(
                    assetTypeStyle(type).$1,
                    size: 18,
                    color: assetTypeStyle(type).$2,
                  ),
                  label: Text(assetTypeLabel(l, type)),
                  onPressed: () => _add(type),
                ),
            ],
          ),
        ),
      ];
    }
    final groups = <AssetType, List<AssetValue>>{};
    for (final v in s.values) {
      groups.putIfAbsent(v.item.type, () => []).add(v);
    }
    // Biggest groups first, then the ones still waiting for a price.
    final shares = {for (final (t, sum) in s.byType) t: sum};
    final order = groups.keys.toList()
      ..sort(
        (a, b) =>
            (shares[b] ?? Amount.zero).compareTo(shares[a] ?? Amount.zero),
      );
    return [
      _TotalCard(summary: s),
      ...prompt,
      for (final type in order) ...[
        const SizedBox(height: Sp.xl),
        _GroupHeader(
          type: type,
          total: shares[type],
          totalAll: s.total,
          currency: s.currency,
        ),
        const SizedBox(height: Sp.sm),
        AssetGroup(
          children: [
            for (final v in groups[type]!)
              _AssetRow(
                key: ValueKey(v.item.id),
                value: v,
                currency: s.currency,
              ),
          ],
        ),
      ],
      const SizedBox(height: Sp.lg),
      Center(
        child: TextButton.icon(
          onPressed: _add,
          icon: const Icon(Icons.add_rounded),
          label: Text(l.addAsset),
        ),
      ),
    ];
  }
}

/// The total in the main currency, how fresh the prices are, and a bar of
/// how the total splits between types.
class _TotalCard extends StatelessWidget {
  const _TotalCard({required this.summary});

  final AssetsSummary summary;

  static const _textHigh = AppColors.textPrimaryDark;
  static const _textLow = AppColors.textSecondaryDark;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final s = summary;
    String fmt(double v) => CurrencyFormatter.format(v, currency: s.currency);
    final total = s.total;
    final pricedAt = s.pricedAt;
    final types = s.byType;
    return Container(
      padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.xl, Sp.xl, Sp.lg),
      decoration: BoxDecoration(
        color: AppColors.heroSurface(context),
        borderRadius: BorderRadius.circular(Rad.xl),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(
              const Color(0xFFE8C46E).withValues(alpha: 0.10),
              AppColors.heroSurface(context),
            ),
            AppColors.heroSurface(context),
          ],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l.totalAssetsCaps,
            style: AppTextStyles.eyebrow.copyWith(color: _textLow),
          ),
          const SizedBox(height: Sp.md),
          SizedBox(
            height: 44,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: AnimatedCounter(
                  value: total.toDouble(),
                  format: fmt,
                  exactText: fmt(total.rounded().toDouble()),
                  style: AppTextStyles.numberHero.copyWith(color: _textHigh),
                ),
              ),
            ),
          ),
          const SizedBox(height: Sp.sm),
          if (s.missing > 0)
            Text(
              l.assetsMissing(s.missing),
              style: AppTextStyles.caption.copyWith(color: AppColors.warning),
            )
          else if (pricedAt != null)
            Text(
              l.pricesFrom(
                DateFormat.MMMd().add_jm().format(pricedAt.toLocal()),
              ),
              style: AppTextStyles.caption.copyWith(color: _textLow),
            ),
          if (types.isNotEmpty && total > Amount.zero) ...[
            const SizedBox(height: Sp.lg),
            ClipRRect(
              borderRadius: BorderRadius.circular(Rad.full),
              child: SizedBox(
                height: 8,
                child: Row(
                  children: [
                    for (final (type, sum) in types)
                      Expanded(
                        flex: (sum / total * Amount('1000'))
                            .toDouble()
                            .round()
                            .clamp(1, 1000),
                        child: Container(
                          margin: const EdgeInsetsDirectional.only(end: 2),
                          color: assetTypeStyle(type).$2,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: Sp.md),
            Wrap(
              spacing: Sp.lg,
              runSpacing: Sp.xs,
              children: [
                for (final (type, sum) in types)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: assetTypeStyle(type).$2,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${assetTypeLabel(l, type)} '
                        '${(sum / total * Amount('100')).toDouble().round()}%',
                        style: AppTextStyles.caption.copyWith(
                          color: _textLow,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({
    required this.type,
    required this.total,
    required this.totalAll,
    required this.currency,
  });

  final AssetType type;
  final Amount? total;
  final Amount totalAll;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final palette = FlourishPalette.of(context);
    final sum = total;
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 2, end: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              assetTypeLabel(context.l10n, type).toUpperCase(),
              style: AppTextStyles.eyebrow.copyWith(color: palette.textLow),
            ),
          ),
          if (sum != null)
            Text(
              CurrencyFormatter.format(sum.toDouble(), currency: currency),
              style: AppTextStyles.caption.copyWith(
                color: palette.textLow,
                fontWeight: FontWeight.w700,
              ),
            ),
        ],
      ),
    );
  }
}

class _AssetRow extends StatelessWidget {
  const _AssetRow({super.key, required this.value, required this.currency});

  final AssetValue value;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final palette = FlourishPalette.of(context);
    final item = value.item;
    final (icon, tint) = assetTypeStyle(item.type);
    final unit = value.unitPrice;
    final unitText = unit == null || value.unitCurrency == null
        ? null
        : CurrencyFormatter.format(
            unit.toDouble(),
            currency: value.unitCurrency!,
          );
    final quantity = _quantity(item.quantity);
    final (title, detail) = switch (item.type) {
      AssetType.gold => (
        item.name.isEmpty
            ? '${l.assetTypeGold} ${l.karatValue(item.karat)}'
            : item.name,
        '$quantity g${unitText == null ? '' : ' · ${l.assetPerGram(unitText)}'}',
      ),
      AssetType.silver => (
        item.name.isEmpty ? l.assetTypeSilver : item.name,
        '$quantity g${unitText == null ? '' : ' · ${l.assetPerGram(unitText)}'}',
      ),
      AssetType.stock => (
        item.name.isEmpty ? item.code.toUpperCase() : item.name,
        '$quantity × ${item.code.toUpperCase()}'
            '${item.exchange.isEmpty ? '' : ' (${item.exchange.toUpperCase()})'}'
            '${unitText == null ? '' : ' · ${l.assetPerShare(unitText)}'}',
      ),
      AssetType.currency => (
        item.name.isEmpty ? item.code.toUpperCase() : item.name,
        '${CurrencyFormatter.format(value.held.toDouble(), currency: item.code.toUpperCase())}'
            '${unitText == null || item.code.toUpperCase() == value.unitCurrency ? '' : ' · ${l.assetRate(item.code.toUpperCase(), unitText)}'}',
      ),
      AssetType.crypto => (
        item.name.isEmpty ? item.code.toUpperCase() : item.name,
        '$quantity ${item.code.toUpperCase()}'
            '${unitText == null ? '' : ' · ${l.assetPerCoin(unitText)}'}',
      ),
      AssetType.other => (
        item.name.isEmpty ? l.assetTypeOther : item.name,
        l.assetYourPrice,
      ),
    };
    final total = value.value;
    return AssetTile(
      icon: icon,
      tint: tint,
      title: title,
      subtitle: detail,
      value: total == null
          ? l.needsPrice
          : CurrencyFormatter.format(total.toDouble(), currency: currency),
      valueTone: total == null ? palette.warning : null,
      secondary: item.tracksSpending
          ? l.assetFollowsShort
          : item.type == AssetType.other || item.type == AssetType.currency
          ? null
          : item.live
          ? l.assetLive
          : l.assetYourPrice,
      onTap: () {
        Haptics.tap();
        showSpringBottomSheet(
          context: context,
          builder: (_) => AssetFormSheet(editing: item, held: value.held),
        );
      },
    );
  }

  static String _quantity(Amount q) {
    final rounded = q.rounded(4);
    var text = rounded.toString();
    if (text.contains('.')) {
      text = text
          .replaceFirst(RegExp(r'0+$'), '')
          .replaceFirst(RegExp(r'\.$'), '');
    }
    return text;
  }
}
