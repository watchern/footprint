import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/core/date_range.dart';

void main() {
  group('时间周期筛选', () {
    final now = DateTime(2026, 11, 28, 15, 42);

    test('本年覆盖全年', () {
      final r = rangeThisYear(now);
      expect(r.start, DateTime(2026, 1, 1));
      expect(r.end, DateTime(2026, 12, 31, 23, 59, 59, 999));
    });

    test('本月覆盖月末最后一天整天', () {
      final r = rangeThisMonth(DateTime(2026, 2, 10));
      expect(r.start, DateTime(2026, 2, 1));
      expect(r.end, DateTime(2026, 2, 28, 23, 59, 59, 999));
      expect(rangeThisMonth(DateTime(2028, 2, 1)).end,
          DateTime(2028, 2, 29, 23, 59, 59, 999));
    });

    test('本周以周一为起始、周日为结束', () {
      final r = rangeThisWeek(now); // 2026-11-28 是周六
      expect(r.start, DateTime(2026, 11, 23));
      expect(r.end, DateTime(2026, 11, 29, 23, 59, 59, 999));
      final sunday = rangeThisWeek(DateTime(2026, 11, 29));
      expect(sunday.start, r.start);
      expect(sunday.end, r.end);
    });

    test('去年是上一个自然年', () {
      final r = rangeLastYear(now);
      expect(r.start, DateTime(2025, 1, 1));
      expect(r.end, DateTime(2025, 12, 31, 23, 59, 59, 999));
    });

    test('会话开始时间筛选含边界', () {
      final r = DateTimeRange(
        start: DateTime(2026, 11, 1),
        end: DateTime(2026, 11, 30, 23, 59, 59, 999),
      );
      expect(sessionInRange(DateTime(2026, 11, 1).millisecondsSinceEpoch, r),
          isTrue);
      expect(
          sessionInRange(
              DateTime(2026, 11, 30, 23, 59, 59, 999).millisecondsSinceEpoch, r),
          isTrue);
      expect(sessionInRange(DateTime(2026, 10, 31, 23, 59).millisecondsSinceEpoch, r),
          isFalse);
      expect(sessionInRange(DateTime(2026, 12, 1).millisecondsSinceEpoch, r),
          isFalse);
    });

    test('默认范围取最早与最晚记录，与输入顺序无关', () {
      final t1 = DateTime(2026, 3, 1, 8).millisecondsSinceEpoch;
      final t2 = DateTime(2026, 8, 9, 17).millisecondsSinceEpoch;
      final t3 = DateTime(2026, 11, 28, 9).millisecondsSinceEpoch;
      final r = defaultRangeFor([t3, t1, t2])!;
      expect(r.start, DateTime.fromMillisecondsSinceEpoch(t1));
      expect(r.end, DateTime.fromMillisecondsSinceEpoch(t3));
      expect(defaultRangeFor([]), isNull);
    });

    test('顶部标签：跨天显示日期、同一天显示时分', () {
      expect(
          formatRangeLabel(DateTimeRange(
              start: DateTime(2026, 11, 1, 8), end: DateTime(2026, 11, 30, 18))),
          '2026-11-01 至 2026-11-30');
      expect(
          formatRangeLabel(DateTimeRange(
              start: DateTime(2026, 11, 28, 8, 5),
              end: DateTime(2026, 11, 28, 18, 30))),
          '2026-11-28 08:05 ~ 18:30');
    });

    test('底部紧凑标签：同年省略年份、跨年带两位年份', () {
      expect(
          formatRangeLabelCompact(DateTimeRange(
              start: DateTime(2026, 11, 1, 8), end: DateTime(2026, 11, 30, 18))),
          '11/01-11/30');
      expect(
          formatRangeLabelCompact(DateTimeRange(
              start: DateTime(2026, 11, 28, 8, 5),
              end: DateTime(2026, 11, 28, 18, 30))),
          '11/28 08:05-18:30');
      expect(
          formatRangeLabelCompact(DateTimeRange(
              start: DateTime(2025, 12, 1), end: DateTime(2026, 1, 31))),
          '25/12/01-26/01/31');
    });

    test('endOfDay 保留毫秒便于包含当天最后一刻', () {
      expect(endOfDay(DateTime(2026, 1, 2, 6)),
          DateTime(2026, 1, 2, 23, 59, 59, 999));
    });
  });
}
