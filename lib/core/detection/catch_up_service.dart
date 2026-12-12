import 'package:drift/drift.dart';

import '../../data/database/database.dart';
import 'detection_service.dart';
import 'message_splitter.dart';
import 'parsed_payment.dart';
import 'payment_parser.dart';

/// A detected payment from the catch-up window that seems to be in the
/// ledger already, and the entry it matches.
typedef AlreadyRecorded = ({DetectedPayment payment, int? transactionId});

/// What a catch-up found in a batch of alerts.
class CatchUpResult {
  const CatchUpResult({
    required this.missing,
    required this.already,
    required this.older,
    required this.ignored,
    this.repeated = 0,
  });

  /// Payments that are not in Flourish yet, waiting in the inbox.
  final List<DetectedPayment> missing;

  /// Payments that match an entry already in Flourish.
  final List<AlreadyRecorded> already;

  /// Alerts dated before the window, left out.
  final int older;

  /// Codes, offers, declines and notices.
  final int ignored;

  /// Alerts Flourish had already received (same text pasted again).
  final int repeated;

  int get total => missing.length + already.length + older + ignored + repeated;
}

/// "Catch up on the last 7 days": runs pasted alerts through detection and
/// keeps only payments that are not in the ledger yet.
class CatchUpService {
  CatchUpService(this.detection);
  final DetectionService detection;
  AppDatabase get db => detection.db;

  static const window = Duration(days: 7);

  static DateTime since(DateTime now) =>
      DateTime(now.year, now.month, now.day).subtract(window);

  Future<CatchUpResult> fromText(
    String text, {
    DateTime? now,
    String source = 'catch_up',
  }) {
    final clock = now ?? DateTime.now();
    return _check(
      [
        for (final message in MessageSplitter.split(text))
          RawMessage(text: message, receivedAt: clock, source: source),
      ],
      clock: clock,
      from: since(clock),
      pasted: true,
    );
  }

  /// The start of a window of [days] days ending today.
  static DateTime sinceDays(DateTime now, int days) =>
      DateTime(now.year, now.month, now.day - days);

  /// Checks messages read from the phone's inbox: each carries the time it
  /// arrived, and one already scanned before is offered again while it
  /// waits for an answer.
  Future<CatchUpResult> fromMessages(
    List<RawMessage> messages, {
    required DateTime from,
    DateTime? now,
  }) =>
      _check(messages, clock: now ?? DateTime.now(), from: from, pasted: false);

  Future<CatchUpResult> _check(
    List<RawMessage> messages, {
    required DateTime clock,
    required DateTime from,
    required bool pasted,
  }) async {
    final missing = <DetectedPayment>[];
    final already = <AlreadyRecorded>[];
    var older = 0, ignored = 0, repeated = 0;
    // Each ledger entry accounts for one alert at most: two 45 EGP coffees
    // and one entered by hand leave one missing.
    final used = <int>{};
    final shown = <int>{};

    for (final raw in messages) {
      final parsed = PaymentMessageParser.parse(raw);
      if (parsed.ignored) {
        ignored++;
        continue;
      }
      final at = parsed.occurredAt ?? clock;
      // The parser falls back to the paste time when the alert has no date,
      // so an undated alert could be from any day in the window.
      final dated =
          !pasted || (parsed.occurredAt != null && parsed.occurredAt != clock);
      if (at.isBefore(from)) {
        older++;
        continue;
      }
      var row = await detection.ingest(raw);
      if (row == null && !pasted) {
        // Scanned before: still waiting, offer it again.
        final earlier = await detection.known(raw);
        if (earlier != null && earlier.status == 'pending') row = earlier;
      }
      if (row == null) {
        repeated++;
        continue;
      }
      final windowFrom = dated ? at.subtract(const Duration(days: 1)) : from;
      final windowTo = dated ? at.add(const Duration(days: 1)) : clock;
      final match = await _ledgerMatch(
        row,
        parsed,
        from: windowFrom,
        to: windowTo,
        used: used,
      );
      if (match != null) {
        used.add(match);
        already.add((payment: row, transactionId: match));
        continue;
      }
      // Waiting in the inbox from an earlier paste or notification: offer
      // that one instead of keeping a second copy.
      final waiting = row.duplicateOfId != null
          ? await detection.get(row.duplicateOfId!)
          : await _waitingTwin(row, from: windowFrom, to: windowTo);
      if (waiting != null && waiting.status == 'pending') {
        if (row.status == 'pending') await detection.dismiss(row.id);
        if (shown.add(waiting.id)) missing.add(waiting);
        continue;
      }
      if (shown.add(row.id)) missing.add(row);
    }
    return CatchUpResult(
      missing: missing,
      already: already,
      older: older,
      ignored: ignored,
      repeated: repeated,
    );
  }

  /// An entry already in the ledger for this payment: same type and amount,
  /// in its account (or, when the account is unknown, any account of its
  /// currency), between [from] and [to], and not matched to another alert.
  Future<int?> _ledgerMatch(
    DetectedPayment row,
    ParsedPayment p, {
    required DateTime from,
    required DateTime to,
    required Set<int> used,
  }) async {
    if (p.amount == null) return null;
    final type = p.kind == 'refund' ? 'income' : p.direction;
    final rows = await db
        .customSelect(
          'SELECT t.id FROM transactions t JOIN accounts a ON a.id = t.account_id '
          'WHERE t.type = ? AND ABS(t.amount - ?) < 0.005 '
          'AND (? IS NULL OR t.account_id = ?) '
          'AND (? IS NOT NULL OR ? IS NULL OR a.currency = ?) '
          'AND t.transaction_date BETWEEN ? AND ? '
          'ORDER BY t.transaction_date DESC',
          variables: [
            Variable(type),
            Variable(p.amount!.toDouble()),
            Variable(row.accountId),
            Variable(row.accountId),
            Variable(row.accountId),
            Variable(p.currency),
            Variable(p.currency),
            Variable(from),
            Variable(to),
          ],
        )
        .get();
    for (final r in rows) {
      final id = r.read<int>('id');
      if (!used.contains(id)) return id;
    }
    return null;
  }

  /// An earlier pending alert for the same payment (same amount, direction
  /// and shop) in the window.
  Future<DetectedPayment?> _waitingTwin(
    DetectedPayment row, {
    required DateTime from,
    required DateTime to,
  }) async {
    final candidates =
        await (db.select(db.detectedPayments)..where(
              (d) =>
                  d.id.isNotValue(row.id) &
                  d.status.equals('pending') &
                  d.amount.equalsNullable(row.amount) &
                  d.direction.equals(row.direction),
            ))
            .get();
    String norm(String? m) => (m ?? '').toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9\u0600-\u06ff]+'),
      '',
    );
    for (final c in candidates) {
      final at = c.occurredAt ?? c.receivedAt;
      if (at.isBefore(from.subtract(const Duration(days: 1))) ||
          at.isAfter(to.add(const Duration(days: 1)))) {
        continue;
      }
      if (row.merchant != null &&
          c.merchant != null &&
          norm(row.merchant) != norm(c.merchant)) {
        continue;
      }
      return c;
    }
    return null;
  }

  /// Marks payments the person agrees are already recorded, so they leave
  /// the inbox without adding anything.
  Future<void> markRecorded(Iterable<AlreadyRecorded> rows) async {
    for (final r in rows) {
      if (r.transactionId != null) {
        await detection.link(r.payment.id, r.transactionId!);
      } else {
        await detection.dismiss(r.payment.id);
      }
    }
  }
}
