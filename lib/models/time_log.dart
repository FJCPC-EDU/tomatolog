enum LogStatus { completed, interrupted, manuallyAdded }

enum LogKind { focus, interval }

class TimeLog {
  const TimeLog({
    required this.id,
    required this.categoryId,
    required this.startedAt,
    required this.endedAt,
    required this.plannedSeconds,
    required this.actualSeconds,
    required this.status,
    this.kind = LogKind.focus,
    this.note,
  });

  final String id;
  final String categoryId;
  final DateTime startedAt;
  final DateTime endedAt;
  final int plannedSeconds;
  final int actualSeconds;
  final LogStatus status;
  final LogKind kind;
  final String? note;

  Map<String, Object?> toJson() => {
    'id': id,
    'categoryId': categoryId,
    'startedAt': startedAt.toIso8601String(),
    'endedAt': endedAt.toIso8601String(),
    'plannedSeconds': plannedSeconds,
    'actualSeconds': actualSeconds,
    'status': status.name,
    'kind': kind.name,
    'note': note,
  };

  factory TimeLog.fromJson(Map<String, Object?> json) {
    return TimeLog(
      id: json['id']! as String,
      categoryId: json['categoryId']! as String,
      startedAt: DateTime.parse(json['startedAt']! as String),
      endedAt: DateTime.parse(json['endedAt']! as String),
      plannedSeconds: json['plannedSeconds']! as int,
      actualSeconds: json['actualSeconds']! as int,
      status: LogStatus.values.byName(json['status']! as String),
      kind: LogKind.values.byName((json['kind'] as String?) ?? 'focus'),
      note: json['note'] as String?,
    );
  }

  /// Seconds of this session that fall inside the local [start, end) window.
  ///
  /// A session running past midnight is split by wall-clock share instead of
  /// loading the whole span onto the day it started, so daily totals and plan
  /// completion follow the calendar the user sees. Pauses are spread
  /// proportionally, which stays exact for sessions that were never paused.
  int secondsInRange(DateTime start, DateTime end) {
    if (actualSeconds <= 0) return 0;
    final from = startedAt.toLocal();
    final to = endedAt.toLocal();
    if (!to.isAfter(from)) return 0;
    if (!from.isBefore(start) && !to.isAfter(end)) return actualSeconds;
    final lo = from.isAfter(start) ? from : start;
    final hi = to.isBefore(end) ? to : end;
    if (!hi.isAfter(lo)) return 0;
    // Adjacent windows must use the same rounded value at their shared edge.
    final span = to.difference(from).inMicroseconds;
    int cumulative(DateTime edge) =>
        (edge.difference(from).inMicroseconds / span * actualSeconds).round();
    return cumulative(hi) - cumulative(lo);
  }

  /// Seconds inside the local calendar day that contains [day].
  int secondsOnDay(DateTime day) {
    final local = day.toLocal();
    final start = DateTime(local.year, local.month, local.day);
    return secondsInRange(
      start,
      DateTime(local.year, local.month, local.day + 1),
    );
  }

  /// Local days this session touches, oldest first; always its start day.
  List<DateTime> get spannedDays {
    final from = startedAt.toLocal();
    final to = endedAt.toLocal();
    final days = <DateTime>[];
    var cursor = DateTime(from.year, from.month, from.day);
    if (!to.isAfter(from)) return [cursor];
    // A stopped session is capped at 24h, so this normally yields one or two
    // days; the guard only keeps a hand-edited range from looping forever.
    while (cursor.isBefore(to) && days.length < 400) {
      days.add(cursor);
      cursor = DateTime(cursor.year, cursor.month, cursor.day + 1);
    }
    return days;
  }
}
