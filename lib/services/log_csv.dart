import '../models/time_log.dart';
import '../ui/ui_helpers.dart';

/// Builds a CSV document for [logs], newest first.
///
/// [categoryName] resolves the display path for a log, keeping this module free
/// of controller lookups. The result starts with a UTF-8 BOM so Excel on
/// Windows opens it without mangling Chinese.
String buildLogsCsv(
  List<TimeLog> logs,
  String Function(TimeLog log) categoryName,
) {
  final buffer = StringBuffer('\uFEFF');
  buffer.writeln('日期,开始,结束,时长(分钟),分类,状态,备注');
  final sorted = [...logs]..sort((a, b) => b.startedAt.compareTo(a.startedAt));
  for (final log in sorted) {
    final start = log.startedAt.toLocal();
    final end = log.endedAt.toLocal();
    final startDate = _csvDate(start);
    final endDate = _csvDate(end);
    buffer.writeln(
      [
        startDate,
        '${twoDigits(start.hour)}:${twoDigits(start.minute)}',
        '${startDate == endDate ? '' : '$endDate '}'
            '${twoDigits(end.hour)}:${twoDigits(end.minute)}',
        (log.actualSeconds / 60).toStringAsFixed(1),
        categoryName(log),
        logStatusLabel(log.status),
        log.note ?? '',
      ].map(_csvCell).join(','),
    );
  }
  return buffer.toString();
}

String _csvDate(DateTime date) =>
    '${date.year}-${twoDigits(date.month)}-${twoDigits(date.day)}';

/// Quoted when needed, and prefixed with a quote mark when it starts with a
/// character Excel would treat as a formula.
String _csvCell(String value) {
  var cell = value;
  if (RegExp(r'^[\s\uFEFF]*[=+@-]').hasMatch(cell)) {
    cell = "'$cell";
  }
  return cell.contains(RegExp(r'[",\r\n]'))
      ? '"${cell.replaceAll('"', '""')}"'
      : cell;
}
