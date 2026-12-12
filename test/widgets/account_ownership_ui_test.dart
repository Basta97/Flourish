import 'package:drift/native.dart';
import 'package:flourish/core/services/preferences_service.dart';
import 'package:flourish/data/database/database.dart';
import 'package:flourish/data/finance/finance_store.dart';
import 'package:flourish/domain/finance/models.dart';
import 'package:flourish/presentation/accounts/account_detail_screen.dart';
import 'package:flourish/presentation/accounts/accounts_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sms_scan_ui_test.dart' show app;

void main() {
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({'default_currency': 'EGP'});
    await PreferencesService.init();
  });

  Future<void> settle(WidgetTester tester, [int rounds = 12]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('an account added as someone else\'s money says so', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    tester.view.physicalSize = const Size(1179, 4200);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(const Scaffold(body: AddAccountSheet()), db));
    await settle(tester);
    await tester.enterText(
      find.widgetWithText(TextField, 'Account name'),
      'Work card',
    );
    final toggle = find.byType(Switch);
    await tester.ensureVisible(toggle);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(toggle);
    await tester.pump();
    final submit = find.text('Add Account').last;
    await tester.ensureVisible(submit);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(submit);
    await settle(tester);

    late Account work;
    late AccountDetails details;
    await tester.runAsync(() async {
      work = (await db.getAllAccounts()).firstWhere(
        (a) => a.name == 'Work card',
      );
      details = AccountDetails.fromJson(
        (await FinanceStore(db).get('accountDetails', '${work.id}'))!,
      );
    });
    expect(details.othersMoney, isTrue);

    // Saving closed the sheet; start a fresh tree for the account page.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app(AccountDetailScreen(accountId: work.id), db));
    await settle(tester, 30);
    expect(find.text('Not yours'), findsOneWidget);
    expect(find.text('Nothing owed either way'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    var closed = false;
    db.close().then((_) => closed = true);
    for (var i = 0; i < 200 && !closed; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
    }
  });
}
