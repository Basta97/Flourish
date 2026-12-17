import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/motion/motion.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/amount_parser.dart';
import '../../core/utils/error_text.dart';
import '../../l10n/l10n.dart';
import '../../shared/widgets/bottom_sheet_scaffold.dart';
import '../currencies/currency_picker.dart';
import '../../domain/finance/models.dart';
import '../providers/assets_providers.dart';
import '../providers/theme_providers.dart';
import '../transactions/widgets/transaction_form_parts.dart';
import 'assets_screen.dart' show assetTypeLabel, assetTypeStyle;

/// Adds an asset, or edits one (its type included): how much of it there is
/// and, when there is no live price or the person prefers their own, the
/// price of one unit.
///
/// For cash that follows spending the amount shown is what is held now
/// ([held]); changing it sets a new starting point for later entries.
class AssetFormSheet extends ConsumerStatefulWidget {
  const AssetFormSheet({
    super.key,
    this.editing,
    this.held,
    this.initialType,
    this.initialCode,
  });

  final AssetItem? editing;
  final Amount? held;
  final AssetType? initialType;

  /// The currency a new currency asset starts with.
  final String? initialCode;

  @override
  ConsumerState<AssetFormSheet> createState() => _AssetFormSheetState();
}

class _AssetFormSheetState extends ConsumerState<AssetFormSheet> {
  static const _karats = [24, 22, 21, 18];

  late AssetType _type =
      widget.editing?.type ?? widget.initialType ?? AssetType.gold;
  late int _karat = widget.editing?.karat ?? 21;
  late final String _initialQuantity =
      widget.editing == null || widget.editing!.type == AssetType.other
      ? ''
      : _plain(
          widget.editing!.tracksSpending
              ? widget.held ?? widget.editing!.quantity
              : widget.editing!.quantity,
        );
  late final _quantity = TextEditingController(text: _initialQuantity);
  late final _price = TextEditingController(
    text: widget.editing?.price == null ? '' : _plain(widget.editing!.price!),
  );
  late final _name = TextEditingController(text: widget.editing?.name ?? '');
  late final _code = TextEditingController(
    text: widget.editing?.type == AssetType.currency
        ? ''
        : widget.editing?.code ?? '',
  );
  late final _exchange = TextEditingController(
    text: widget.editing?.exchange ?? '',
  );
  late String _currencyCode = widget.editing?.type == AssetType.currency
      ? widget.editing!.code
      : widget.initialCode ?? ref.read(defaultCurrencyProvider);

  /// Whether expenses and income in this currency change it. New cash
  /// follows spending when nothing else in its currency does.
  late bool _follows =
      widget.editing?.followsSpending ?? !_hasCash(_currencyCode);

  bool _hasCash(String code) =>
      ref
          .read(assetsSummaryProvider)
          .valueOrNull
          ?.values
          .any(
            (v) =>
                v.item.id != widget.editing?.id &&
                v.item.tracksSpending &&
                v.item.code.toUpperCase() == code.toUpperCase(),
          ) ??
      false;
  late String _priceCurrency =
      widget.editing?.priceCurrency ?? ref.read(defaultCurrencyProvider);

  SubmitState _state = SubmitState.idle;
  String? _quantityError, _priceError, _codeError;

  static String _plain(Amount a) {
    var text = a.toString();
    if (text.contains('.')) {
      text = text
          .replaceFirst(RegExp(r'0+$'), '')
          .replaceFirst(RegExp(r'\.$'), '');
    }
    return text;
  }

  @override
  void dispose() {
    for (final c in [_quantity, _price, _name, _code, _exchange]) {
      c.dispose();
    }
    super.dispose();
  }

  Amount? _read(
    TextEditingController c,
    void Function(String) onError, {
    bool allowZero = false,
  }) {
    if (c.text.trim().isEmpty) return null;
    try {
      final v = AmountParser.decimal(c.text, allowNegative: false);
      if (v < Amount.zero || (v == Amount.zero && !allowZero)) {
        throw ArgumentError('Enter more than zero');
      }
      return v;
    } catch (e) {
      onError(describeError(e));
      return null;
    }
  }

  Future<void> _save() async {
    if (_state != SubmitState.idle) return;
    final l = context.l10n;
    setState(() => _quantityError = _priceError = _codeError = null);
    var failed = false;
    void fail(void Function() set) {
      failed = true;
      setState(set);
    }

    final other = _type == AssetType.other;
    final cash = _type == AssetType.currency && _follows;
    final editing = widget.editing;
    // Cash whose amount was left as shown keeps its starting point, so
    // entries since then keep counting.
    final keepStart =
        cash &&
        editing != null &&
        editing.tracksSpending &&
        editing.code == _currencyCode &&
        _quantity.text == _initialQuantity;
    final quantity = other
        ? Amount.one
        : keepStart
        ? editing.quantity
        : _read(
            _quantity,
            (e) => fail(() => _quantityError = e),
            allowZero: cash,
          );
    if (!other && quantity == null && _quantityError == null) {
      fail(() => _quantityError = l.fieldRequired);
    }
    final price = _type == AssetType.currency
        ? null
        : _read(_price, (e) => fail(() => _priceError = e));
    final needsPrice =
        other ||
        (_type == AssetType.stock &&
            _exchange.text.trim().toUpperCase() == 'EGX');
    if (needsPrice && price == null && _priceError == null) {
      fail(() => _priceError = l.fieldRequired);
    }
    final code = switch (_type) {
      AssetType.currency => _currencyCode,
      AssetType.stock || AssetType.crypto => _code.text.trim().toUpperCase(),
      _ => '',
    };
    if ((_type == AssetType.stock || _type == AssetType.crypto) &&
        code.isEmpty) {
      fail(() => _codeError = l.fieldRequired);
    }
    if (failed) return;

    final item = AssetItem(
      id: widget.editing?.id ?? '',
      type: _type,
      name: _name.text.trim(),
      quantity: quantity!,
      karat: _type == AssetType.gold ? _karat : 24,
      code: code,
      exchange: _type == AssetType.stock
          ? _exchange.text.trim().toUpperCase()
          : '',
      price: price,
      priceCurrency: _priceCurrency,
      updatedAt: DateTime.now(),
      followsSpending: cash,
      since: !cash
          ? null
          : keepStart
          ? editing.since
          : DateTime.now(),
    );
    setState(() => _state = SubmitState.busy);
    final service = ref.read(assetsServiceProvider);
    try {
      await service.save(item);
    } catch (e) {
      if (!mounted) return;
      setState(() => _state = SubmitState.idle);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(describeError(e))));
      return;
    }
    // Fetch the new asset's live price in the background.
    service.refresh(ref.read(defaultCurrencyProvider)).ignore();
    Haptics.success();
    if (!mounted) return;
    setState(() => _state = SubmitState.done);
    await Future<void>.delayed(Motion.of(context, Motion.base));
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    final l = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.deleteAssetTitle),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(
              foregroundColor: FlourishPalette.of(context).danger,
            ),
            child: Text(l.delete),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    await ref.read(assetsServiceProvider).delete(widget.editing!.id);
    Haptics.warning();
    if (mounted) Navigator.pop(context);
    messenger.showSnackBar(SnackBar(content: Text(l.assetDeleted)));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final palette = FlourishPalette.of(context);
    final tint = assetTypeStyle(_type).$2;
    const numberKeyboard = TextInputType.numberWithOptions(decimal: true);
    final formatters = [AmountInputFormatter()];

    Widget priceField(String label, {String? helper}) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: TextField(
            controller: _price,
            keyboardType: numberKeyboard,
            inputFormatters: formatters,
            decoration: InputDecoration(
              labelText: label,
              helperText: helper,
              helperMaxLines: 3,
              errorText: _priceError,
            ),
            onChanged: (_) => setState(() => _priceError = null),
          ),
        ),
        const SizedBox(width: Sp.sm),
        SizedBox(
          width: 104,
          child: CurrencyField(
            value: _priceCurrency,
            label: l.currency,
            onChanged: (v) => setState(() => _priceCurrency = v),
          ),
        ),
      ],
    );

    Widget quantityField(String label) => TextField(
      controller: _quantity,
      autofocus: widget.editing == null,
      keyboardType: numberKeyboard,
      inputFormatters: formatters,
      style: AppTextStyles.number.copyWith(color: palette.textHigh),
      decoration: InputDecoration(labelText: label, errorText: _quantityError),
      onChanged: (_) => setState(() => _quantityError = null),
    );

    final nameField = TextField(
      controller: _name,
      textCapitalization: TextCapitalization.words,
      decoration: InputDecoration(labelText: l.assetOptionalName),
    );

    final fields = switch (_type) {
      AssetType.gold => [
        quantityField(l.assetGrams),
        const SizedBox(height: Sp.lg),
        FormLabel(l.assetKarat),
        Wrap(
          spacing: Sp.sm,
          children: [
            for (final k in _karats)
              ChoiceChip(
                label: Text(l.karatValue(k)),
                selected: _karat == k,
                showCheckmark: false,
                selectedColor: tint.withValues(alpha: 0.2),
                side: BorderSide(
                  color: _karat == k ? tint : Colors.transparent,
                ),
                onSelected: (_) => setState(() => _karat = k),
              ),
          ],
        ),
        const SizedBox(height: Sp.lg),
        priceField(l.assetPricePerGram, helper: l.assetLiveHint),
        const SizedBox(height: Sp.md),
        nameField,
      ],
      AssetType.silver => [
        quantityField(l.assetGrams),
        const SizedBox(height: Sp.lg),
        priceField(l.assetPricePerGram, helper: l.assetLiveHint),
        const SizedBox(height: Sp.md),
        nameField,
      ],
      AssetType.stock => [
        TextField(
          controller: _code,
          autofocus: widget.editing == null,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(
            labelText: l.assetTicker,
            errorText: _codeError,
          ),
          onChanged: (_) => setState(() => _codeError = null),
        ),
        const SizedBox(height: Sp.md),
        TextField(
          controller: _exchange,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(labelText: l.assetExchange),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: Sp.md),
        TextField(
          controller: _quantity,
          keyboardType: numberKeyboard,
          inputFormatters: formatters,
          decoration: InputDecoration(
            labelText: l.assetShares,
            errorText: _quantityError,
          ),
          onChanged: (_) => setState(() => _quantityError = null),
        ),
        const SizedBox(height: Sp.md),
        priceField(l.assetPricePerShare, helper: l.assetStockLiveHint),
      ],
      AssetType.currency => [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 104,
              child: CurrencyField(
                value: _currencyCode,
                label: l.currency,
                onChanged: (v) => setState(() {
                  _currencyCode = v;
                  if (widget.editing == null) _follows = !_hasCash(v);
                }),
              ),
            ),
            const SizedBox(width: Sp.sm),
            Expanded(child: quantityField(l.assetHeld)),
          ],
        ),
        const SizedBox(height: Sp.xs),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: _follows,
          onChanged: (v) => setState(() => _follows = v),
          title: Text(l.assetFollowsSpending),
          subtitle: Text(l.assetFollowsSpendingHint(_currencyCode)),
        ),
        const SizedBox(height: Sp.sm),
        nameField,
      ],
      AssetType.crypto => [
        TextField(
          controller: _code,
          autofocus: widget.editing == null,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(
            labelText: l.assetCoin,
            errorText: _codeError,
          ),
          onChanged: (_) => setState(() => _codeError = null),
        ),
        const SizedBox(height: Sp.md),
        TextField(
          controller: _quantity,
          keyboardType: numberKeyboard,
          inputFormatters: formatters,
          decoration: InputDecoration(
            labelText: l.assetCoins,
            errorText: _quantityError,
          ),
          onChanged: (_) => setState(() => _quantityError = null),
        ),
        const SizedBox(height: Sp.md),
        priceField(l.assetPricePerCoin, helper: l.assetLiveHint),
      ],
      AssetType.other => [
        TextField(
          controller: _name,
          autofocus: widget.editing == null,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(labelText: l.assetName),
        ),
        const SizedBox(height: Sp.md),
        priceField(l.assetValueLabel),
      ],
    };

    return BottomSheetScaffold(
      title: widget.editing == null ? l.addAsset : l.editAsset,
      headerTrailing: widget.editing == null
          ? null
          : TextButton.icon(
              onPressed: _state == SubmitState.idle ? _delete : null,
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: Text(l.delete),
              style: TextButton.styleFrom(foregroundColor: palette.danger),
            ),
      children: [
        FormLabel(l.assetTypeLabel),
        Wrap(
          spacing: Sp.sm,
          runSpacing: Sp.sm,
          children: [
            for (final type in AssetType.values)
              ChoiceChip(
                avatar: Icon(
                  assetTypeStyle(type).$1,
                  size: 18,
                  color: assetTypeStyle(type).$2,
                ),
                label: Text(assetTypeLabel(l, type)),
                selected: _type == type,
                showCheckmark: false,
                selectedColor: assetTypeStyle(type).$2.withValues(alpha: 0.2),
                side: BorderSide(
                  color: _type == type
                      ? assetTypeStyle(type).$2
                      : AppColors.softStroke(context),
                ),
                onSelected: (_) => setState(() {
                  _type = type;
                  _quantityError = _priceError = _codeError = null;
                }),
              ),
          ],
        ),
        const SizedBox(height: Sp.xl),
        ...fields,
        const SizedBox(height: Sp.xl),
        SubmitButton(
          label: l.save,
          color: tint,
          state: _state,
          onPressed: _save,
        ),
      ],
    );
  }
}
