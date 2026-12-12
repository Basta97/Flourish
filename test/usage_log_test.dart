import 'dart:convert';
import 'dart:io';

import 'package:flourish/core/services/usage_log.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('screens are counted without ids or other query values', () {
    expect(UsageLog.normalize('/accounts/12'), '/accounts/:id');
    expect(
      UsageLog.normalize('/insights?tab=budgets'),
      '/insights?tab=budgets',
    );
    expect(UsageLog.normalize('/settings?section=data'), '/settings?tab=data');
    expect(UsageLog.normalize('/templates?id=7'), '/templates');
  });

  test('builds without the flag record nothing', () async {
    if (UsageLog.enabled) return;
    await UsageLog.start(
      router: ChangeNotifier(),
      location: () => '/dashboard',
    );
    UsageLog.screen('/accounts');
    UsageLog.event('transaction_add_expense');
    expect(UsageLog.days, isEmpty);
  });

  // Runs with --dart-define=FLOURISH_USAGE_LOG=true.
  testWidgets('the owner build counts screens and actions to a file', (
    tester,
  ) async {
    if (!UsageLog.enabled) return;
    final dir = Directory.systemTemp.createTempSync('usage');
    final router = ValueNotifier('/dashboard');
    await tester.runAsync(
      () => UsageLog.start(
        router: router,
        location: () => router.value,
        directory: dir,
      ),
    );
    router.value = '/accounts/3';
    router.value = '/accounts/4';
    router.value = '/dashboard';
    UsageLog.event('transaction_add_expense');
    await tester.runAsync(UsageLog.save);
    final day = UsageLog.days.values.single as Map;
    expect(day['screens']['/dashboard']['count'], 2);
    expect(day['screens']['/accounts/:id']['count'], 1);
    expect(day['events']['transaction_add_expense']['count'], 1);
    final file = File('${dir.path}/${UsageLog.fileName}');
    expect(jsonDecode(file.readAsStringSync())['version'], 1);
    UsageLog.reset();
    dir.deleteSync(recursive: true);
  });
}
