import 'package:flourish/l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/motion/motion.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_text_styles.dart';
import '../../shared/widgets/global_search_button.dart';
import '../../shared/widgets/pressable.dart';
import '../budgets/budgets_screen.dart';
import '../goals/goals_screen.dart';
import 'spending_stats_view.dart';

/// Insights: where the money went this month first, then the plans that
/// shape it (budgets, goals). What is owned lives on the Assets tab.
class InsightsScreen extends ConsumerStatefulWidget {
  static const tabs = ['spending', 'budgets', 'goals'];

  final String? initialTab;
  const InsightsScreen({super.key, this.initialTab});

  @override
  ConsumerState<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends ConsumerState<InsightsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _controller = TabController(
    length: InsightsScreen.tabs.length,
    initialIndex: InsightsScreen.tabs
        .indexOf(widget.initialTab ?? '')
        .clamp(0, InsightsScreen.tabs.length - 1),
    vsync: this,
  );

  /// The highlighted chip. It follows the finger: set on tap and while
  /// swiping, rather than after the page slide finishes.
  late int _selected = _controller.index;

  @override
  void initState() {
    super.initState();
    _controller.animation!.addListener(() {
      // During a tap-driven slide, keep the tapped chip lit instead of
      // flickering through the tabs in between.
      if (_controller.indexIsChanging) return;
      final nearest = _controller.animation!.value.round();
      if (nearest != _selected) setState(() => _selected = nearest);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final labels = [l.spending, l.budgets, l.goals];
    return Scaffold(
      appBar: AppBar(
        title: Text(l.insights),
        actions: [
          const GlobalSearchButton(),
          const SizedBox(width: Sp.xs),
        ],
      ),
      body: Column(
        children: [
          SizedBox(
            height: 44,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: Sp.screenH),
              itemCount: labels.length,
              separatorBuilder: (_, _) => const SizedBox(width: Sp.sm),
              itemBuilder: (context, i) => _TabChip(
                label: labels[i],
                selected: _selected == i,
                onTap: () {
                  if (i == _selected) return;
                  Haptics.select();
                  setState(() => _selected = i);
                  // Paint the highlight first; the page slide, which may
                  // build a whole tab, starts on the following frame.
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted || _selected != i) return;
                    _controller.animateTo(
                      i,
                      duration: Motion.of(context, Motion.base),
                      curve: Motion.morph,
                    );
                  });
                },
              ),
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _controller,
              children: const [
                _KeepAlive(child: SpendingStatsView()),
                _KeepAlive(child: BudgetsScreen(embedded: true)),
                _KeepAlive(child: GoalsScreen(embedded: true)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TabChip extends StatelessWidget {
  const _TabChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = FlourishPalette.of(context);
    // No ink ripple: its pale wash over the newly active chip took a
    // quarter second to fade and made the switch look slow.
    return Center(
      child: Pressable(
        onTap: onTap,
        haptic: false,
        scale: 0.94,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: Sp.lg,
            vertical: Sp.sm,
          ),
          decoration: ShapeDecoration(
            color: selected ? palette.accent : AppColors.mutedSurface(context),
            shape: StadiumBorder(
              side: BorderSide(
                color: selected ? palette.accent : palette.stroke,
              ),
            ),
          ),
          child: Text(
            label,
            style: AppTextStyles.bodyMedium.copyWith(
              color: selected
                  ? Theme.of(context).colorScheme.onPrimary
                  : palette.textHigh,
            ),
          ),
        ),
      ),
    );
  }
}

/// Keeps a visited tab built, so switching back to it is instant instead of
/// rebuilding the page (and replaying its entrance) every time.
class _KeepAlive extends StatefulWidget {
  const _KeepAlive({required this.child});

  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
