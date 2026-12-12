import 'package:flutter_test/flutter_test.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flourish/core/finance/financial_ledger_service.dart';
import 'package:flourish/core/finance/recurring_service.dart';
import 'package:flourish/core/finance/subscription_finder.dart';
import 'package:flourish/data/database/database.dart';
import 'package:flourish/domain/finance/models.dart';

void main() {
  late AppDatabase db;
  late FinancialLedgerService ledger;
  late SubscriptionFinder finder;
  final now = DateTime(2026, 12, 12);
  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    ledger = FinancialLedgerService(db);
    finder = SubscriptionFinder(RecurringService(ledger));
  });
  tearDown(() => db.close());

  Future<int> account() => db.insertAccount(
    AccountsCompanion.insert(
      name: 'Card',
      type: 'bank',
      color: 0,
      icon: 'account_balance',
      currency: const Value('EGP'),
      balance: const Value(100000),
    ),
  );
  Future<int> category(String name) async =>
      (await db.getAllCategories()).firstWhere((c) => c.name == name).id;
  Future<void> pay(
    int accountId,
    String merchant,
    String amount,
    DateTime date, {
    String categoryName = 'Entertainment',
  }) async => ledger.recordCash(
    accountId: accountId,
    amount: Amount(amount),
    type: 'expense',
    categoryId: await category(categoryName),
    merchant: merchant,
    date: date,
  );

  test('finds a monthly plan and ignores irregular shopping', () async {
    final card = await account();
    for (var m = 7; m <= 12; m++) {
      // The merchant is written a little differently each month.
      await pay(
        card,
        m.isEven ? 'NETFLIX.COM' : 'Netflix ',
        '240',
        DateTime(2026, m, 3),
      );
    }
    for (final (day, amount) in [(2, '850'), (9, '120'), (25, '1400')]) {
      await pay(
        card,
        'Carrefour',
        amount,
        DateTime(2026, 11, day),
        categoryName: 'Food & Drinks',
      );
    }
    final found = await finder.find(now: now);
    expect(found.map((s) => s.name), ['NETFLIX.COM']);
    final netflix = found.single;
    expect(netflix.frequency, 'monthly');
    expect(netflix.amount, Amount('240'));
    expect(netflix.count, 6);
    expect(netflix.next, DateTime(2027, 1, 3));
    expect(netflix.priceChanged, isFalse);
  });

  test('flags a price rise and leaves out cancelled plans', () async {
    final card = await account();
    for (var m = 6; m <= 12; m++) {
      await pay(card, 'Spotify', m == 12 ? '120' : '100', DateTime(2026, m, 8));
    }
    // A gym paid until June, then stopped.
    for (var m = 2; m <= 6; m++) {
      await pay(card, 'Gold Gym', '900', DateTime(2026, m, 1));
    }
    final found = await finder.find(now: now);
    expect(found.map((s) => s.name), ['Spotify']);
    expect(found.single.priceChanged, isTrue);
    expect(found.single.amount, Amount('120'));
  });

  test('finds weekly and yearly rhythms', () async {
    final card = await account();
    for (var w = 0; w < 6; w++) {
      await pay(card, 'Padel Club', '300', DateTime(2026, 11, 4 + w * 7));
    }
    await pay(card, 'iCloud', '1200', DateTime(2025, 12, 1));
    await pay(card, 'iCloud', '1200', DateTime(2026, 12, 1));
    final found = {
      for (final s in await finder.find(now: now)) s.name: s.frequency,
    };
    expect(found, {'Padel Club': 'weekly', 'iCloud': 'yearly'});
  });

  test('tracking makes a recurring rule; dismissing hides it', () async {
    final card = await account();
    for (var m = 8; m <= 11; m++) {
      await pay(card, 'Vodafone', '350', DateTime(2026, m, 15));
    }
    for (var m = 8; m <= 11; m++) {
      await pay(card, 'Shahid', '99', DateTime(2026, m, 20));
    }
    final found = await finder.find(now: now);
    expect(found.map((s) => s.name), ['Vodafone', 'Shahid']);
    await finder.track(found.first);
    final rule = (await db.getActiveRecurringTransactions()).single;
    expect(rule.frequency, 'monthly');
    expect(rule.amount, 350);
    expect(rule.note, 'Vodafone');
    expect(found.first.next, DateTime(2026, 12, 15));
    await finder.dismiss(found.last.key);
    expect(await finder.find(now: now), isEmpty);
    // A monthly cost for the summary.
    expect(found.first.monthly, Amount('350'));
  });
}
