import 'package:flutter_test/flutter_test.dart';
import 'package:tomatolog/models/time_log.dart';
import 'package:tomatolog/services/log_csv.dart';

void main() {
  TimeLog log({
    required String id,
    required DateTime startedAt,
    int actualSeconds = 1500,
    LogStatus status = LogStatus.completed,
    String? note,
  }) => TimeLog(
    id: id,
    categoryId: 'c1',
    startedAt: startedAt,
    endedAt: startedAt.add(Duration(seconds: actualSeconds)),
    plannedSeconds: 1500,
    actualSeconds: actualSeconds,
    status: status,
    note: note,
  );

  test('writes newest first with a BOM and quoted cells', () {
    final csv = buildLogsCsv([
      log(id: 'a', startedAt: DateTime(2024, 3, 5, 9, 7), note: '读书, 记笔记'),
      log(
        id: 'b',
        startedAt: DateTime(2024, 3, 5, 14, 30),
        actualSeconds: 90,
        status: LogStatus.interrupted,
        note: '含"引号"',
      ),
    ], (_) => '工作 / 深度工作');

    final lines = csv.split('\n').where((line) => line.isNotEmpty).toList();
    expect(csv.startsWith('\uFEFF'), isTrue);
    expect(lines, hasLength(3));
    expect(lines.first, contains('日期,开始,结束,时长(分钟),分类,状态,备注'));
    expect(lines[1], contains('2024-03-05,14:30,14:31,1.5,工作 / 深度工作,已中断'));
    expect(lines[1], contains('"含""引号"""'));
    expect(lines[2], contains('2024-03-05,09:07,09:32,25.0'));
    expect(lines[2], contains('"读书, 记笔记"'));
  });

  test('keeps empty notes as an empty last cell', () {
    final csv = buildLogsCsv([
      log(id: 'a', startedAt: DateTime(2024, 1, 1, 8)),
    ], (_) => '工作');
    expect(csv.trim().split('\n').last.endsWith(',已完成,'), isTrue);
  });
}
