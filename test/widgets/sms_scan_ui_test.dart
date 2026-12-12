import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flourish/core/detection/parsed_payment.dart';
import 'package:flourish/core/detection/sms_inbox.dart';
import 'package:flourish/core/finance/financial_ledger_service.dart';
import 'package:flourish/core/finance/recurring_service.dart';
import 'package:flourish/core/services/preferences_service.dart';
import 'package:flourish/core/theme/app_theme.dart';
import 'package:flourish/data/database/database.dart';
import 'package:flourish/domain/finance/models.dart';
import 'package:flourish/l10n/l10n.dart';
import 'package:flourish/presentation/detection/catch_up_screen.dart';
import 'package:flourish/presentation/providers/database_provider.dart';
import 'package:flourish/presentation/subscriptions/subscriptions_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeSmsInbox implements SmsInbox {
  FakeSmsInbox(this.messages, {this.answer = SmsAccess.granted});
  final List<RawMessage> messages;
  final SmsAccess answer;
  bool allowed = false;
  DateTime? readSince;
  bool openedSettings = false;

  @override
  bool get supported => true;
  @override
  Future<bool> granted() async => allowed;
  @override
  Future<SmsAccess> request() async {
    allowed = answer == SmsAccess.granted;
    return answer;
  }

  @override
  Future<List<RawMessage>> read(DateTime since) async {
    readSince = since;
    return messages.where((m) => !m.receivedAt.isBefore(since)).toList();
  }

  @override
  Future<void> openAppSettings() async => openedSettings = true;
}

Widget app(Widget home, AppDatabase db, {SmsInbox? inbox}) => ProviderScope(
  overrides: [
    databaseProvider.overrideWithValue(db),
    if (inbox != null) smsInboxProvider.overrideWithValue(inbox),
  ],
  child: MaterialApp(
    theme: AppTheme.dark(),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: home,
  ),
);

void main() {
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({'default_currency': 'EGP'});
    await PreferencesService.init();
  });

  late AppDatabase db;
  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));

  Future<void> settle(WidgetTester tester, [int rounds = 10]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<T> drive<T>(WidgetTester tester, Future<T> work) async {
    var done = false;
    late T result;
    work.then((v) {
      result = v;
      done = true;
    });
    for (var i = 0; i < 400 && !done; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
    }
    return result;
  }

  void tall(WidgetTester tester) {
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  Future<int> bankWithCard() async {
    for (final a in await db.getAllAccounts()) {
      await (db.delete(db.accounts)..where((t) => t.id.equals(a.id))).go();
    }
    final bank = await db.insertAccount(
      AccountsCompanion.insert(
        name: 'CIB',
        type: 'bank',
        color: 0,
        icon: 'account_balance',
        currency: const Value('EGP'),
        balance: const Value(5000),
      ),
    );
    await db.savePaymentInstrument(
      PaymentInstrumentsCompanion.insert(
        accountId: bank,
        name: 'CIB',
        kind: 'debit_card',
        last4: const Value('1234'),
        issuer: const Value('cib'),
      ),
    );
    return bank;
  }

  RawMessage sms(String text, int daysAgo) => RawMessage(
    text: text,
    sender: 'CIB',
    receivedAt: DateTime.now().subtract(Duration(days: daysAgo)),
    source: 'android_sms',
  );

  testWidgets('a message scan over custom days adds the missing payment', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final bank = await bankWithCard();
      await FinancialLedgerService(db).recordCash(
        accountId: bank,
        amount: Amount('250'),
        type: 'expense',
        date: DateTime.now().subtract(const Duration(days: 3)),
      );
    });
    final inbox = FakeSmsInbox([
      sms('Card ending 1234 was charged EGP 99.00 at Seoudi', 40),
      sms('Card ending 1234 was charged EGP 250.00 at Talabat', 3),
      sms('Card ending 1234 was charged EGP 75.00 at Cilantro', 2),
    ]);
    tall(tester);
    await tester.pumpWidget(app(const CatchUpScreen(), db, inbox: inbox));
    await settle(tester);
    expect(find.text('Find missed payments'), findsOneWidget);
    await tester.tap(find.text('Custom'));
    await settle(tester, 3);
    await tester.enterText(
      find.widgetWithText(TextField, 'Number of days (1–365)'),
      '10',
    );
    await tester.tap(find.text('Scan messages'));
    await settle(tester, 14);

    // Asked for access, then read only the last 10 days.
    expect(inbox.allowed, isTrue);
    final today = DateTime.now();
    expect(inbox.readSince, DateTime(today.year, today.month, today.day - 10));
    expect(find.text('1 payment is not in Flourish'), findsOneWidget);
    expect(find.text('Cilantro'), findsOneWidget);
    expect(find.text('1 already in Flourish'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await settle(tester, 14);
    final rows = await drive(tester, db.getAllTransactions());
    expect(rows.where((t) => t.amount == 75), hasLength(1));
    expect(rows.where((t) => t.amount == 250), hasLength(1));

    // Scanning again offers nothing new and adds nothing twice.
    await tester.tap(find.text('Scan messages'));
    await settle(tester, 14);
    expect(find.text('1 payment is not in Flourish'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await drive(tester, db.close());
  });

  testWidgets('blocked access points to app settings', (tester) async {
    final inbox = FakeSmsInbox(const [], answer: SmsAccess.blocked);
    tall(tester);
    await tester.pumpWidget(app(const CatchUpScreen(), db, inbox: inbox));
    await settle(tester);
    await tester.tap(find.text('Scan messages'));
    await settle(tester);
    expect(find.textContaining('Message access is turned off'), findsOneWidget);
    await tester.tap(find.text('Open settings'));
    expect(inbox.openedSettings, isTrue);
    await tester.pumpWidget(const SizedBox());
    await drive(tester, db.close());
  });

  testWidgets('subscriptions can be tracked from the finder', (tester) async {
    await tester.runAsync(() async {
      final bank = await bankWithCard();
      final ledger = FinancialLedgerService(db);
      final fun = (await db.getAllCategories())
          .firstWhere((c) => c.name == 'Entertainment')
          .id;
      final now = DateTime.now();
      for (var m = 5; m >= 1; m--) {
        await ledger.recordCash(
          accountId: bank,
          amount: Amount('240'),
          type: 'expense',
          categoryId: fun,
          merchant: 'Netflix',
          date: DateTime(now.year, now.month - m, 2),
        );
      }
    });
    tall(tester);
    await tester.pumpWidget(app(const SubscriptionsScreen(), db));
    await settle(tester, 14);
    expect(find.text('Netflix'), findsOneWidget);
    expect(find.text('1 subscription found in your spending'), findsOneWidget);
    expect(find.textContaining('a month'), findsOneWidget);
    await tester.tap(find.text('Track as recurring'));
    await settle(tester, 14);
    final rules = await drive(tester, db.getActiveRecurringTransactions());
    expect(rules.single.note, 'Netflix');
    expect(find.text('No subscriptions found'), findsOneWidget);
    expect(RecurringService.frequencies, contains(rules.single.frequency));
    await tester.pumpWidget(const SizedBox());
    await drive(tester, db.close());
  });
}
