import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flourish/core/finance/backup_service.dart';
import 'package:flourish/core/finance/ledger_maintenance.dart';
import 'package:flourish/core/finance/market_data_service.dart';
import 'package:flourish/core/finance/monthly_summary_service.dart';
import 'package:flourish/core/finance/spending_analytics_service.dart';
import 'package:flourish/core/finance/valuation_service.dart';
import 'package:flourish/core/services/preferences_service.dart';
import 'package:flourish/data/database/database.dart';
import 'package:flourish/data/finance/finance_store.dart';
import 'package:flourish/domain/finance/models.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Times the work Flourish does on launch, on resume and after each change,
/// against a large, mixed-currency database. Opt-in: BENCH=1 flutter test
/// test/performance. Prints one BENCH line per operation (first and second
/// run, in ms) and the values it computed, so a change can be checked for
/// both speed and identical results.
class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
  @override
  Future<String?> getTemporaryPath() async => path;
}

class _NoQuotes implements QuoteProvider {
  @override
  Future<MarketObservation?> fetch(Holding holding) async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final enabled = Platform.environment['BENCH'] != null;
  final transactions =
      int.tryParse(Platform.environment['BENCH_TX'] ?? '') ?? 20000;

  test(
    'finance work on a large database',
    () async {
      SharedPreferences.setMockInitialValues({'default_currency': 'EGP'});
      await PreferencesService.init();
      FlutterSecureStorage.setMockInitialValues({});
      final folder = await Directory.systemTemp.createTemp('flourish-bench');
      PathProviderPlatform.instance = _Paths(folder.path);
      final db = AppDatabase.forTesting(
        NativeDatabase(File('${folder.path}/bench.db')),
      );
      final store = FinanceStore(db);
      final now = DateTime.now();
      final start = DateTime(now.year - 3, now.month, now.day);
      final spend = (await db.getAllCategories())
          .where((c) => c.type == 'expense')
          .map((c) => c.id)
          .toList();
      final income = (await db.getAllCategories())
          .firstWhere((c) => c.type == 'income')
          .id;

      final seed = Stopwatch()..start();
      await db.transaction(() async {
        for (final (id, name, currency) in [
          (9001, 'Bench bank', 'EGP'),
          (9002, 'Bench cash', 'EGP'),
          (9003, 'Bench USD card', 'USD'),
          (9004, 'Bench EUR account', 'EUR'),
        ]) {
          await db.customStatement(
            "INSERT INTO accounts(id,name,type,currency,color,icon,balance,created_at) VALUES (?,?,'bank',?,0,'account_balance',100000,?)",
            [id, name, currency, start.millisecondsSinceEpoch ~/ 1000],
          );
        }
        final span = now.difference(start).inSeconds;
        // Entries spread evenly over three years; 3 in 10 in USD or EUR.
        await db.customStatement('''
        WITH RECURSIVE n(x) AS (VALUES(1) UNION ALL SELECT x+1 FROM n WHERE x<$transactions)
        INSERT INTO transactions(account_id,category_id,amount,type,note,transaction_date,merchant,created_at)
        SELECT CASE x%10 WHEN 0 THEN 9003 WHEN 1 THEN 9003 WHEN 2 THEN 9004 WHEN 3 THEN 9002 ELSE 9001 END,
          CASE WHEN x%25=0 THEN $income ELSE ${spend.first} END,
          (x%9000)/100.0+5,
          CASE WHEN x%25=0 THEN 'income' ELSE 'expense' END,
          'Bench entry ' || x,
          ${start.millisecondsSinceEpoch ~/ 1000} + (x * $span / $transactions),
          'Merchant ' || (x%120),
          ${start.millisecondsSinceEpoch ~/ 1000} + (x * $span / $transactions)
        FROM n''');
        // Spread spending across every expense category.
        final cases = [
          for (final (k, id) in spend.indexed) 'WHEN $k THEN $id',
        ].join(' ');
        await db.customStatement(
          'UPDATE transactions SET category_id = CASE id % ${spend.length} '
          "$cases END WHERE type='expense'",
        );
        // Daily USD/EGP and EUR/EGP for the last two years only, so the oldest
        // year of foreign entries has no usable rate, as after time offline.
        for (var d = 0; d < 730; d++) {
          final day = DateTime(now.year, now.month, now.day - d);
          for (final (pair, base) in [('USD/EGP', 48.0), ('EUR/EGP', 52.0)]) {
            final value = (base + (d % 37) / 10).toStringAsFixed(4);
            await store.put('fx', '$pair:${day.toIso8601String()}:false', {
              'key': pair,
              'currency': 'EGP',
              'source': 'Frankfurter historical',
              'value': value,
              'effectiveAt': day.toIso8601String(),
              'retrievedAt': day.toIso8601String(),
              'manual': false,
            }, notify: false);
          }
        }
      });
      // Half the foreign entries carry the rate they were recorded with.
      final foreign = await db
          .customSelect(
            "SELECT t.id, t.amount, a.currency, t.transaction_date d FROM transactions t "
            'JOIN accounts a ON a.id=t.account_id '
            "WHERE a.currency<>'EGP'",
          )
          .get();
      await db.transaction(() async {
        for (final (i, r) in foreign.indexed) {
          final date = DateTime.fromMillisecondsSinceEpoch(
            r.read<int>('d') * 1000,
          );
          final recent = now.difference(date).inDays < 700;
          await store.setTransactionDetails(r.read<int>('id'), {
            'amount': '${r.read<double>('amount')}',
            'currency': r.read<String>('currency'),
            'kind': 'cash',
            if (recent && i.isEven) 'rates': {'EGP': '50'},
            if (recent && i.isEven) 'ratesAt': {'EGP': date.toIso8601String()},
          });
        }
      });
      seed.stop();

      final results = <String, Object?>{};
      Future<void> time(String name, Future<Object?> Function() run) async {
        final runs = <int>[];
        Object? value;
        for (var i = 0; i < 2; i++) {
          final watch = Stopwatch()..start();
          value = await run();
          runs.add(watch.elapsedMilliseconds);
        }
        results[name] = value;
        // ignore: avoid_print
        print('BENCH $name: first ${runs[0]} ms, second ${runs[1]} ms');
      }

      final valuation = ValuationService(store);
      final all = await db.getAllTransactions();
      // ignore: avoid_print
      print(
        'BENCH seed: ${all.length} transactions, ${foreign.length} foreign, '
        '${seed.elapsedMilliseconds} ms',
      );
      await time('load all transactions', () async {
        return (await db.getAllTransactions()).length;
      });
      await time('home month summary', () async {
        final (i, e, m) = await MonthlySummaryService(
          store,
          valuation,
        ).calculate(await db.getAllTransactions(), 'EGP');
        return '$i/$e/$m';
      });
      await time('insights spending month', () async {
        final p = await SpendingAnalyticsService(
          store,
          valuation,
        ).period(await db.getAllTransactions(), now, 'EGP');
        return '${p.spending}/${p.income}/${p.missing}';
      });
      await time('wealth summary', () async {
        final s = await valuation.summary('EGP');
        return '${s.netWorth}';
      });
      await time('ledger maintenance', () async {
        await LedgerMaintenance(db).run(preferredCurrency: 'EGP');
        return null;
      });
      await time('market refresh (offline)', () async {
        final market = MarketDataService(
          store,
          FrankfurterProvider(MockClient((_) async => http.Response('', 503))),
          _NoQuotes(),
        );
        await market.refresh(reportingCurrency: 'EGP');
        return market.warnings.length;
      });
      await time('automatic backup', () async {
        final file = await BackupService(db).automaticBackup();
        return (await file.length()) > 0;
      });
      await time('backup export + encode only', () async {
        return jsonEncode(await BackupService(db).exportData()).length;
      });
      // ignore: avoid_print
      print('BENCH values ${jsonEncode(results)}');
      await db.close();
      await folder.delete(recursive: true);
    },
    skip: !enabled,
    timeout: const Timeout(Duration(minutes: 20)),
  );
}
