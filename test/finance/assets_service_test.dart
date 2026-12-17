import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flourish/core/finance/financial_ledger_service.dart';
import 'package:flourish/core/finance/assets_service.dart';
import 'package:flourish/core/finance/market_data_service.dart';
import 'package:flourish/core/finance/valuation_service.dart';
import 'package:flourish/data/database/database.dart';
import 'package:flourish/data/finance/finance_store.dart';
import 'package:flourish/domain/finance/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Fixed rates against EGP: 1 USD = 50 EGP, 1 EUR = 55 EGP.
class _Fx implements FxRateProvider {
  int calls = 0;
  @override
  Future<List<MarketObservation>> fetch(
    String base,
    Set<String> quotes, {
    DateTime? at,
  }) async {
    calls++;
    const perEgp = {'USD': '0.02', 'EUR': '0.0181818181818'};
    final now = DateTime.now().toUtc();
    return [
      for (final q in quotes)
        if (base == 'EGP' && perEgp.containsKey(q))
          MarketObservation(
            key: '$base/$q',
            currency: q,
            source: 'test',
            value: Amount(perEgp[q]!),
            effectiveAt: now,
            retrievedAt: now,
          ),
    ];
  }
}

class _NoQuotes implements QuoteProvider {
  @override
  Future<MarketObservation?> fetch(Holding holding) async => null;
}

void main() {
  late AppDatabase db;
  late FinanceStore store;
  late AssetsService service;
  late _Fx fx;
  late int priceCalls;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    store = FinanceStore(db);
    fx = _Fx();
    priceCalls = 0;
    final client = MockClient((request) async {
      priceCalls++;
      if (request.url.host == 'api.gold-api.com') {
        // 3110.34768 USD an ounce is exactly 100 USD a gram.
        final silver = request.url.path.endsWith('XAG');
        return http.Response(
          jsonEncode({
            'currency': 'USD',
            'price': silver ? 31.1034768 : 3110.34768,
            'updatedAt': '2026-12-17T09:00:00Z',
          }),
          200,
        );
      }
      if (request.url.host == 'api.coinbase.com') {
        return http.Response('down', 503);
      }
      return http.Response('not found', 404);
    });
    final valuation = ValuationService(store);
    service = AssetsService(
      store,
      valuation,
      AssetQuoteSource(client),
      MarketDataService(store, fx, _NoQuotes()),
    );
  });
  tearDown(() => db.close());

  AssetItem item(
    AssetType type, {
    String quantity = '1',
    int karat = 24,
    String code = '',
    String exchange = '',
    String? price,
    String priceCurrency = 'EGP',
    String name = '',
  }) => AssetItem(
    id: '',
    type: type,
    name: name,
    quantity: Amount(quantity),
    karat: karat,
    code: code,
    exchange: exchange,
    price: price == null ? null : Amount(price),
    priceCurrency: priceCurrency,
    updatedAt: DateTime.now(),
  );

  test('values each type as quantity times its live or typed price', () async {
    await service.save(item(AssetType.gold, quantity: '10', karat: 21));
    await service.save(item(AssetType.silver, quantity: '100'));
    await service.save(item(AssetType.currency, quantity: '100', code: 'USD'));
    await service.save(
      item(
        AssetType.stock,
        quantity: '10',
        code: 'COMI',
        exchange: 'EGX',
        price: '50',
      ),
    );
    await service.save(item(AssetType.other, name: 'Car', price: '1000'));
    await service.refresh('EGP');

    final s = await service.summary('EGP');
    Amount valueOf(AssetType type) =>
        s.values.firstWhere((v) => v.item.type == type).value!;
    // 10 g × 100 USD × 21/24 = 875 USD = 43,750 EGP.
    expect(valueOf(AssetType.gold), Amount('43750'));
    // 100 g × 1 USD = 100 USD = 5,000 EGP.
    expect(valueOf(AssetType.silver), Amount('5000'));
    expect(valueOf(AssetType.currency), Amount('5000'));
    expect(valueOf(AssetType.stock), Amount('500'));
    expect(valueOf(AssetType.other), Amount('1000'));
    expect(s.total, Amount('55250'));
    expect(s.missing, 0);
    expect(s.byType.first.$1, AssetType.gold);
    // Unit prices read in the main currency.
    final gold = s.values.firstWhere((v) => v.item.type == AssetType.gold);
    expect(gold.unitCurrency, 'EGP');
    expect(gold.unitPrice, Amount('4375'));
  });

  test('a typed price wins over the live one', () async {
    await service.save(
      item(AssetType.gold, quantity: '2', karat: 21, price: '4000'),
    );
    await service.refresh('EGP');
    final s = await service.summary('EGP');
    expect(s.total, Amount('8000'));
    expect(s.values.single.item.live, isFalse);
  });

  test('an asset without a price is counted as missing', () async {
    await service.save(item(AssetType.crypto, quantity: '0.5', code: 'BTC'));
    await service.refresh('EGP');
    final s = await service.summary('EGP');
    expect(s.missing, 1);
    expect(s.total, Amount.zero);
    expect(service.warnings, isNotEmpty);
  });

  test('fresh prices are reused, forced refresh fetches again', () async {
    await service.save(item(AssetType.gold, quantity: '1'));
    await service.save(item(AssetType.gold, quantity: '3', karat: 18));
    await service.refresh('EGP');
    // Both gold assets share one gold price.
    expect(priceCalls, 1);
    await service.refresh('EGP');
    expect(priceCalls, 1);
    await service.refresh('EGP', force: true);
    expect(priceCalls, 2);
  });

  test('editing keeps the id and deleting removes it', () async {
    final id = await service.save(item(AssetType.other, price: '10'));
    final saved = (await service.all()).single;
    await service.save(
      AssetItem(
        id: id,
        type: AssetType.currency,
        quantity: Amount('20'),
        code: 'EUR',
        updatedAt: saved.updatedAt,
      ),
    );
    await service.refresh('EGP');
    final s = await service.summary('EGP');
    expect(s.values.single.item.id, id);
    expect(s.values.single.item.type, AssetType.currency);
    expect(s.total.rounded(), Amount('1100'));
    await service.delete(id);
    expect(await service.all(), isEmpty);
  });

  test('rejects assets that cannot be valued', () async {
    expect(
      () => service.save(item(AssetType.other)),
      throwsA(isA<ArgumentError>()),
    );
    expect(
      () => service.save(
        item(AssetType.stock, code: 'COMI', exchange: 'EGX', quantity: '5'),
      ),
      throwsA(isA<ArgumentError>()),
    );
    expect(
      () => service.save(item(AssetType.currency, quantity: '5')),
      throwsA(isA<ArgumentError>()),
    );
    expect(
      () => service.save(item(AssetType.gold, quantity: '0')),
      throwsA(isA<ArgumentError>()),
    );
  });

  group('cash that follows spending', () {
    late FinancialLedgerService ledger;
    late int egp, usd;
    Future<int> account(String currency) => db.insertAccount(
      AccountsCompanion.insert(
        name: currency,
        type: 'bank',
        color: 0,
        icon: 'account_balance',
        currency: Value(currency),
      ),
    );
    Future<int> categoryFor(String type) async => (await db.getAllCategories())
        .firstWhere(
          (c) => c.name == (type == 'income' ? 'Salary' : 'Food & Drinks'),
        )
        .id;
    Future<int> entry(int accountId, String amount, String type) async =>
        ledger.recordCash(
          accountId: accountId,
          amount: Amount(amount),
          type: type,
          categoryId: await categoryFor(type),
          date: DateTime.now(),
        );
    AssetItem cash(String quantity, {String code = 'EGP'}) => AssetItem(
      id: '',
      type: AssetType.currency,
      code: code,
      quantity: Amount(quantity),
      followsSpending: true,
      updatedAt: DateTime.now(),
    );
    Future<AssetValue> valueOf(String id) async => (await service.summary(
      'EGP',
    )).values.firstWhere((v) => v.item.id == id);

    setUp(() async {
      ledger = FinancialLedgerService(db);
      egp = await account('EGP');
      usd = await account('USD');
    });

    test('expenses come out and income goes in after it is set', () async {
      await entry(egp, '999', 'expense'); // before: already in the amount
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      final id = await service.save(cash('1000'));
      await entry(egp, '200', 'expense');
      await entry(egp, '50', 'income');
      await entry(usd, '10', 'expense'); // another currency
      await ledger.transfer(
        fromAccountId: egp,
        toAccountId: usd,
        amount: Amount('100'),
        received: Amount('2'),
        date: DateTime.now(),
      );
      final v = await valueOf(id);
      expect(v.flow, Amount('-150'));
      expect(v.held, Amount('850'));
      expect(v.value, Amount('850'));
      expect((await service.summary('EGP')).total, Amount('850'));
    });

    test('deleting an expense puts the money back', () async {
      final id = await service.save(cash('500'));
      final t = await entry(egp, '120', 'expense');
      expect((await valueOf(id)).held, Amount('380'));
      await ledger.deleteTransactionAndUpdateBalance(t);
      expect((await valueOf(id)).held, Amount('500'));
    });

    test('setting a new amount starts counting again', () async {
      final id = await service.save(cash('500'));
      await entry(egp, '120', 'expense');
      final saved = (await valueOf(id)).item;
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      await service.save(
        AssetItem(
          id: id,
          type: AssetType.currency,
          code: 'EGP',
          quantity: Amount('700'),
          followsSpending: true,
          since: DateTime.now(),
          updatedAt: saved.updatedAt,
        ),
      );
      expect((await valueOf(id)).held, Amount('700'));
      await entry(egp, '100', 'expense');
      expect((await valueOf(id)).held, Amount('600'));
    });

    test('only one asset per currency follows spending', () async {
      final first = await service.save(cash('100'));
      final second = await service.save(cash('300'));
      final items = {for (final i in await service.all()) i.id: i};
      expect(items[first]!.tracksSpending, isFalse);
      expect(items[second]!.tracksSpending, isTrue);
      expect((await service.cashFor('EGP'))?.id, second);
      await entry(egp, '40', 'expense');
      expect((await valueOf(first)).held, Amount('100'));
      expect((await valueOf(second)).held, Amount('260'));
    });

    test('cash that does not follow spending stays put', () async {
      final id = await service.save(
        AssetItem(
          id: '',
          type: AssetType.currency,
          code: 'EGP',
          quantity: Amount('100'),
          updatedAt: DateTime.now(),
        ),
      );
      await entry(egp, '40', 'expense');
      expect((await valueOf(id)).held, Amount('100'));
    });
  });
}
