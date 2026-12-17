import 'finance_providers.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/database/database.dart';
import 'database_provider.dart';
import 'theme_providers.dart';

export 'database_provider.dart';

final accountsProvider = StreamProvider<List<Account>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchAllAccounts();
});

final totalBalanceProvider = Provider<AsyncValue<double>>(
  (ref) => ref.watch(wealthProvider).whenData((w) {
    if (!w.complete) {
      throw StateError('Some prices or exchange rates are unavailable');
    }
    return w.netWorth.toDouble();
  }),
);

final accountByIdProvider = FutureProvider.family<Account?, int>((
  ref,
  id,
) async {
  ref.watch(accountsProvider);
  final db = ref.watch(databaseProvider);
  return db.getAccountById(id);
});

/// Where new entries go now that spending is one pot: the first open
/// account of your own in the main currency (not a credit card), else any
/// open account of your own. Null while there are none.
final spendingAccountProvider = Provider<Account?>((ref) {
  final accounts = ref.watch(accountsProvider).valueOrNull ?? const <Account>[];
  final details = ref.watch(accountDetailsProvider).valueOrNull ?? const {};
  final currency = ref.watch(defaultCurrencyProvider);
  final open = accounts
      .where(
        (a) =>
            details[a.id]?.archived != true &&
            details[a.id]?.othersMoney != true,
      )
      .toList();
  return open
          .where((a) => a.currency == currency && a.type != 'credit')
          .firstOrNull ??
      open.where((a) => a.type != 'credit').firstOrNull ??
      open.firstOrNull;
});

/// The spending account, created on first use so a new install can record
/// an expense straight away. [name] labels it when it has to be created.
Future<Account> ensureSpendingAccount(
  AppDatabase db, {
  required Account? current,
  required String name,
  required String currency,
}) async {
  if (current != null) return current;
  final existing = await db.getAllAccounts();
  if (existing.isNotEmpty) return existing.first;
  final id = await db.insertAccount(
    AccountsCompanion.insert(
      name: name,
      type: 'bank',
      currency: Value(currency),
      color: 0xFF22C58B,
      icon: 'account_balance_wallet',
    ),
  );
  return (await db.getAccountById(id))!;
}
