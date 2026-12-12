import '../../data/database/database.dart' show PaymentInstrumentText;
import '../../data/finance/finance_store.dart';
import '../../domain/finance/models.dart';

/// Accounts that hold someone else's money: a work card, family money in
/// your keeping, cash held for a friend. Their balance is not yours, and
/// what is spent from or paid into them is not your spending or income.
/// Money moved between them and your own accounts is a debt: what you put
/// in is owed to you, what you took out you owe.
/// Everything holding someone else's money: whole accounts, and cards on
/// your account used by someone else (a family member's supplementary
/// card).
class OthersMoney {
  const OthersMoney(this.accounts, this.instruments);
  static const none = OthersMoney({}, {});
  final Set<int> accounts, instruments;

  bool get isEmpty => accounts.isEmpty && instruments.isEmpty;

  /// Whether [accountId] or [instrumentId] is someone else's.
  bool covers(int accountId, int? instrumentId) =>
      accounts.contains(accountId) ||
      (instrumentId != null && instruments.contains(instrumentId));
}

abstract final class AccountOwnership {
  /// Key in a payment card's terms that marks it as someone else's.
  static const ownerKey = 'owner';

  /// Accounts and cards marked as someone else's money.
  static Future<OthersMoney> load(FinanceStore store) async {
    final cards = await store.db.select(store.db.paymentInstruments).get();
    return OthersMoney(await others(store), {
      for (final c in cards)
        if (c.termsJson?[ownerKey] == 'others') c.id,
    });
  }

  /// Ids of the accounts marked as someone else's money.
  static Future<Set<int>> others(FinanceStore store) async => {
    for (final j in await store.list('accountDetails'))
      if (AccountDetails.fromJson(j).othersMoney) j['accountId'] as int,
  };

  /// What the owner of [accountId] owes you, in the account's currency:
  /// transfers in from your own accounts minus transfers out to them.
  /// Negative when you owe them.
  static Future<Amount> owed(
    FinanceStore store,
    int accountId, {
    Set<int>? others,
  }) async {
    others ??= await AccountOwnership.others(store);
    final db = store.db;
    final rows = [
      for (final t in await db.getTransactionsByAccount(accountId))
        if (t.linkedTransactionId != null) t,
    ];
    if (rows.isEmpty) return Amount.zero;
    final linked = {
      for (final t
          in await (db.select(db.transactions)..where(
                (t) => t.id.isIn(rows.map((r) => r.linkedTransactionId!)),
              ))
              .get())
        t.id: t,
    };
    final details = await store.transactionDetailsFor(rows.map((t) => t.id));
    var total = Amount.zero;
    for (final t in rows) {
      final other = linked[t.linkedTransactionId];
      // Between two accounts of other people: not your money either way.
      if (other == null || others.contains(other.accountId)) continue;
      final amount = details[t.id]?['amount'] == null
          ? Amount.fromNum(t.amount)
          : amountOf(details[t.id]!['amount']);
      total = t.type == 'income' ? total + amount : total - amount;
    }
    return total;
  }

  /// [owed] for every account in [others].
  static Future<Map<int, Amount>> owedAll(
    FinanceStore store, {
    Set<int>? others,
  }) async {
    others ??= await AccountOwnership.others(store);
    return {for (final id in others) id: await owed(store, id, others: others)};
  }
}
