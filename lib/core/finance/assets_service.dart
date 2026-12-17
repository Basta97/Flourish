import 'dart:convert';

import 'package:drift/drift.dart' show ComparableExpr;
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../../data/database/database.dart' show Transaction;
import '../../data/finance/finance_store.dart';
import '../../domain/finance/models.dart';
import 'account_ownership.dart';
import 'market_data_service.dart';
import 'transaction_classifier.dart';
import 'valuation_service.dart';

/// What kind of thing an asset is. Each kind knows its unit and where its
/// price comes from.
enum AssetType { gold, silver, stock, currency, crypto, other }

/// One thing the person owns, valued as quantity × price.
///
/// * gold, silver: [quantity] grams; gold also has a [karat].
/// * stock: [quantity] shares of [code] (the ticker), on [exchange].
/// * currency: [quantity] units of the currency [code].
/// * crypto: [quantity] coins of [code] (BTC, ETH…).
/// * other: [quantity] is 1 and [price] is the whole value.
///
/// [price] is a unit price the person typed, in [priceCurrency]. When it is
/// null the live price is used (currencies always use the exchange rate).
///
/// A currency asset that [followsSpending] is the person's cash: [quantity]
/// is what they had at [since], and every expense in that currency entered
/// after it comes out of it while income goes in (see [AssetValue.held]).
/// At most one asset per currency follows spending.
class AssetItem {
  final String id;
  final AssetType type;
  final String name;
  final Amount quantity;
  final int karat;
  final String code;
  final String exchange;
  final Amount? price;
  final String priceCurrency;
  final DateTime updatedAt;
  final bool followsSpending;
  final DateTime? since;

  const AssetItem({
    required this.id,
    required this.type,
    required this.quantity,
    required this.updatedAt,
    this.name = '',
    this.karat = 24,
    this.code = '',
    this.exchange = '',
    this.price,
    this.priceCurrency = 'USD',
    this.followsSpending = false,
    this.since,
  });

  /// Whether entries change this asset: a currency asset set to follow
  /// spending.
  bool get tracksSpending => type == AssetType.currency && followsSpending;

  /// Whether a live price exists for this kind of asset at all.
  bool get hasLivePrice => switch (type) {
    AssetType.gold || AssetType.silver || AssetType.crypto => true,
    AssetType.currency => true,
    AssetType.stock => code.isNotEmpty && exchange.toUpperCase() != 'EGX',
    AssetType.other => false,
  };

  /// Uses the live price: the person left the price empty, or it is a
  /// currency, whose price is always the exchange rate.
  bool get live => type == AssetType.currency || price == null;

  /// The key of the live quote this asset reads, shared by every asset of
  /// the same instrument (all gold reads one gold price).
  String? get quoteKey => switch (type) {
    AssetType.gold => 'metal:XAU',
    AssetType.silver => 'metal:XAG',
    AssetType.crypto when code.isNotEmpty => 'crypto:${code.toUpperCase()}',
    AssetType.stock when code.isNotEmpty => 'stock:${code.toUpperCase()}',
    _ => null,
  };

  Json toJson() => {
    'id': id,
    'type': type.name,
    'name': name,
    'quantity': '$quantity',
    'karat': karat,
    'code': code,
    'exchange': exchange,
    'price': price?.toString(),
    'priceCurrency': priceCurrency,
    'updatedAt': updatedAt.toIso8601String(),
    'followsSpending': followsSpending,
    'since': since?.toIso8601String(),
  };

  factory AssetItem.fromJson(Json j) => AssetItem(
    id: j['id'] as String,
    type: AssetType.values.asNameMap()[j['type']] ?? AssetType.other,
    name: j['name'] as String? ?? '',
    quantity: amountOf(j['quantity']),
    karat: j['karat'] as int? ?? 24,
    code: j['code'] as String? ?? '',
    exchange: j['exchange'] as String? ?? '',
    price: j['price'] == null ? null : amountOf(j['price']),
    priceCurrency: j['priceCurrency'] as String? ?? 'USD',
    updatedAt: dateOf(j['updatedAt']),
    followsSpending: j['followsSpending'] as bool? ?? false,
    since: j['since'] == null ? null : dateOf(j['since']),
  );

  /// Checks the asset can be valued; throws [ArgumentError] otherwise.
  void validate() {
    if (quantity < Amount.zero ||
        (quantity == Amount.zero && !tracksSpending)) {
      throw ArgumentError('Enter how much you have');
    }
    if (price != null && price! <= Amount.zero) {
      throw ArgumentError('The price must be more than zero');
    }
    if ((type == AssetType.currency ||
            type == AssetType.crypto ||
            type == AssetType.stock) &&
        code.trim().isEmpty) {
      throw ArgumentError('Choose what it is');
    }
    if (type == AssetType.gold && ![24, 22, 21, 18, 14].contains(karat)) {
      throw ArgumentError('Choose the karat');
    }
    if ((type == AssetType.other ||
            (type == AssetType.stock && !hasLivePrice)) &&
        price == null) {
      throw ArgumentError('Enter the price');
    }
  }
}

/// An asset with its price and value in the reporting currency.
class AssetValue {
  final AssetItem item;

  /// Price of one unit (gram, share, coin, currency unit) and its currency;
  /// null when no price is known yet.
  final Amount? unitPrice;
  final String? unitCurrency;

  /// Value in the reporting currency, or null without a price or rate.
  final Amount? value;

  /// When the price was observed (null for prices the person typed).
  final DateTime? priceAt;

  /// Income minus expenses entered since the cash was set; zero unless the
  /// asset follows spending.
  final Amount flow;

  AssetValue(
    this.item, {
    this.unitPrice,
    this.unitCurrency,
    this.value,
    this.priceAt,
    Amount? flow,
  }) : flow = flow ?? Amount.zero;

  /// How much is held now: the amount set, plus what entries changed.
  Amount get held => item.quantity + flow;
}

/// Every asset valued in one currency.
class AssetsSummary {
  final String currency;
  final List<AssetValue> values;
  const AssetsSummary(this.currency, this.values);

  Amount get total =>
      values.fold(Amount.zero, (s, v) => s + (v.value ?? Amount.zero));

  /// Assets that could not be valued (no price or exchange rate yet).
  int get missing => values.where((v) => v.value == null).length;

  /// Total per type, largest first, leaving out types without a value.
  List<(AssetType, Amount)> get byType {
    final sums = <AssetType, Amount>{};
    for (final v in values) {
      if (v.value case final value?) {
        sums[v.item.type] = (sums[v.item.type] ?? Amount.zero) + value;
      }
    }
    return [
      for (final e in sums.entries)
        if (e.value > Amount.zero) (e.key, e.value),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
  }

  /// Oldest live price used, to say how fresh the total is.
  DateTime? get pricedAt {
    DateTime? oldest;
    for (final v in values) {
      final at = v.priceAt;
      if (at != null && (oldest == null || at.isBefore(oldest))) oldest = at;
    }
    return oldest;
  }
}

/// Fetches live unit prices: gold and silver per gram, crypto per coin (all
/// in USD), stocks per share through the Alpha Vantage key when set.
class AssetQuoteSource {
  final http.Client client;
  final QuoteProvider? stocks;
  AssetQuoteSource(this.client, {this.stocks});

  static final _gramsPerOunce = Amount('31.1034768');

  Future<MarketObservation?> fetch(AssetItem item) async {
    final key = item.quoteKey;
    if (key == null) return null;
    final now = DateTime.now().toUtc();
    switch (item.type) {
      case AssetType.gold:
      case AssetType.silver:
        final metal = item.type == AssetType.gold ? 'XAU' : 'XAG';
        final j = await _get(Uri.https('api.gold-api.com', '/price/$metal'));
        if (j['currency'] != 'USD') {
          throw StateError('Unexpected $metal quote currency');
        }
        return MarketObservation(
          key: key,
          currency: 'USD',
          source: 'Gold API spot',
          value: amountOf(j['price']) / _gramsPerOunce,
          effectiveAt: DateTime.tryParse('${j['updatedAt']}') ?? now,
          retrievedAt: now,
        );
      case AssetType.crypto:
        final j = await _get(
          Uri.https(
            'api.coinbase.com',
            '/v2/prices/${item.code.toUpperCase()}-USD/spot',
          ),
        );
        return MarketObservation(
          key: key,
          currency: 'USD',
          source: 'Coinbase spot',
          value: amountOf((j['data'] as Json)['amount']),
          effectiveAt: now,
          retrievedAt: now,
        );
      case AssetType.stock:
        if (!item.hasLivePrice || stocks == null) return null;
        final quote = await stocks!.fetch(
          Holding(
            id: key,
            name: item.name,
            kind: AssetKind.stock,
            quantity: item.quantity,
            currency: item.priceCurrency,
            openedAt: now,
            symbol: item.code,
            exchange: item.exchange,
            valuation: 'auto',
            ownership: Amount.one,
          ),
        );
        return quote;
      case AssetType.currency:
      case AssetType.other:
        return null;
    }
  }

  Future<Json> _get(Uri url) async {
    final response = await client.get(url).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw StateError('Price provider unavailable (${response.statusCode})');
    }
    return jsonDecode(response.body) as Json;
  }
}

/// Stores the assets list and values it as quantity × live price.
class AssetsService {
  final FinanceStore store;
  final ValuationService valuation;
  final AssetQuoteSource quotes;
  final MarketDataService market;

  AssetsService(this.store, this.valuation, this.quotes, this.market);

  static const collection = 'assetItems';
  static const pricesCollection = 'assetPrices';

  /// Live prices older than this are fetched again on a normal refresh.
  static const freshFor = Duration(hours: 6);

  final List<String> warnings = [];
  bool _refreshing = false;

  Future<List<AssetItem>> all() async {
    final items = (await store.list(collection)).map(AssetItem.fromJson);
    return items.toList()..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
  }

  /// Adds or replaces [item]; returns its id.
  ///
  /// Cash that follows spending keeps its [AssetItem.since] (stamped now
  /// when missing), and takes over from any other asset of the same
  /// currency that followed spending.
  Future<String> save(AssetItem item) async {
    item.validate();
    final id = item.id.isEmpty ? const Uuid().v4() : item.id;
    final now = DateTime.now();
    if (item.tracksSpending) {
      for (final other in await all()) {
        if (other.id != id &&
            other.tracksSpending &&
            other.code.toUpperCase() == item.code.toUpperCase()) {
          await store.put(collection, other.id, {
            ...other.toJson(),
            'followsSpending': false,
          }, notify: false);
        }
      }
    }
    await store.put(collection, id, {
      ...item.toJson(),
      'id': id,
      'updatedAt': now.toIso8601String(),
      if (item.tracksSpending && item.since == null)
        'since': now.toIso8601String(),
    });
    return id;
  }

  /// The cash asset expenses in [currency] come out of, if any.
  Future<AssetItem?> cashFor(String currency) async {
    for (final item in await all()) {
      if (item.tracksSpending &&
          item.code.toUpperCase() == currency.toUpperCase()) {
        return item;
      }
    }
    return null;
  }

  /// Income minus expenses entered after each cash asset's `since`, per
  /// asset id, in the asset's currency. Counts the person's own income,
  /// spending and refunds in accounts of that currency; transfers and
  /// someone else's money are left out.
  Future<Map<String, Amount>> _flows(List<AssetItem> items) async {
    final cash = {
      for (final i in items)
        if (i.tracksSpending && i.since != null) i.code.toUpperCase(): i,
    };
    // Entry times are stored to the second: count from the start of the
    // second the cash was set, so an entry made right after still counts.
    DateTime from(AssetItem i) => DateTime.fromMillisecondsSinceEpoch(
      i.since!.millisecondsSinceEpoch ~/ 1000 * 1000,
    );
    if (cash.isEmpty) return const {};
    final db = store.db;
    final earliest = cash.values
        .map(from)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final rows = await (db.select(
      db.transactions,
    )..where((t) => t.createdAt.isBiggerOrEqualValue(earliest))).get();
    if (rows.isEmpty) return const {};
    final currencyOf = {
      for (final a in await db.getAllAccounts()) a.id: a.currency.toUpperCase(),
    };
    final picked = <(Transaction, AssetItem)>[];
    for (final t in rows) {
      final item = cash[currencyOf[t.accountId]];
      if (item != null && !t.createdAt.isBefore(from(item))) {
        picked.add((t, item));
      }
    }
    if (picked.isEmpty) return const {};
    final details = await store.transactionDetailsFor(
      picked.map((e) => e.$1.id),
    );
    final categories = {for (final c in await db.getAllCategories()) c.id: c};
    final others = await AccountOwnership.load(store);
    final out = <String, Amount>{};
    for (final (t, item) in picked) {
      final amount = Amount.fromNum(t.amount.abs());
      final change = switch (TransactionClassifier.classify(
        t,
        details[t.id],
        categories[t.categoryId],
        others: others,
      )) {
        FlowClass.income || FlowClass.refund => amount,
        FlowClass.spending => -amount,
        _ => null,
      };
      if (change != null) {
        out[item.id] = (out[item.id] ?? Amount.zero) + change;
      }
    }
    return out;
  }

  Future<void> delete(String id) => store.remove(collection, id);

  Future<MarketObservation?> _latest(String key) async {
    MarketObservation? best;
    for (final j in await store.list(pricesCollection)) {
      final o = MarketObservation.fromJson(j);
      if (o.key == key &&
          (best == null || o.retrievedAt.isAfter(best.retrievedAt))) {
        best = o;
      }
    }
    return best;
  }

  /// Values every asset in [currency].
  Future<AssetsSummary> summary(String currency) async {
    final out = <AssetValue>[];
    final cache = <String, MarketObservation?>{};
    final items = await all();
    final flows = await _flows(items);
    for (final item in items) {
      final flow = flows[item.id] ?? Amount.zero;
      final held = item.quantity + flow;
      Amount? unit;
      String? unitCurrency;
      DateTime? at;
      if (item.type == AssetType.currency) {
        unit = Amount.one;
        unitCurrency = item.code.toUpperCase();
      } else if (item.price != null) {
        unit = item.price;
        unitCurrency = item.priceCurrency;
      } else if (item.quoteKey case final key?) {
        final quote = cache.containsKey(key)
            ? cache[key]
            : cache[key] = await _latest(key);
        if (quote != null) {
          unit = item.type == AssetType.gold
              ? quote.value * Amount('${item.karat}') / Amount('24')
              : quote.value;
          unitCurrency = quote.currency;
          at = quote.effectiveAt;
        }
      }
      Amount? value;
      Amount? shownUnit = unit;
      if (unit != null && unitCurrency != null) {
        value = await valuation.convert(unit * held, unitCurrency, currency);
        // Show the unit price in the reporting currency when possible, so
        // "21k gold, 4,350 EGP/g" reads in money the person uses.
        if (value != null && unitCurrency != currency) {
          final converted = await valuation.convert(
            unit,
            unitCurrency,
            currency,
          );
          if (converted != null) {
            shownUnit = converted;
            unitCurrency = currency;
          }
        }
      }
      out.add(
        AssetValue(
          item,
          unitPrice: shownUnit,
          unitCurrency: unitCurrency,
          value: value,
          priceAt: at,
          flow: flow,
        ),
      );
    }
    return AssetsSummary(currency, out);
  }

  /// Fetches the live prices and exchange rates the assets need. Without
  /// [force], prices fetched in the last [freshFor] are kept.
  Future<void> refresh(String currency, {bool force = false}) async {
    if (_refreshing) return;
    _refreshing = true;
    warnings.clear();
    try {
      final items = await all();
      final now = DateTime.now();
      final needed = <String, AssetItem>{};
      final currencies = <String>{};
      for (final item in items) {
        if (item.type == AssetType.currency) {
          currencies.add(item.code.toUpperCase());
        } else if (item.price != null) {
          currencies.add(item.priceCurrency);
        } else if (item.quoteKey case final key?) {
          needed.putIfAbsent(key, () => item);
        }
      }
      for (final MapEntry(:key, value: item) in needed.entries) {
        final cached = await _latest(key);
        if (!force &&
            cached != null &&
            now.difference(cached.retrievedAt) < freshFor) {
          currencies.add(cached.currency);
          continue;
        }
        try {
          final quote = await quotes.fetch(item);
          if (quote == null) {
            warnings.add(
              '${item.name.isEmpty ? item.code : item.name}: '
              'no live price, enter one',
            );
            continue;
          }
          await store.put(
            pricesCollection,
            '$key:${quote.retrievedAt.toIso8601String()}',
            quote.toJson(),
            notify: false,
          );
          await _prune(key);
          currencies.add(quote.currency);
        } catch (_) {
          if (cached != null) currencies.add(cached.currency);
          warnings.add(
            '${item.name.isEmpty ? item.code : item.name}: '
            'price unavailable, last one kept',
          );
        }
      }
      currencies.remove(currency);
      if (currencies.isNotEmpty) {
        try {
          await market.refreshPairs(currency, currencies, force: force);
        } catch (_) {
          warnings.add('Some exchange rates could not be refreshed');
        }
      }
    } finally {
      _refreshing = false;
      store.db.notifyFinanceChanged();
    }
  }

  /// Keeps only the newest few prices of [key].
  Future<void> _prune(String key) async {
    final rows = [
      for (final j in await store.list(pricesCollection))
        if (j['key'] == key) MarketObservation.fromJson(j),
    ]..sort((a, b) => b.retrievedAt.compareTo(a.retrievedAt));
    for (final old in rows.skip(5)) {
      await store.remove(
        pricesCollection,
        '$key:${old.retrievedAt.toIso8601String()}',
      );
    }
  }
}
