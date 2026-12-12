import 'package:drift/drift.dart' show Value;

import '../../data/database/database.dart';
import '../../data/finance/finance_store.dart';
import '../../domain/finance/models.dart';
import 'account_ownership.dart';
import 'recurring_service.dart';

/// A charge that repeats on a schedule and is not tracked as a recurring
/// entry yet: a streaming plan, a gym, a phone line.
class SubscriptionCandidate {
  const SubscriptionCandidate({
    required this.key,
    required this.name,
    required this.frequency,
    required this.amount,
    required this.currency,
    required this.accountId,
    required this.categoryId,
    required this.instrumentId,
    required this.last,
    required this.next,
    required this.transactionIds,
    required this.priceChanged,
  });

  /// Stable id for the merchant, account currency and schedule.
  final String key;

  /// The merchant (or note) as last written.
  final String name;

  /// weekly, monthly or yearly, as recurring rules use them.
  final String frequency;

  /// The latest charge, in [currency].
  final Amount amount;
  final String currency;
  final int accountId, categoryId;
  final int? instrumentId;
  final DateTime last, next;
  final List<int> transactionIds;

  /// The latest charge differs from the usual one (a price rise).
  final bool priceChanged;

  int get count => transactionIds.length;

  /// What it costs per month, in [currency].
  Amount get monthly => switch (frequency) {
    'weekly' => amount * Amount('52') / Amount('12'),
    'yearly' => amount / Amount('12'),
    _ => amount,
  };
}

/// Finds subscriptions in the ledger: expenses at the same merchant, in the
/// same account currency, at a steady weekly, monthly or yearly rhythm and
/// a steady price, still being charged.
class SubscriptionFinder {
  SubscriptionFinder(this.recurring);
  final RecurringService recurring;
  AppDatabase get db => recurring.db;
  FinanceStore get store => recurring.store;

  static const _dismissed = 'subscriptionDismissed';

  /// Day ranges between charges for each schedule, and the fewest charges
  /// that make it believable.
  static const _cadences = [
    ('weekly', 5, 9, 4, 7),
    ('monthly', 25, 36, 3, 30),
    ('yearly', 345, 385, 2, 365),
  ];

  /// "NETFLIX.COM", "Netflix " and "netflix inc" are one merchant.
  static String normalize(String name) {
    var s = name.toLowerCase().trim();
    s = s.replaceAll(RegExp(r'^www\.'), '');
    s = s.replaceAll(RegExp(r'\.(com|net|org|io|co|eg)\b'), ' ');
    s = s.replaceAll(RegExp(r'\b(inc|llc|ltd|co|egypt|eg)\b'), ' ');
    return s.replaceAll(RegExp(r'[^a-z؀-ۿ]+'), '');
  }

  Future<List<SubscriptionCandidate>> find({DateTime? now}) async {
    final clock = now ?? DateTime.now();
    final since = clock.subtract(const Duration(days: 800));
    final rows = (await db.getAllTransactions())
        .where(
          (t) =>
              t.type == 'expense' &&
              t.linkedTransactionId == null &&
              !t.transactionDate.isBefore(since) &&
              !t.transactionDate.isAfter(clock),
        )
        .toList();
    final details = await store.transactionDetailsFor(rows.map((t) => t.id));
    final accounts = {for (final a in await db.getAllAccounts()) a.id: a};
    // Charges on someone else's card are not the person's subscriptions.
    final others = await AccountOwnership.load(store);
    final groups = <String, List<(Transaction, Amount)>>{};
    for (final t in rows) {
      if (others.covers(t.accountId, t.paymentInstrumentId)) continue;
      final d = details[t.id];
      // Fees, card interest and contract payments are not subscriptions.
      if (d != null && (d['kind'] ?? 'cash') != 'cash') continue;
      final label = (t.merchant?.trim().isNotEmpty ?? false)
          ? t.merchant!
          : (t.note ?? '');
      final name = normalize(label);
      final currency = accounts[t.accountId]?.currency;
      if (name.length < 3 || currency == null) continue;
      final amount = d?['amount'] != null
          ? amountOf(d!['amount'])
          : Amount.fromNum(t.amount);
      (groups['$name|$currency'] ??= []).add((t, amount));
    }
    final dismissed = {
      for (final r in await store.list(_dismissed)) r['key'] as String,
    };
    final rules = (await db.getActiveRecurringTransactions())
        .where((r) => r.type == 'expense')
        .toList();
    final out = <SubscriptionCandidate>[];
    for (final MapEntry(key: group, value: charges) in groups.entries) {
      charges.sort(
        (a, b) => a.$1.transactionDate.compareTo(b.$1.transactionDate),
      );
      final found = _cadence(charges, clock);
      if (found == null) continue;
      final (frequency, used) = found;
      final key = '$group|$frequency';
      if (dismissed.contains(key)) continue;
      final (latest, price) = used.last;
      // Already entered by a recurring rule, or one covers it.
      if (latest.source == 'recurring') continue;
      if (rules.any(
        (r) =>
            r.accountId == latest.accountId &&
            r.frequency == frequency &&
            _near(Amount.fromNum(r.amount), price, 0.15) &&
            (r.categoryId == latest.categoryId ||
                normalize(r.note ?? '') == group.split('|').first),
      )) {
        continue;
      }
      final usual = _median([for (final c in used) c.$2]);
      out.add(
        SubscriptionCandidate(
          key: key,
          name: (latest.merchant?.trim().isNotEmpty ?? false)
              ? latest.merchant!.trim()
              : latest.note!.trim(),
          frequency: frequency,
          amount: price,
          currency: accounts[latest.accountId]!.currency,
          accountId: latest.accountId,
          categoryId: latest.categoryId,
          instrumentId: latest.paymentInstrumentId,
          last: latest.transactionDate,
          next: RecurringService.nextAfter(
            latest.transactionDate,
            frequency,
            clock,
            latest.transactionDate,
          ),
          transactionIds: [for (final c in used) c.$1.id],
          priceChanged: !_near(price, usual, 0.01),
        ),
      );
    }
    out.sort((a, b) => b.monthly.compareTo(a.monthly));
    return out;
  }

  /// The schedule the charges keep, with the charges that follow it, or
  /// null when they are irregular, too few, unsteady in price or stopped.
  static (String, List<(Transaction, Amount)>)? _cadence(
    List<(Transaction, Amount)> charges,
    DateTime now,
  ) {
    for (final (frequency, low, high, fewest, period) in _cadences) {
      // Walk back from the latest charge, keeping each earlier one that
      // sits one period before the last kept.
      final kept = [charges.last];
      for (var i = charges.length - 2; i >= 0; i--) {
        final gap = kept.last.$1.transactionDate
            .difference(charges[i].$1.transactionDate)
            .inDays;
        if (gap < low) continue;
        if (gap > high) break;
        kept.add(charges[i]);
      }
      if (kept.length < fewest) continue;
      final since = now.difference(kept.first.$1.transactionDate).inDays;
      // Missed more than half a period: probably cancelled.
      if (since > period * 1.5 + 3) continue;
      final amounts = [for (final c in kept) c.$2];
      final median = _median(amounts);
      final steady = amounts.where((a) => _near(a, median, 0.2)).length;
      if (steady < amounts.length * 0.75) continue;
      return (frequency, kept.reversed.toList());
    }
    return null;
  }

  static Amount _median(List<Amount> values) {
    final sorted = [...values]..sort();
    return sorted[sorted.length ~/ 2];
  }

  static bool _near(Amount a, Amount b, double share) {
    if (b == Amount.zero) return a == Amount.zero;
    return ((a - b).abs.toDouble() / b.toDouble()) <= share;
  }

  /// Hides a candidate the person says is not a subscription.
  Future<void> dismiss(String key) => store.put(_dismissed, key, {
    'key': key,
    'date': DateTime.now().toIso8601String(),
  });

  /// Tracks it as a recurring expense from its next charge on.
  Future<int> track(SubscriptionCandidate s) => recurring.create(
    RecurringTransactionsCompanion.insert(
      accountId: s.accountId,
      categoryId: s.categoryId,
      amount: s.amount.toDouble(),
      type: 'expense',
      note: Value(s.name),
      frequency: s.frequency,
      nextDate: s.next,
      paymentInstrumentId: Value(s.instrumentId),
    ),
  );
}
