import '../../data/database/database.dart';
import '../../data/finance/finance_store.dart';
import '../../domain/finance/models.dart';

/// One category's part of a split expense, in the entry's own currency.
typedef SplitPart = ({int category, Amount amount});

/// An expense shared across several categories ("groceries and household
/// on one receipt"). The parts live in the entry's details under [key]; the
/// entry's own category is the main one, which keeps whatever the other
/// parts leave over.
///
/// Reports share the entry's value across the parts in proportion to their
/// amounts, so a part always keeps its share even when the total later
/// differs from what was split (a card fee carved out of the charge).
class TransactionSplits {
  TransactionSplits._();

  static const key = 'splits';

  /// The parts of a split entry, or null when it is not split.
  static List<SplitPart>? of(Json? details) {
    final raw = details?[key];
    if (raw is! List || raw.length < 2) return null;
    final parts = <SplitPart>[];
    for (final p in raw) {
      if (p is! Map) return null;
      final category = p['category'], amount = p['amount'];
      if (category is! int || amount == null) return null;
      final Amount value;
      try {
        value = Amount('$amount');
      } on FormatException {
        return null;
      }
      if (value <= Amount.zero) return null;
      parts.add((category: category, amount: value));
    }
    return parts;
  }

  /// The categories a split entry is filed under, or just its own.
  static Iterable<int> categoriesOf(Transaction t, Json? details) =>
      of(details)?.map((p) => p.category) ?? [t.categoryId];

  /// Shares [value] (the entry valued in some currency) across its parts.
  /// The last part takes the rounding remainder, so the shares add up to
  /// [value] exactly. An entry that is not split keeps it whole.
  static List<(int, Amount)> allocate(
    Transaction t,
    Json? details,
    Amount value,
  ) {
    final parts = of(details);
    if (parts == null) return [(t.categoryId, value)];
    final total = parts.fold(Amount.zero, (a, p) => a + p.amount);
    final out = <(int, Amount)>[];
    var left = value;
    for (final (i, p) in parts.indexed) {
      final share = i == parts.length - 1
          ? left
          : (value * p.amount / total).rounded(6);
      left -= share;
      out.add((p.category, share));
    }
    return out;
  }

  /// The parts to store for a main [category] of [total] and the [others]:
  /// the main part keeps what the others leave. Throws when that is not a
  /// positive amount or a category appears twice.
  static List<SplitPart> build(
    int category,
    Amount total,
    List<SplitPart> others,
  ) {
    if (others.isEmpty) return const [];
    final seen = {category};
    var rest = total;
    for (final p in others) {
      if (p.amount <= Amount.zero) {
        throw ArgumentError('Enter a positive amount for each part');
      }
      if (!seen.add(p.category)) {
        throw ArgumentError('Use each category once in a split');
      }
      rest -= p.amount;
    }
    if (rest <= Amount.zero) {
      throw ArgumentError('The parts add up to more than the total');
    }
    return [(category: category, amount: rest), ...others];
  }

  static List<Json> encode(List<SplitPart> parts) => [
    for (final p in parts) {'category': p.category, 'amount': '${p.amount}'},
  ];

  /// Every split entry's parts, by transaction id.
  static Future<Map<int, List<SplitPart>>> all(FinanceStore store) async {
    final details = await _splitDetails(store);
    return {
      for (final MapEntry(:key, :value) in details.entries) key: ?of(value),
    };
  }

  static Future<Map<int, Json>> _splitDetails(FinanceStore store) async {
    final rows = await store.db
        .customSelect(
          'SELECT transaction_id FROM transaction_details '
          "WHERE payload LIKE '%\"$key\"%'",
        )
        .get();
    if (rows.isEmpty) return const {};
    return store.transactionDetailsFor(
      rows.map((r) => r.read<int>('transaction_id')),
    );
  }

  /// Moves split parts filed under [from] to [to], merging them when the
  /// entry already has a part there.
  static Future<void> repoint(FinanceStore store, int from, int to) async {
    for (final MapEntry(key: id, value: d) in (await _splitDetails(
      store,
    )).entries) {
      final parts = of(d);
      if (parts == null || !parts.any((p) => p.category == from)) continue;
      final merged = <int, Amount>{};
      for (final p in parts) {
        final c = p.category == from ? to : p.category;
        merged[c] = (merged[c] ?? Amount.zero) + p.amount;
      }
      await store.setTransactionDetails(id, {
        ...d,
        key: merged.length < 2
            ? null
            : encode([
                for (final MapEntry(:key, :value) in merged.entries)
                  (category: key, amount: value),
              ]),
      });
    }
  }
}
