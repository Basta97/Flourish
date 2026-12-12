import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

/// A private record of which screens and features the owner uses, to
/// decide later what to keep and what to cut.
///
/// It exists only in builds made with
/// `--dart-define=FLOURISH_USAGE_LOG=true`; every other build compiles it
/// out and records nothing. It counts screen visits, time on each screen
/// and a few named actions per day. It never stores amounts, names, notes,
/// messages or search text, never leaves the device, and is not part of
/// backups or exports. On Android it is a JSON file in the app's own
/// external folder, read over USB with:
///
///     adb pull /sdcard/Android/data/com.flourish.app/files/usage-log.json
abstract final class UsageLog {
  static const enabled = bool.fromEnvironment('FLOURISH_USAGE_LOG');

  /// Days kept in the file.
  static const keepDays = 180;
  static const fileName = 'usage-log.json';

  static Map<String, dynamic> _days = {};
  static File? _file;
  static String? _screen;
  static DateTime? _since;
  static int _unsaved = 0;
  static AppLifecycleListener? _lifecycle;

  /// Loads the file and starts following [routes] (the router's current
  /// location). Does nothing unless [enabled].
  static Future<void> start({
    required Listenable router,
    required String Function() location,
    Directory? directory,
  }) async {
    if (!enabled) return;
    try {
      final dir =
          directory ??
          (Platform.isAndroid
              ? await getExternalStorageDirectory()
              : await getApplicationSupportDirectory());
      if (dir == null) return;
      _file = File('${dir.path}/$fileName');
      if (await _file!.exists()) {
        final json = jsonDecode(await _file!.readAsString());
        if (json is Map && json['days'] is Map) {
          _days = Map<String, dynamic>.from(json['days'] as Map);
        }
      }
    } catch (e) {
      debugPrint('Usage log unavailable: $e');
      _file = null;
      return;
    }
    void follow() => screen(location());
    router.addListener(follow);
    follow();
    event('app_open');
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _since = DateTime.now();
        event('app_open');
      },
      onHide: () {
        _closeScreen();
        unawaited(save());
      },
    );
  }

  /// The person is now on [path]. Ids are folded so every account page
  /// counts as one screen.
  static void screen(String path) {
    if (!enabled || _file == null) return;
    final key = normalize(path);
    if (key == _screen) return;
    _closeScreen();
    _screen = key;
    _since = DateTime.now();
    _bump('screens', key, views: 1);
  }

  /// Records one use of [name] (no amounts or text, only the name).
  static void event(String name) {
    if (!enabled || _file == null) return;
    _bump('events', name, views: 1);
  }

  /// "/accounts/12?tab=x&id=3" becomes "/accounts/:id?tab=x".
  static String normalize(String path) {
    final uri = Uri.tryParse(path);
    if (uri == null) return path;
    final segments = [
      for (final s in uri.pathSegments)
        RegExp(r'^\d+$').hasMatch(s) ? ':id' : s,
    ];
    final tab = uri.queryParameters['tab'] ?? uri.queryParameters['section'];
    return '/${segments.join('/')}${tab == null ? '' : '?tab=$tab'}';
  }

  static void _closeScreen() {
    final key = _screen, since = _since;
    if (key == null || since == null) return;
    final seconds = DateTime.now().difference(since).inSeconds;
    _since = DateTime.now();
    if (seconds > 0 && seconds < 3600) {
      _bump('screens', key, seconds: seconds);
    }
  }

  static void _bump(
    String group,
    String key, {
    int views = 0,
    int seconds = 0,
  }) {
    final now = DateTime.now();
    final day =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final today = (_days[day] ??= <String, dynamic>{}) as Map;
    final entries = (today[group] ??= <String, dynamic>{}) as Map;
    final entry = (entries[key] ??= <String, dynamic>{'count': 0}) as Map;
    entry['count'] = (entry['count'] as int? ?? 0) + views;
    if (seconds > 0) {
      entry['seconds'] = (entry['seconds'] as int? ?? 0) + seconds;
    }
    if (++_unsaved >= 20) unawaited(save());
  }

  /// Writes the file, keeping the last [keepDays] days.
  static Future<void> save() async {
    final file = _file;
    if (!enabled || file == null) return;
    _unsaved = 0;
    final days = _days.keys.toList()..sort();
    for (final old in days.take(
      days.length > keepDays ? days.length - keepDays : 0,
    )) {
      _days.remove(old);
    }
    try {
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(
        const JsonEncoder.withIndent(
          ' ',
        ).convert({'version': 1, 'days': _days}),
        flush: true,
      );
      await tmp.rename(file.path);
    } catch (e) {
      debugPrint('Usage log not saved: $e');
    }
  }

  @visibleForTesting
  static Map<String, dynamic> get days => _days;

  @visibleForTesting
  static void reset() {
    _lifecycle?.dispose();
    _lifecycle = null;
    _days = {};
    _file = null;
    _screen = null;
    _since = null;
    _unsaved = 0;
  }
}
