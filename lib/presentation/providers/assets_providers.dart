import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../core/finance/assets_service.dart';
import '../../core/finance/market_data_service.dart';
import 'finance_providers.dart';
import 'theme_providers.dart';
import 'transaction_providers.dart';

export '../../core/finance/assets_service.dart';

final assetsServiceProvider = Provider((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  final store = ref.watch(financeStoreProvider);
  return AssetsService(
    store,
    ref.watch(valuationProvider),
    AssetQuoteSource(
      client,
      stocks: PublicQuoteProvider(
        client,
        store,
        () => ref.read(secureStorageProvider).read(key: 'alpha_vantage_key'),
      ),
    ),
    ref.watch(marketDataProvider),
  );
});

/// Every asset valued in the reporting currency; follows finance changes
/// and the ledger, since cash that follows spending moves with every entry.
final assetsSummaryProvider = FutureProvider<AssetsSummary>((ref) {
  ref.watch(financeRevisionProvider);
  ref.watch(transactionsProvider);
  return ref
      .watch(assetsServiceProvider)
      .summary(ref.watch(defaultCurrencyProvider));
});
