import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// Follows sheets and dialogs on the root navigator, so the margins beside
/// [ReadableWidth]'s column dim and undim with their barrier.
class PopupDimObserver extends NavigatorObserver with ChangeNotifier {
  final _routes = <PopupRoute<dynamic>>[];

  /// The barrier colour the margins should show right now.
  Color get color {
    var best = Colors.transparent;
    for (final route in _routes) {
      final barrier = route.barrierColor!;
      final alpha = barrier.a * (route.animation?.value ?? 0);
      if (alpha > best.a) best = barrier.withValues(alpha: alpha);
    }
    return best;
  }

  /// The topmost popup a tap on the margins should close, if any.
  PopupRoute<dynamic>? get dismissible {
    final top = _routes.lastOrNull;
    return top != null && top.isCurrent && top.barrierDismissible ? top : null;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PopupRoute || route.barrierColor == null) return;
    final animation = route.animation;
    if (animation == null) return;
    _routes.add(route);
    animation.addListener(notifyListeners);
    void status(AnimationStatus s) {
      if (s != AnimationStatus.dismissed) return;
      animation
        ..removeListener(notifyListeners)
        ..removeStatusListener(status);
      _routes.remove(route);
      notifyListeners();
    }

    animation.addStatusListener(status);
    // A dialog shown while a frame is being built must not rebuild the
    // margins in the middle of that build.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => notifyListeners());
    } else {
      notifyListeners();
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute && _routes.remove(route)) {
      route.animation?.removeListener(notifyListeners);
      notifyListeners();
    }
  }
}

final popupDim = PopupDimObserver();

/// Tablets and unfolded foldables (which Android 16 lets rotate whatever the
/// portrait lock says) would stretch the phone layouts edge to edge. Keep
/// the app, its sheets and dialogs in a centred column instead, and tell
/// everything inside that the screen is that wide.
class ReadableWidth extends StatelessWidget {
  const ReadableWidth({super.key, required this.child});

  final Widget child;

  static const double maxWidth = 600;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final width = mq.size.width;
    if (width <= maxWidth + 120) return child;
    final side = (width - maxWidth) / 2;
    EdgeInsets inset(EdgeInsets e) => e.copyWith(
      left: math.max(0, e.left - side),
      right: math.max(0, e.right - side),
    );
    Widget margin({required bool left}) => Positioned(
      top: 0,
      bottom: 0,
      left: left ? 0 : null,
      right: left ? null : 0,
      width: side,
      child: ListenableBuilder(
        listenable: popupDim,
        builder: (context, _) {
          final dismissible = popupDim.dismissible;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: dismissible == null
                ? null
                : () => dismissible.navigator?.maybePop(),
            child: ColoredBox(color: popupDim.color),
          );
        },
      ),
    );
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Stack(
        children: [
          Center(
            child: SizedBox(
              width: maxWidth,
              child: MediaQuery(
                data: mq.copyWith(
                  size: Size(maxWidth, mq.size.height),
                  padding: inset(mq.padding),
                  viewPadding: inset(mq.viewPadding),
                  viewInsets: inset(mq.viewInsets),
                ),
                child: child,
              ),
            ),
          ),
          margin(left: true),
          margin(left: false),
        ],
      ),
    );
  }
}
