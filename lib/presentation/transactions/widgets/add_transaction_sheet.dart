import 'package:flourish/core/services/usage_log.dart';
import 'package:flourish/shared/widgets/tap_bounce.dart';
import 'package:flourish/shared/widgets/amount_calculator_button.dart';
import '../../currencies/currency_picker.dart';
import '../../templates/template_picker.dart';
import '../../../core/finance/transaction_templates.dart';
import 'package:flourish/l10n/l10n.dart';
import 'package:flourish/presentation/providers/finance_providers.dart';
import 'package:flutter/material.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:flourish/core/theme/app_colors.dart';
import 'package:flourish/core/theme/app_text_styles.dart';
import 'package:flourish/core/theme/app_spacing.dart';
import 'package:flourish/core/services/category_suggester.dart';
import 'package:flourish/data/database/database.dart';
import 'package:flourish/presentation/providers/category_providers.dart';
import 'package:flourish/presentation/categories/category_form_sheet.dart';
import 'package:flourish/shared/widgets/spring_bottom_sheet.dart';
import 'package:flourish/presentation/providers/account_providers.dart';
import 'package:flourish/presentation/providers/transaction_providers.dart';
import 'package:flourish/presentation/providers/theme_providers.dart';
import 'package:flourish/core/motion/motion.dart';
import 'package:flourish/presentation/transactions/widgets/transaction_form_parts.dart';
import 'package:flourish/presentation/transactions/widgets/split_editor.dart';
import 'package:flourish/shared/widgets/segmented_pill.dart';
import 'package:flourish/shared/widgets/bottom_sheet_scaffold.dart';
import 'package:flourish/core/utils/amount_parser.dart';
import 'package:flourish/core/utils/currency_formatter.dart';
import 'package:flourish/core/utils/error_text.dart';
import 'package:flourish/shared/category_label.dart';

/// The one form for money entries: adds a new expense, income or transfer,
/// or, given [editing], changes an existing one (transfers included).
class AddTransactionSheet extends ConsumerStatefulWidget {
  final TemplateSelection? templateSelection;
  final String? initialType;
  final int? initialAccountId;
  final Transaction? editing;

  const AddTransactionSheet({
    super.key,
    this.templateSelection,
    this.initialType,
    this.initialAccountId,
    this.editing,
  });

  @override
  ConsumerState<AddTransactionSheet> createState() =>
      _AddTransactionSheetState();
}

class _AddTransactionSheetState extends ConsumerState<AddTransactionSheet> {
  final _noteController = TextEditingController();
  final _amountController = TextEditingController();
  final _destinationAmountController = TextEditingController();
  final _feeController = TextEditingController();
  String? _templateId;
  bool _confirming = false;
  String _mode = 'expense';
  int? _accountId;
  int? _toAccountId;
  int? _categoryId;
  DateTime _date = DateTime.now();
  SubmitState _submitState = SubmitState.idle;
  String? _amountError;
  String? _accountError;
  String? _categoryError;
  String? _destinationError;
  String? _feeError;
  // What paid, where, and in which currency.
  int? _instrumentId;
  String? _method;
  int? _paymentForAccount;
  final _merchantController = TextEditingController();
  bool _foreign = false;
  String? _originalCurrency;
  final _originalController = TextEditingController();
  bool _feeIncluded = false;
  bool _bookedEdited = false;
  bool _refund = false;
  String? _originalError;

  /// Parts beside the main category when the expense is split; empty when
  /// it is not.
  final List<SplitDraft> _splits = [];
  String? _splitError;
  bool get _canSplit => _mode == 'expense' && !_refund;

  /// Payment, refund, currency, merchant and note sit behind "More details".
  bool _moreOpen = false;

  /// The category grid shows the most used few until "More" is tapped.
  bool _allCategories = false;
  static const _quickCategories = 7;

  bool get _editing => widget.editing != null;

  /// The outgoing leg of an edited transfer, which the ledger edits by.
  int? _editOutId;

  /// How an edited foreign purchase was paid, and what moving it to an
  /// account in another currency did to the amount.
  String? _originalNote;
  String? _currencyNote;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialType ?? 'expense';
    _accountId = widget.initialAccountId;
    _noteController.addListener(_onNoteChanged);
    if (widget.templateSelection case final selection?) {
      _applyTemplate(selection);
    }
    if (widget.editing case final t?) _prefill(t);
  }

  /// Fills the form from [t]: what can be read at once now, the exact
  /// amounts, refund flag and transfer legs once their details load.
  Future<void> _prefill(Transaction t) async {
    final transfer = t.linkedTransactionId != null;
    _mode = transfer ? 'transfer' : t.type;
    _accountId = t.accountId;
    _categoryId = transfer ? null : t.categoryId;
    _date = t.transactionDate;
    _amountController.text = '${Amount.fromNum(t.amount)}';
    _noteController.text = t.note ?? '';
    _merchantController.text = t.merchant ?? '';
    _instrumentId = t.paymentInstrumentId;
    _method = t.paymentMethod;
    // Keep the recorded card instead of the account's default.
    _paymentForAccount = t.accountId;
    _moreOpen = (t.note ?? '').isNotEmpty || (t.merchant ?? '').isNotEmpty;

    final store = ref.read(financeStoreProvider);
    if (transfer) {
      final other = await ref
          .read(databaseProvider)
          .getTransactionById(t.linkedTransactionId!);
      final out = t.type == 'expense' ? t : other ?? t;
      final incoming = t.type == 'income' ? t : other ?? t;
      final d = await store.transactionDetails(out.id);
      final fee = d?['feeId'] == null
          ? null
          : await store.transactionDetails(d!['feeId'] as int);
      if (!mounted) return;
      setState(() {
        _editOutId = out.id;
        _accountId = out.accountId;
        _toAccountId = incoming.accountId;
        _amountController.text =
            '${d?['sourceAmount'] ?? Amount.fromNum(out.amount)}';
        _destinationAmountController.text =
            '${d?['destinationAmount'] ?? Amount.fromNum(incoming.amount)}';
        final feeAmount = fee?['amount'];
        if (feeAmount != null && Amount('$feeAmount') > Amount.zero) {
          _feeController.text = '$feeAmount';
        }
        _noteController.text = out.note ?? '';
      });
      return;
    }
    final d = await store.transactionDetails(t.id);
    if (!mounted) return;
    final original = d?['original'] as Map?;
    setState(() {
      // The REAL column is a rounded projection; edit the exact value.
      if (d?['amount'] != null) _amountController.text = '${d!['amount']}';
      for (final p in TransactionSplits.of(d) ?? const <SplitPart>[]) {
        if (p.category != t.categoryId) {
          _splits.add(SplitDraft(p.category, '${p.amount}'));
        }
      }
      if (d?['kind'] == 'refund') {
        // A refund is income filed under the expense it reverses.
        _refund = true;
        _mode = 'expense';
      }
      if (original != null) {
        _originalNote = d?['fxFeePercent'] != null
            ? context.l10n.paidOriginalWithFee(
                '${original['currency']}',
                '${original['amount']}',
                '${d!['fxFeePercent']}',
              )
            : context.l10n.paidOriginal(
                '${original['currency']}',
                '${original['amount']}',
              );
      }
    });
  }

  @override
  void dispose() {
    _noteController.removeListener(_onNoteChanged);
    _noteController.dispose();
    _amountController.dispose();
    _destinationAmountController.dispose();
    _feeController.dispose();
    _merchantController.dispose();
    _originalController.dispose();
    for (final p in _splits) {
      p.dispose();
    }
    super.dispose();
  }

  void _applyTemplate(TemplateSelection selection) {
    final t = selection.template;
    _templateId = t.id;
    _mode = t.type;
    _accountId = t.accountId;
    _categoryId = t.categoryId;
    _amountController.text = '${selection.amount}';
    _noteController.text = t.note ?? '';
    if (_noteController.text.isNotEmpty) _moreOpen = true;
    _date = DateTime.now();
    _instrumentId = null;
    _method = null;
    _foreign = false;
    _refund = false;
    _toAccountId = null;
    for (final p in _splits) {
      p.dispose();
    }
    _splits.clear();
    _amountError = _accountError = _categoryError = _splitError = null;
  }

  Future<void> _pickTemplate() async {
    final selection = await pickTemplate(context, ref);
    if (selection != null && mounted) setState(() => _applyTemplate(selection));
  }

  void _onNoteChanged() {
    if (_categoryId != null || _mode == 'transfer') return;
    final note = _noteController.text.trim();
    if (note.length < 3) return;
    final transactions = ref.read(transactionsProvider).valueOrNull ?? [];
    final cats = ref.read(pickableCategoriesProvider).valueOrNull ?? [];
    final suggested = CategorySuggester.suggest(
      note,
      transactions,
      categories: cats,
      type: _mode,
    );
    if (suggested != null) {
      final hasCategory = cats.any((c) => c.id == suggested && c.type == _mode);
      if (hasCategory && suggested != _categoryId) {
        setState(() => _categoryId = suggested);
      }
    }
  }

  void _selectMode(String mode) {
    if (_mode == mode) return;
    setState(() {
      _mode = mode;
      _categoryId = null;
      _toAccountId = null;
      _accountError = null;
      _categoryError = null;
    });
  }

  static const _modes = ['expense', 'income', 'transfer'];

  /// Spending is one pot: new entries go to the spending account, and only
  /// an edited transfer still shows its accounts.
  bool get _showAccounts => _mode == 'transfer';

  @override
  Widget build(BuildContext context) {
    final accountsAsync = ref.watch(accountsProvider);
    final categoriesAsync = ref.watch(pickableCategoriesProvider);
    final details = ref.watch(accountDetailsProvider).valueOrNull ?? {};
    final allAccounts = (accountsAsync.valueOrNull ?? <Account>[])
        .where((a) => details[a.id]?.archived != true)
        .toList();
    // Rebuild once the spending pot is known.
    ref.watch(spendingAccountProvider);
    // An edited entry keeps its own account, archived or not, so its amount
    // reads in that account's currency.
    final candidates = _showAccounts
        ? allAccounts
        : accountsAsync.valueOrNull ?? <Account>[];
    final effectiveFrom = _effectiveAccountId(candidates);
    final chosen = candidates.where((a) => a.id == effectiveFrom).firstOrNull;
    final currency =
        chosen?.currency ?? ref.watch<String>(defaultCurrencyProvider);
    final tint = modeColor(context, _mode);
    final palette = FlourishPalette.of(context);
    return BottomSheetScaffold(
      title: !_editing
          ? context.l10n.newTransaction
          : _mode == 'transfer'
          ? context.l10n.editLinkedTransfer
          : context.l10n.editTransaction,
      headerTrailing: _editing
          ? TextButton.icon(
              onPressed: _submitState == SubmitState.busy ? null : _delete,
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: Text(context.l10n.delete),
              style: TextButton.styleFrom(
                foregroundColor: FlourishPalette.of(context).danger,
              ),
            )
          : _mode == 'transfer'
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TapBounce(
                  child: IconButton(
                    tooltip: context.l10n.useTemplate,
                    onPressed: _submitState == SubmitState.busy
                        ? null
                        : _pickTemplate,
                    icon: const Icon(Icons.bookmark_outline_rounded),
                  ),
                ),
                TapBounce(
                  child: IconButton(
                    tooltip: context.l10n.scanOrImport,
                    onPressed: _submitState == SubmitState.busy
                        ? null
                        : () {
                            final router = GoRouter.of(context);
                            Navigator.pop(context);
                            router.push('/smart-import');
                          },
                    icon: const Icon(Icons.document_scanner_rounded),
                  ),
                ),
              ],
            ),
      children: [
        // An edited transfer stays a transfer and a refund stays a refund;
        // other entries can still switch between expense and income.
        if (_editing && _refund)
          Text(
            context.l10n.refundReduces,
            textAlign: TextAlign.center,
            style: AppTextStyles.bodyMedium.copyWith(color: palette.income),
          )
        else if (!_editing || _mode != 'transfer')
          SegmentedPill(
            labels: [context.l10n.expense, context.l10n.income],
            selectedIndex: _modes.indexOf(_mode),
            activeColor: tint,
            height: 44,
            onChanged: (i) => _selectMode(_modes[i]),
          ),
        const SizedBox(height: Sp.xl),
        AmountInput(
          controller: _amountController,
          currency: currency,
          color: tint,
          errorText: _amountError,
          autofocus: !_editing,
          onChanged: (_) => setState(() {
            _amountError = null;
            if (_foreign) _bookedEdited = true;
          }),
        ),
        const SizedBox(height: Sp.lg),
        if (_showAccounts && allAccounts.isEmpty)
          Text(
            accountsAsync.isLoading ? '' : context.l10n.noAccountsAddFirst,
            style: AppTextStyles.caption.copyWith(
              color: FlourishPalette.of(context).danger,
            ),
          )
        else if (_showAccounts) ...[
          if (allAccounts.length < 2)
            Text(
              context.l10n.needTwoAccounts,
              style: AppTextStyles.caption.copyWith(
                color: FlourishPalette.of(context).danger,
              ),
            )
          else ...[
            FormLabel(context.l10n.from),
            AccountChips(
              accounts: allAccounts,
              selectedId: effectiveFrom,
              color: tint,
              onSelected: (v) => setState(() {
                _accountId = v;
                if (_toAccountId == v) _toAccountId = null;
                _accountError = null;
              }),
            ),
            const SizedBox(height: Sp.lg),
            FormLabel(context.l10n.to),
            AccountChips(
              accounts: allAccounts
                  .where((a) => a.id != effectiveFrom)
                  .toList(),
              selectedId: _effectiveDestinationId(allAccounts, effectiveFrom!),
              color: tint,
              onSelected: (v) => setState(() => _toAccountId = v),
            ),
            if (_destinationCurrency(allAccounts, effectiveFrom)
                case final toCurrency? when toCurrency != currency) ...[
              const SizedBox(height: Sp.lg),
              TextField(
                controller: _destinationAmountController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [AmountInputFormatter()],
                decoration: InputDecoration(
                  suffixIcon: AmountCalculatorButton(
                    controller: _destinationAmountController,
                    decimalPlaces: CurrencyFormatter.decimalsFor(toCurrency),
                    onChanged: (_) => setState(() => _destinationError = null),
                  ),
                  labelText: context.l10n.amountReceivedIn(toCurrency),
                  helperText: context.l10n.whatArrived,
                  errorText: _destinationError,
                ),
                onChanged: (_) => setState(() => _destinationError = null),
              ),
            ],
            const SizedBox(height: Sp.md),
            TextField(
              controller: _feeController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: [AmountInputFormatter()],
              decoration: InputDecoration(
                suffixIcon: AmountCalculatorButton(
                  controller: _feeController,
                  decimalPlaces: CurrencyFormatter.decimalsFor(currency),
                  onChanged: (_) => setState(() => _feeError = null),
                ),
                labelText: context.l10n.transferFeeIn(currency),
                errorText: _feeError,
              ),
              onChanged: (_) => setState(() => _feeError = null),
            ),
          ],
        ] else ...[
          for (final (note, tone) in [
            (_originalNote, palette.textLow),
            (_currencyNote, palette.warning),
          ])
            if (note != null)
              Padding(
                padding: const EdgeInsets.only(top: Sp.sm),
                child: Text(
                  note,
                  style: AppTextStyles.caption.copyWith(color: tone),
                ),
              ),
          if (_originalNote != null || _currencyNote != null)
            const SizedBox(height: Sp.lg),
          FormLabel(
            _refund ? context.l10n.refundFor : context.l10n.category,
            trailing: _categoryError == null
                ? null
                : Text(
                    _categoryError!,
                    style: AppTextStyles.caption.copyWith(
                      color: FlourishPalette.of(context).danger,
                    ),
                  ),
          ),
          categoriesAsync.when(
            data: (cats) {
              final filtered = _byRecentUse(
                cats.where((c) => c.type == _mode).toList(),
              );
              final selected = _effectiveCategoryId(filtered);
              // The most used few first; the rest one tap away. A chosen
              // category stays visible even when it is not among them.
              final collapsed =
                  !_allCategories && filtered.length > _quickCategories + 1;
              final shown = collapsed
                  ? [
                      ...filtered.take(_quickCategories),
                      ?filtered
                          .skip(_quickCategories)
                          .where((c) => c.id == selected)
                          .firstOrNull,
                    ]
                  : filtered;
              final grid = CategoryGrid(
                categories: shown,
                selectedId: selected,
                onSelected: (v) => setState(() {
                  _categoryId = v;
                  _categoryError = null;
                  _splitError = null;
                }),
                onAdd: () => _createCategory(_mode),
                onMore: collapsed
                    ? () => setState(() => _allCategories = true)
                    : null,
              );
              if (!_canSplit) return grid;
              final expense = cats.where((c) => c.type == 'expense').toList();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  grid,
                  if (_splits.isEmpty)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        onPressed: () => _startSplit(expense, selected),
                        icon: const Icon(Icons.call_split_rounded, size: 20),
                        label: Text(context.l10n.splitAction),
                      ),
                    )
                  else
                    SplitEditor(
                      parts: _splits,
                      main: filtered.where((c) => c.id == selected).firstOrNull,
                      total: _amountController,
                      currency: currency,
                      categories: expense,
                      error: _splitError,
                      onChanged: () => setState(() => _splitError = null),
                    ),
                ],
              );
            },
            loading: () => const SizedBox(
              height: 84,
              child: Center(child: CircularProgressIndicator.adaptive()),
            ),
            error: (error, stackTrace) => SizedBox(
              height: 84,
              child: Center(
                child: TextButton.icon(
                  onPressed: () => ref.invalidate(categoriesProvider),
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(context.l10n.retry),
                ),
              ),
            ),
          ),
        ],
        if (_accountError != null) ...[
          const SizedBox(height: Sp.sm),
          Text(
            _accountError!,
            style: AppTextStyles.caption.copyWith(
              color: FlourishPalette.of(context).danger,
            ),
          ),
        ],
        const SizedBox(height: Sp.lg),
        DatePills(value: _date, onChanged: (d) => setState(() => _date = d)),
        const SizedBox(height: Sp.sm),
        _MoreDetails(
          open: _moreOpen,
          summary: _detailsSummary(context),
          onToggle: () => setState(() => _moreOpen = !_moreOpen),
          children: [
            if (_mode == 'expense' && chosen != null) ...[
              ..._paymentFields(chosen, tint),
              const SizedBox(height: Sp.md),
            ],
            if (_mode == 'expense') ...[
              TextField(
                controller: _merchantController,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  hintText: context.l10n.merchantOptional,
                  prefixIcon: const Icon(Icons.storefront_rounded, size: 20),
                ),
              ),
              const SizedBox(height: Sp.md),
            ],
            TextField(
              controller: _noteController,
              decoration: InputDecoration(
                hintText: context.l10n.addNote,
                prefixIcon: const Icon(Icons.notes_rounded, size: 20),
              ),
              minLines: 1,
              maxLines: 2,
            ),
          ],
        ),
        const SizedBox(height: Sp.lg),
        SubmitButton(
          label: _editing
              ? context.l10n.saveChanges
              : _mode == 'transfer'
              ? context.l10n.transfer
              : _mode == 'expense' && _refund
              ? context.l10n.addRefund
              : _mode == 'expense'
              ? context.l10n.addExpense
              : context.l10n.addIncome,
          color: tint,
          state: _submitState,
          onPressed: _submit,
        ),
      ],
    );
  }

  /// Deletes the edited entry right away and offers undo, the same as
  /// swiping its row.
  Future<void> _delete() async {
    final messenger = ScaffoldMessenger.of(context);
    final l = context.l10n;
    final ledger = ref.read(financialLedgerProvider);
    Haptics.warning();
    try {
      final deleted = await ledger.deleteWithUndo(widget.editing!.id);
      ref.invalidate(transactionsProvider);
      ref.invalidate(accountsProvider);
      if (mounted) Navigator.pop(context);
      messenger.showSnackBar(
        SnackBar(
          content: Text(l.transactionDeleted),
          action: deleted == null
              ? null
              : SnackBarAction(
                  label: l.undo,
                  onPressed: () async {
                    try {
                      await ledger.restore(deleted);
                    } catch (e) {
                      messenger.showSnackBar(
                        SnackBar(content: Text(describeError(e))),
                      );
                    }
                    ref.invalidate(transactionsProvider);
                    ref.invalidate(accountsProvider);
                  },
                ),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(describeError(e))));
    }
  }

  int? _effectiveAccountId(List<Account> accounts) {
    if (accounts.isEmpty) return null;
    final selected = _accountId;
    if (selected != null && accounts.any((account) => account.id == selected)) {
      return selected;
    }
    if (_mode == 'transfer') {
      return _templateId != null ? null : accounts.first.id;
    }
    // One pot: everything else goes to the spending account.
    final pot = ref.read(spendingAccountProvider);
    return pot != null && accounts.any((a) => a.id == pot.id)
        ? pot.id
        : accounts.first.id;
  }

  int? _effectiveDestinationId(List<Account> accounts, int fromAccountId) {
    final destinations = accounts
        .where((account) => account.id != fromAccountId)
        .toList();
    if (destinations.isEmpty) return null;
    final selected = _toAccountId;
    if (selected != null &&
        destinations.any((account) => account.id == selected)) {
      return selected;
    }
    return destinations.first.id;
  }

  /// Adds the first part of a split, after the person picks its category.
  Future<void> _startSplit(List<Category> expense, int? main) async {
    final id = await pickSplitCategory(
      context,
      expense.where((c) => c.id != main).toList(),
    );
    if (id == null || !mounted) return;
    setState(() => _splits.add(SplitDraft(id)));
  }

  /// The split parts as entered, or the reason they cannot be saved.
  (List<SplitPart>, String?) _readSplits(
    int? main,
    Amount? total,
    String currency,
  ) {
    if (!_canSplit || _splits.isEmpty) return (const [], null);
    final parts = <SplitPart>[];
    for (final p in _splits) {
      final category = p.category;
      if (category == null) {
        return (const [], context.l10n.splitMissingCategory);
      }
      final parsed = AmountParser.parse(p.amount.text, currency: currency);
      if (!parsed.isValid) return (const [], parsed.error);
      parts.add((category: category, amount: parsed.value!));
    }
    if (main == null || total == null) return (parts, null);
    final seen = {main};
    var rest = total;
    for (final p in parts) {
      if (!seen.add(p.category)) {
        return (const [], context.l10n.splitDuplicate);
      }
      rest -= p.amount;
    }
    if (rest <= Amount.zero) {
      final name = ref
          .read(pickableCategoriesProvider)
          .valueOrNull
          ?.where((c) => c.id == main)
          .firstOrNull
          ?.displayName;
      return (
        const [],
        context.l10n.splitTooMuch(name ?? context.l10n.category),
      );
    }
    return (parts, null);
  }

  /// Creates a category of [type] from the form and selects it.
  Future<void> _createCategory(String type) async {
    final id = await showSpringBottomSheet<int>(
      context: context,
      builder: (_) => CategoryFormSheet(initialType: type),
    );
    if (id == null || !mounted) return;
    setState(() {
      _categoryId = id;
      _categoryError = null;
    });
  }

  /// Only a category the person picked, or one suggested from the note;
  /// never a silent first-in-list default.
  int? _effectiveCategoryId(List<Category> categories) {
    final selected = _categoryId;
    if (selected != null &&
        categories.any((category) => category.id == selected)) {
      return selected;
    }
    return null;
  }

  /// Categories used in the last 90 days first, most used leading; the
  /// rest keep their usual order.
  List<Category> _byRecentUse(List<Category> categories) {
    final since = DateTime.now().subtract(const Duration(days: 90));
    final uses = <int, int>{};
    for (final t
        in ref.read(transactionsProvider).valueOrNull ??
            const <Transaction>[]) {
      if (t.transactionDate.isAfter(since)) {
        uses[t.categoryId] = (uses[t.categoryId] ?? 0) + 1;
      }
    }
    final order = {
      for (var i = 0; i < categories.length; i++) categories[i].id: i,
    };
    return [...categories]..sort((a, b) {
      final byUse = (uses[b.id] ?? 0).compareTo(uses[a.id] ?? 0);
      return byUse != 0 ? byUse : order[a.id]!.compareTo(order[b.id]!);
    });
  }

  /// What "More details" already holds, shown while it is closed.
  String? _detailsSummary(BuildContext context) {
    final parts = [
      if (_refund) context.l10n.isRefund,
      if (_foreign && _originalCurrency != null) _originalCurrency!,
      if (_merchantController.text.trim().isNotEmpty)
        _merchantController.text.trim(),
      if (_noteController.text.trim().isNotEmpty) _noteController.text.trim(),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// Preselects the account's default card when the account changes.
  void _syncPayment(Account account, List<PaymentInstrument>? instruments) {
    // Wait for the cards to load, or the default would never be picked.
    if (_paymentForAccount == account.id || instruments == null) return;
    _paymentForAccount = account.id;
    final preferred = instruments
        .where((i) => i.accountId == account.id && !i.archived)
        .where((i) => i.isDefault)
        .firstOrNull;
    _instrumentId = preferred?.id;
    _method = preferred?.kind;
    if (_originalCurrency == account.currency) _originalCurrency = null;
  }

  List<Widget> _paymentFields(Account account, Color tint) {
    final loaded = ref.watch(paymentInstrumentsProvider).valueOrNull;
    _syncPayment(account, loaded);
    final instruments = loaded ?? const <PaymentInstrument>[];
    final palette = FlourishPalette.of(context);
    final credit = account.type == 'credit'
        ? ref.watch(creditStatusProvider(account.id)).valueOrNull
        : null;
    final typed = AmountParser.parse(
      _amountController.text,
      currency: account.currency,
    ).value;
    final over = typed == null
        ? null
        : credit?.overAfter(typed, foreign: _foreign && !_refund);
    return [
      FormLabel(context.l10n.paidWith),
      PaidWithChips(
        account: account,
        instruments: instruments,
        instrumentId: _instrumentId,
        method: _method,
        color: tint,
        onChanged: (id, method) => setState(() {
          _instrumentId = id;
          _method = method;
        }),
      ),
      if (over != null)
        Padding(
          padding: const EdgeInsets.only(top: Sp.sm),
          child: Text(
            (over.international
                ? context.l10n.overCardIntlLimit
                : context.l10n.overCardLimit)(
              CurrencyFormatter.format(
                over.by.toDouble(),
                currency: account.currency,
              ),
            ),
            style: AppTextStyles.caption.copyWith(
              color: FlourishPalette.of(context).danger,
            ),
          ),
        ),
      // Whether an entry is a refund, and its original currency, are set
      // when it is recorded.
      if (!_editing)
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: _refund,
          title: Text(context.l10n.isRefund),
          subtitle: Text(context.l10n.isRefundSubtitle),
          onChanged: (v) => setState(() {
            _refund = v;
            if (v) _foreign = false;
          }),
        ),
      if (!_editing && !_refund && account.type != 'cash')
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: _foreign,
          title: Text(context.l10n.paidOtherCurrency),
          subtitle: Text(
            context.l10n.paidOtherCurrencySubtitle(account.currency),
          ),
          onChanged: (v) => setState(() {
            _foreign = v;
            _originalCurrency ??= account.currency == 'USD' ? 'EUR' : 'USD';
          }),
        ),
      if (_foreign && !_refund) ...[
        Row(
          children: [
            SizedBox(
              width: 110,
              child: CurrencyField(
                value: _originalCurrency ?? 'USD',
                label: context.l10n.currency,
                excluded: {account.currency},
                onChanged: (v) {
                  setState(() => _originalCurrency = v);
                  _estimateBooked(account);
                },
              ),
            ),
            const SizedBox(width: Sp.md),
            Expanded(
              child: TextField(
                controller: _originalController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [AmountInputFormatter()],
                decoration: InputDecoration(
                  suffixIcon: AmountCalculatorButton(
                    controller: _originalController,
                    decimalPlaces: CurrencyFormatter.decimalsFor(
                      _originalCurrency ?? 'USD',
                    ),
                    onChanged: (_) {
                      setState(() => _originalError = null);
                      _estimateBooked(account);
                    },
                  ),
                  labelText: context.l10n.priceIn(_originalCurrency ?? ''),
                  errorText: _originalError,
                ),
                onChanged: (_) {
                  setState(() => _originalError = null);
                  _estimateBooked(account);
                },
              ),
            ),
          ],
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: _feeIncluded,
          title: Text(context.l10n.feeIncluded),
          onChanged: (v) => setState(() => _feeIncluded = v),
        ),
        FutureBuilder<Amount>(
          future: _feePercent(account),
          builder: (context, snap) {
            final pct = snap.data ?? Amount.zero;
            final charged = typed ?? Amount.zero;
            final digits = CurrencyFormatter.decimalsFor(account.currency);
            final fee = _feeIncluded
                ? charged -
                      (charged / (Amount.one + pct / Amount('100'))).rounded(
                        digits,
                      )
                : (charged * pct / Amount('100')).rounded(digits);
            String fmt(Amount a) => CurrencyFormatter.format(
              a.toDouble(),
              currency: account.currency,
            );
            return Text(
              pct == Amount.zero
                  ? context.l10n.chargedAmountNote(account.name)
                  : _feeIncluded
                  ? context.l10n.fxFeeInside('$pct', fmt(fee), fmt(charged))
                  : context.l10n.fxFeeOnTop('$pct', fmt(fee), fmt(charged)),
              style: AppTextStyles.caption.copyWith(color: palette.textLow),
            );
          },
        ),
      ],
    ];
  }

  Future<Amount>? _feeFuture;
  Object? _feeKey;

  /// The FX fee for the chosen account and card, fetched once per choice.
  Future<Amount> _feePercent(Account account) {
    final key = (account.id, _instrumentId);
    if (_feeKey != key || _feeFuture == null) {
      _feeKey = key;
      _feeFuture = ref
          .read(financialLedgerProvider)
          .fxFeePercentFor(account, _instrumentId);
    }
    return _feeFuture!;
  }

  /// Prefills what the account was charged from the reference rate until
  /// the person types their own figure.
  Future<void> _estimateBooked(Account account) async {
    final currency = _originalCurrency;
    if (_bookedEdited || currency == null) return;
    final original = AmountParser.parse(
      _originalController.text,
      currency: currency,
    ).value;
    if (original == null) return;
    final converted = await ref
        .read(valuationProvider)
        .convert(original, currency, account.currency, at: _date);
    if (!mounted || converted == null || _bookedEdited) return;
    setState(() {
      _amountController.text =
          '${converted.rounded(CurrencyFormatter.decimalsFor(account.currency))}';
    });
  }

  String? _destinationCurrency(List<Account> accounts, int? fromId) {
    if (fromId == null) return null;
    final toId = _effectiveDestinationId(accounts, fromId);
    return accounts.where((a) => a.id == toId).firstOrNull?.currency;
  }

  Future<void> _submit() async {
    if (_submitState != SubmitState.idle || _confirming) return;
    setState(() {
      _amountError = null;
      _accountError = null;
      _categoryError = null;
      _destinationError = null;
      _feeError = null;
    });

    var accounts = ref.read(accountsProvider).valueOrNull ?? [];
    if (accounts.isEmpty && _mode != 'transfer') {
      // A first entry on a new install: make the spending pot for it.
      try {
        await ensureSpendingAccount(
          ref.read(databaseProvider),
          current: null,
          name: context.l10n.spending,
          currency: ref.read(defaultCurrencyProvider),
        );
        accounts = await ref.read(databaseProvider).getAllAccounts();
      } catch (_) {}
      if (!mounted) return;
    }
    final accountId = _effectiveAccountId(accounts);
    final account = accounts.where((a) => a.id == accountId).firstOrNull;
    final currency = account?.currency ?? '';
    final parsed = AmountParser.parse(
      _amountController.text,
      currency: currency,
    );
    final categories = ref.read(pickableCategoriesProvider).valueOrNull ?? [];
    final filteredCategories = categories
        .where((category) => category.type == _mode)
        .toList();
    final categoryId = _mode == 'transfer'
        ? null
        : _effectiveCategoryId(filteredCategories);
    final toAccountId = accountId == null
        ? null
        : _effectiveDestinationId(accounts, accountId);
    final toCurrency = accounts
        .where((a) => a.id == toAccountId)
        .firstOrNull
        ?.currency;
    bool hasError = false;

    if (!parsed.isValid) {
      setState(() => _amountError = parsed.error);
      hasError = true;
    }
    if (accountId == null) {
      setState(() => _accountError = context.l10n.selectAccountError);
      hasError = true;
    }

    Amount? received, fee;
    if (_mode == 'transfer') {
      if (accounts.length < 2 || toAccountId == null) {
        setState(() => _accountError = context.l10n.selectDestinationError);
        hasError = true;
      }
      if (toAccountId != null && toAccountId == accountId) {
        setState(() => _accountError = context.l10n.sameAccountsError);
        hasError = true;
      }
      if (toCurrency != null && toCurrency != currency) {
        final result = AmountParser.parse(
          _destinationAmountController.text,
          currency: toCurrency,
        );
        if (result.isValid) {
          received = result.value;
        } else {
          setState(() => _destinationError = result.error);
          hasError = true;
        }
      }
      if (_feeController.text.trim().isNotEmpty) {
        final result = AmountParser.parse(
          _feeController.text,
          currency: currency,
          allowZero: true,
        );
        if (result.isValid) {
          fee = result.value;
        } else {
          setState(() => _feeError = result.error);
          hasError = true;
        }
      }
    } else {
      if (categoryId == null) {
        setState(() => _categoryError = context.l10n.selectCategoryError);
        hasError = true;
      }
    }
    final (splits, splitError) = _readSplits(
      categoryId,
      parsed.value,
      currency,
    );
    if (splitError != null) {
      setState(() => _splitError = splitError);
      hasError = true;
    }
    Money? original;
    if (_mode == 'expense' && _foreign && !_refund) {
      final result = AmountParser.parse(
        _originalController.text,
        currency: _originalCurrency ?? '',
      );
      if (!result.isValid || _originalCurrency == null) {
        setState(() {
          _originalError = result.error ?? context.l10n.chooseCurrency;
          _moreOpen = true;
        });
        hasError = true;
      } else {
        original = Money('${result.value}', _originalCurrency!);
      }
    }
    if (hasError) return;
    _confirming = true;
    final confirmed = await confirmFutureDate(context, _date);
    _confirming = false;
    if (!mounted || !confirmed) return;
    final merchant = _mode == 'expense' ? _merchantController.text : null;

    setState(() => _submitState = SubmitState.busy);
    final note = _noteController.text.trim().isEmpty
        ? null
        : _noteController.text.trim();
    try {
      final ledger = ref.read(financialLedgerProvider);
      // The entry and its split are saved together or not at all.
      await ref.read(databaseProvider).transaction(() async {
        int? savedId;
        if (widget.editing case final t?) {
          if (_mode == 'transfer') {
            await ledger.transfer(
              fromAccountId: accountId!,
              toAccountId: toAccountId!,
              amount: parsed.value!,
              received: received,
              fee: fee,
              note: note,
              date: _date,
              editId: _editOutId ?? t.id,
            );
          } else {
            final expenseSide = _mode == 'expense';
            savedId = t.id;
            await ledger.updateCash(
              t.id,
              accountId: accountId!,
              amount: parsed.value!,
              type: _refund ? 'income' : _mode,
              categoryId: categoryId!,
              note: note,
              date: _date,
              expectCurrency: currency,
              instrumentId: Value(expenseSide ? _instrumentId : null),
              paymentMethod: Value(expenseSide ? _method : null),
              merchant: Value(expenseSide ? merchant : null),
            );
          }
        } else if (_mode == 'transfer') {
          await ledger.transfer(
            fromAccountId: accountId!,
            toAccountId: toAccountId!,
            amount: parsed.value!,
            received: received,
            fee: fee,
            note: note,
            date: _date,
            expectCurrency: currency,
          );
        } else if (_mode == 'expense' && _refund) {
          await ledger.recordRefund(
            accountId: accountId!,
            amount: parsed.value!,
            expenseCategoryId: categoryId!,
            instrumentId: _instrumentId,
            merchant: merchant,
            note: note,
            date: _date,
            source: _templateId == null ? 'manual' : 'template',
            sourceRef: _templateId,
            expectCurrency: currency,
          );
        } else if (_mode == 'expense' && original != null) {
          savedId = await ledger.recordPurchase(
            accountId: accountId!,
            amount: parsed.value!,
            categoryId: categoryId!,
            original: original,
            feeIncluded: _feeIncluded,
            instrumentId: _instrumentId,
            paymentMethod: _method,
            merchant: merchant,
            note: note,
            date: _date,
            source: _templateId == null ? 'manual' : 'template',
            sourceRef: _templateId,
            expectCurrency: currency,
          );
        } else {
          savedId = await ledger.recordCash(
            accountId: accountId!,
            amount: parsed.value!,
            type: _mode,
            categoryId: categoryId!,
            note: note,
            date: _date,
            expectCurrency: currency,
            instrumentId: _mode == 'expense' ? _instrumentId : null,
            paymentMethod: _mode == 'expense' ? _method : null,
            merchant: merchant,
            source: _templateId == null ? 'manual' : 'template',
            sourceRef: _templateId,
          );
        }
        // An edit that stops being a split expense drops its parts.
        if (savedId != null && (splits.isNotEmpty || _editing)) {
          await ledger.setSplits(savedId, parsed.value!, splits);
        }
      });

      ref.invalidate(transactionsProvider);
      ref.invalidate(accountsProvider);
      ref.invalidate(categoriesProvider);
      UsageLog.event(_editing ? 'transaction_edit' : 'transaction_add_$_mode');
      if (_templateId != null) UsageLog.event('template_used');
      if (splits.isNotEmpty) UsageLog.event('transaction_split');

      // Let the button morph into a check before the sheet drops away.
      Haptics.success();
      if (!mounted) return;
      setState(() => _submitState = SubmitState.done);
      await Future<void>.delayed(
        Motion.reduced(context)
            ? Duration.zero
            : const Duration(milliseconds: 420),
      );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() => _submitState = SubmitState.idle);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(describeError(e))));
      }
    }
  }
}

/// Old entry point for editing; every edit now uses [AddTransactionSheet].
class EditTransactionSheet extends StatelessWidget {
  final Transaction transaction;
  const EditTransactionSheet({super.key, required this.transaction});

  @override
  Widget build(BuildContext context) =>
      AddTransactionSheet(editing: transaction);
}

/// A row that opens the optional fields; shows what they hold when closed.
class _MoreDetails extends StatelessWidget {
  const _MoreDetails({
    required this.open,
    required this.summary,
    required this.onToggle,
    required this.children,
  });

  final bool open;
  final String? summary;
  final VoidCallback onToggle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = FlourishPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(Rad.md),
          onTap: () {
            Haptics.select();
            onToggle();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: Sp.sm),
            child: Row(
              children: [
                Icon(Icons.tune_rounded, size: 18, color: palette.textLow),
                const SizedBox(width: Sp.sm),
                Text(
                  context.l10n.moreDetails,
                  style: AppTextStyles.bodyMedium.copyWith(
                    color: palette.textHigh,
                  ),
                ),
                const SizedBox(width: Sp.sm),
                Expanded(
                  child: Text(
                    open ? '' : summary ?? context.l10n.moreDetailsHint,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.caption.copyWith(
                      color: palette.textLow,
                    ),
                  ),
                ),
                AnimatedRotation(
                  turns: open ? 0.5 : 0,
                  duration: Motion.of(context, Motion.base),
                  child: Icon(
                    Icons.expand_more_rounded,
                    color: palette.textLow,
                  ),
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: Motion.reduced(context)
              ? const Duration(milliseconds: 1)
              : Motion.base,
          curve: Motion.morph,
          alignment: Alignment.topCenter,
          child: open
              ? Padding(
                  padding: const EdgeInsets.only(top: Sp.sm),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: children,
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

/// Shared entry point for the Add menu and phone-widget action.
class TemplateTransactionSheet extends ConsumerStatefulWidget {
  const TemplateTransactionSheet({super.key});
  @override
  ConsumerState<TemplateTransactionSheet> createState() =>
      _TemplateTransactionSheetState();
}

class _TemplateTransactionSheetState
    extends ConsumerState<TemplateTransactionSheet> {
  TemplateSelection? selection;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final picked = await pickTemplate(context, ref);
      if (!mounted) return;
      if (picked == null) {
        Navigator.pop(context);
        return;
      }
      setState(() => selection = picked);
    });
  }

  @override
  Widget build(BuildContext context) => selection == null
      ? const SizedBox(
          height: 160,
          child: Center(child: Icon(Icons.bookmark_outline_rounded)),
        )
      : AddTransactionSheet(templateSelection: selection);
}
