import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../../data/finance/finance_store.dart';
import '../../domain/finance/models.dart';
import 'market_data_service.dart';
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
  });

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
  );

  /// Checks the asset can be valued; throws [ArgumentError] otherwise.
  void validate() {
    if (quantity <= Amount.zero) {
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

  const AssetValue(
    this.item, {
    this.unitPrice,
    this.unitCurrency,
    this.value,
    this.priceAt,
  });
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
  Future<String> save(AssetItem item) async {
    item.validate();
    final id = item.id.isEmpty ? const Uuid().v4() : item.id;
    await store.put(collection, id, {
      ...item.toJson(),
      'id': id,
      'updatedAt': DateTime.now().toIso8601String(),
    });
    return id;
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
    for (final item in await all()) {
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
        value = await valuation.convert(
          unit * item.quantity,
          unitCurrency,
          currency,
        );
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
