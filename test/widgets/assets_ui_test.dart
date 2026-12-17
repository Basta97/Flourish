import 'package:drift/native.dart';
import 'package:flourish/core/services/preferences_service.dart';
import 'package:flourish/core/theme/app_theme.dart';
import 'package:flourish/data/database/database.dart';
import 'package:flourish/l10n/l10n.dart';
import 'package:flourish/presentation/assets/assets_screen.dart';
import 'package:flourish/presentation/providers/database_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({'default_currency': 'EGP'});
    await PreferencesService.init();
  });

  /// Alternates real time (for the database) and fake time (for widgets).
  Future<void> settle(WidgetTester tester, {int rounds = 8}) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 250));
    }
  }

  Future<void> finish(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox());
    var done = false;
    db.close().whenComplete(() => done = true);
    for (var i = 0; i < 400 && !done; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
    }
  }

  testWidgets('an asset added through the form shows in the total', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1206, 2622);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: AppTheme.dark(),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const AssetsScreen(),
        ),
      ),
    );
    await settle(tester);
    expect(find.text('TOTAL ASSETS'), findsOneWidget);
    expect(find.text('What do you own?'), findsOneWidget);
    expect(find.text('Track your cash'), findsOneWidget);

    // Start from the empty state's "Other" chip: a name and a value.
    await tester.tap(find.widgetWithText(ActionChip, 'Other'));
    await settle(tester);
    expect(find.text('Add asset'), findsWidgets);
    await tester.enterText(find.widgetWithText(TextField, 'Asset name'), 'Car');
    await tester.enterText(find.widgetWithText(TextField, 'Value'), '250000');
    await tester.tap(find.text('Save'));
    await settle(tester, rounds: 12);

    expect(find.text('Car'), findsOneWidget);
    expect(find.textContaining('250,000'), findsWidgets);
    expect(find.text('What do you own?'), findsNothing);
    expect(tester.takeException(), isNull);
    await finish(tester, db);
  });
}
