import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flourish/core/finance/account_ownership.dart';
import 'package:flourish/core/finance/financial_ledger_service.dart';
import 'package:flourish/core/finance/monthly_summary_service.dart';
import 'package:flourish/core/finance/valuation_service.dart';
import 'package:flourish/data/database/database.dart';
import 'package:flourish/data/finance/finance_store.dart';
import 'package:flourish/domain/finance/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late FinancialLedgerService ledger;
  late FinanceStore store;
  late int mine, work;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    ledger = FinancialLedgerService(db);
    store = ledger.store;
    for (final a in await db.getAllAccounts()) {
      await (db.delete(db.accounts)..where((t) => t.id.equals(a.id))).go();
    }
    Future<int> account(String name, double balance) => db.insertAccount(
      AccountsCompanion.insert(
        name: name,
        type: 'bank',
        color: 0,
        icon: 'account_balance',
        currency: const Value('EGP'),
        balance: Value(balance),
      ),
    );
    mine = await account('CIB', 1000);
    work = await account('Work card', 0);
    await store.put(
      'accountDetails',
      '$work',
      AccountDetails(work, othersMoney: true).toJson(),
    );
  });
  tearDown(() => db.close());

  Future<int> spend(int account, String amount, {String type = 'expense'}) =>
      ledger.recordCash(
        accountId: account,
        amount: Amount(amount),
        type: type,
        date: DateTime.now(),
      );

  test('spending and income in it stay out of your month', () async {
    await spend(work, '300');
    await spend(work, '200', type: 'income');
    await spend(mine, '50');
    final (income, expense, missing) = await MonthlySummaryService(
      store,
      ValuationService(store),
    ).calculate(await db.getAllTransactions(), 'EGP');
    expect(income, Amount.zero);
    expect(expense, Amount('50'));
    expect(missing, 0);
  });

  test('its balance is not yours; only what is owed counts', () async {
    await ledger.transfer(
      fromAccountId: mine,
      toAccountId: work,
      amount: Amount('500'),
    );
    await ledger.transfer(
      fromAccountId: work,
      toAccountId: mine,
      amount: Amount('100'),
    );
    await spend(work, '300');
    expect(await AccountOwnership.owed(store, work), Amount('400'));
    final summary = await ValuationService(store).summary('EGP');
    // Yours: 1000 - 500 + 100 in CIB, plus the 400 they owe you.
    expect(summary.netWorth, Amount('1000'));
    expect(
      summary.items.map((i) => i.id),
      containsAll(['account:$mine', 'owed:$work']),
    );
    expect(summary.items.map((i) => i.id), isNot(contains('account:$work')));
  });

  test('taking out more than you put in is a debt', () async {
    await store.put(
      'accountDetails',
      '$work',
      AccountDetails(work, othersMoney: true).toJson(),
    );
    await spend(work, '1000', type: 'income');
    await ledger.transfer(
      fromAccountId: work,
      toAccountId: mine,
      amount: Amount('250'),
    );
    expect(await AccountOwnership.owed(store, work), Amount('-250'));
    final summary = await ValuationService(store).summary('EGP');
    expect(summary.netWorth, Amount('1000'));
    expect(
      summary.items.firstWhere((i) => i.id == 'owed:$work').liability,
      isTrue,
    );
  });

  test('the setting survives saving other details', () {
    final details = AccountDetails.fromJson(
      AccountDetails(work, othersMoney: true, archived: true).toJson(),
    );
    expect(details.othersMoney, isTrue);
    final unarchived = details.copyWith(archived: false);
    expect(unarchived.othersMoney, isTrue);
    expect(AccountDetails.fromJson({'accountId': 1}).othersMoney, isFalse);
  });

  test("a card used by someone else keeps its spending out", () async {
    final card = await db.savePaymentInstrument(
      PaymentInstrumentsCompanion.insert(
        accountId: mine,
        name: 'Supplementary',
        kind: 'debit_card',
        terms: const Value('{"owner":"others"}'),
      ),
    );
    await ledger.recordCash(
      accountId: mine,
      amount: Amount('120'),
      type: 'expense',
      date: DateTime.now(),
      instrumentId: card,
    );
    await spend(mine, '30');
    final (_, expense, _) = await MonthlySummaryService(
      store,
      ValuationService(store),
    ).calculate(await db.getAllTransactions(), 'EGP');
    expect(expense, Amount('30'));
    expect((await AccountOwnership.load(store)).instruments, {card});
  });
}
