import 'package:flutter_test/flutter_test.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flourish/core/finance/financial_ledger_service.dart';
import 'package:flourish/core/finance/spending_analytics_service.dart';
import 'package:flourish/core/finance/transaction_splits.dart';
import 'package:flourish/core/finance/valuation_service.dart';
import 'package:flourish/data/database/database.dart';
import 'package:flourish/domain/finance/models.dart';

void main() {
  late AppDatabase db;
  late FinancialLedgerService ledger;
  late SpendingAnalyticsService analytics;
  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    ledger = FinancialLedgerService(db);
    analytics = SpendingAnalyticsService(
      ledger.store,
      ValuationService(ledger.store),
    );
  });
  tearDown(() => db.close());

  Future<int> account({String currency = 'EGP'}) => db.insertAccount(
    AccountsCompanion.insert(
      name: 'Bank $currency',
      type: 'bank',
      color: 0,
      icon: 'account_balance',
      currency: Value(currency),
      balance: const Value(10000),
    ),
  );
  Future<int> category(String name) async =>
      (await db.getAllCategories()).firstWhere((c) => c.name == name).id;
  Future<int> spend(int accountId, String amount, String categoryName) async =>
      ledger.recordCash(
        accountId: accountId,
        amount: Amount(amount),
        type: 'expense',
        categoryId: await category(categoryName),
        date: DateTime(2026, 10, 5),
      );
  Future<SpendingPeriod> october() async => analytics.period(
    await db.getAllTransactions(),
    DateTime(2026, 10),
    'EGP',
    now: DateTime(2026, 11, 1),
  );
  Amount spentOn(SpendingPeriod p, int category) =>
      p.categories
          .where((c) => c.category?.id == category)
          .firstOrNull
          ?.amount ??
      Amount.zero;

  test('a split shares the main category with the other parts', () async {
    final bank = await account();
    final food = await category('Food & Drinks'),
        shopping = await category('Shopping');
    final id = await spend(bank, '1000', 'Food & Drinks');
    await ledger.setSplits(id, Amount('1000'), [
      (category: shopping, amount: Amount('350')),
    ]);
    final parts = TransactionSplits.of(
      await ledger.store.transactionDetails(id),
    )!;
    expect(parts.map((p) => (p.category, '${p.amount}')), [
      (food, '650'),
      (shopping, '350'),
    ]);
    final p = await october();
    expect(p.spending, Amount('1000'));
    expect(spentOn(p, food), Amount('650'));
    expect(spentOn(p, shopping), Amount('350'));
    // The balance moved once, by the whole amount.
    expect(await ledger.store.balance(bank), Amount('9000'));

    // Removing the split files it all under the main category again.
    await ledger.setSplits(id, Amount('1000'), const []);
    final whole = await october();
    expect(spentOn(whole, food), Amount('1000'));
    expect(spentOn(whole, shopping), Amount.zero);
  });

  test('parts must leave the main category a positive rest', () async {
    final bank = await account();
    final shopping = await category('Shopping'),
        transport = await category('Transport');
    final id = await spend(bank, '100', 'Food & Drinks');
    expect(
      () => ledger.setSplits(id, Amount('100'), [
        (category: shopping, amount: Amount('60')),
        (category: transport, amount: Amount('40')),
      ]),
      throwsArgumentError,
    );
    expect(
      () => ledger.setSplits(id, Amount('100'), [
        (category: shopping, amount: Amount('10')),
        (category: shopping, amount: Amount('10')),
      ]),
      throwsArgumentError,
    );
    final salary = await category('Salary');
    expect(
      () => ledger.setSplits(id, Amount('100'), [
        (category: salary, amount: Amount('10')),
      ]),
      throwsArgumentError,
    );
  });

  test('only plain expenses can be split', () async {
    final bank = await account(), savings = await account(currency: 'EGP');
    final shopping = await category('Shopping');
    final income = await ledger.recordCash(
      accountId: bank,
      amount: Amount('500'),
      type: 'income',
      categoryId: await category('Salary'),
    );
    await expectLater(
      ledger.setSplits(income, Amount('500'), [
        (category: shopping, amount: Amount('100')),
      ]),
      throwsStateError,
    );
    await ledger.transfer(
      fromAccountId: bank,
      toAccountId: savings,
      amount: Amount('200'),
    );
    final out = (await db.getAllTransactions())
        .firstWhere((t) => t.linkedTransactionId != null)
        .id;
    await expectLater(
      ledger.setSplits(out, Amount('200'), [
        (category: shopping, amount: Amount('100')),
      ]),
      throwsStateError,
    );
  });

  test('foreign split entries share their converted value', () async {
    final usd = await account(currency: 'USD');
    await ledger.store.put(
      'fx',
      'USD/EGP',
      MarketObservation(
        key: 'USD/EGP',
        currency: 'EGP',
        source: 'Test',
        value: Amount('50'),
        effectiveAt: DateTime(2026, 10, 1),
        retrievedAt: DateTime(2026, 10, 1),
        manual: true,
      ).toJson(),
    );
    final food = await category('Food & Drinks'),
        shopping = await category('Shopping');
    final id = await spend(usd, '30', 'Food & Drinks');
    await ledger.setSplits(id, Amount('30'), [
      (category: shopping, amount: Amount('10')),
    ]);
    final p = await october();
    expect(p.spending, Amount('1500'));
    expect(spentOn(p, food), Amount('1000'));
    expect(spentOn(p, shopping), Amount('500'));
  });

  test('a budget counts only the split parts it covers', () async {
    final bank = await account();
    final shopping = await category('Shopping');
    final budget = await db.insertBudget(
      BudgetsCompanion.insert(
        categoryId: shopping,
        amount: 500,
        period: 'monthly',
        startDate: DateTime(2026, 10, 1),
      ),
    );
    await ledger.store.put('budgetCurrencies', '$budget', {'currency': 'EGP'});
    final id = await spend(bank, '1000', 'Food & Drinks');
    await ledger.setSplits(id, Amount('1000'), [
      (category: shopping, amount: Amount('200')),
    ]);
    final p = await october();
    expect(p.budgetSpent, Amount('200'));
  });

  test('shares add up exactly when they do not divide evenly', () {
    final t = Transaction(
      id: 1,
      accountId: 1,
      categoryId: 1,
      amount: 100,
      type: 'expense',
      transactionDate: DateTime(2026, 10, 5),
      createdAt: DateTime(2026, 10, 5),
    );
    final details = {
      TransactionSplits.key: TransactionSplits.encode([
        (category: 1, amount: Amount('1')),
        (category: 2, amount: Amount('1')),
        (category: 3, amount: Amount('1')),
      ]),
    };
    final shares = TransactionSplits.allocate(t, details, Amount('100'));
    expect(shares.map((s) => s.$1), [1, 2, 3]);
    expect(shares.fold(Amount.zero, (a, s) => a + s.$2), Amount('100'));
    // A broken split is ignored rather than miscounted.
    expect(TransactionSplits.allocate(t, {'splits': 'x'}, Amount('100')), [
      (1, Amount('100')),
    ]);
  });

  test('deleting a category moves its parts to the fallback', () async {
    final bank = await account();
    final shopping = await category('Shopping');
    final mine = await db.insertCategory(
      CategoriesCompanion.insert(
        name: 'Gifts',
        type: 'expense',
        color: 0,
        icon: 'card_giftcard',
      ),
    );
    final id = await spend(bank, '300', 'Shopping');
    await ledger.setSplits(id, Amount('300'), [
      (category: mine, amount: Amount('100')),
    ]);
    await db.deleteCategoryAndReassignTransactions(mine);
    final fallback = (await db.fallbackCategoryFor('expense')).id;
    final parts = TransactionSplits.of(
      await ledger.store.transactionDetails(id),
    )!;
    expect(parts.map((p) => p.category), [shopping, fallback]);
  });
}
