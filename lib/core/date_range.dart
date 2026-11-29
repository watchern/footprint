/// 轨迹全览的时间周期筛选：纯函数实现，便于单元测试。
///
/// 会话时间以毫秒时间戳存储；筛选以「会话开始时间」落在 [DateTimeRange]
/// 内为准（含边界）。快捷预设统一把结束时间设为当天 23:59:59.999，
/// 保证「本月 / 本年」的最后一天整天的记录都能被选中。
library;

import 'package:flutter/material.dart';

import 'date_text.dart';

DateTime startOfDay(DateTime d) => DateTime(d.year, d.month, d.day);

DateTime endOfDay(DateTime d) =>
    DateTime(d.year, d.month, d.day, 23, 59, 59, 999);

/// 本年：1 月 1 日 00:00 至 12 月 31 日 23:59:59.999
DateTimeRange rangeThisYear(DateTime now) => DateTimeRange(
      start: DateTime(now.year),
      end: DateTime(now.year, 12, 31, 23, 59, 59, 999),
    );

/// 本月：当月 1 日 00:00 至月末 23:59:59.999
DateTimeRange rangeThisMonth(DateTime now) => DateTimeRange(
      start: DateTime(now.year, now.month),
      // 下个月的第 0 天即本月最后一天
      end: endOfDay(DateTime(now.year, now.month + 1, 0)),
    );

/// 本周：周一 00:00 至周日 23:59:59.999（中国习惯周一起始）
DateTimeRange rangeThisWeek(DateTime now) {
  final monday = startOfDay(now).subtract(Duration(days: now.weekday - 1));
  return DateTimeRange(
    start: monday,
    end: endOfDay(monday.add(const Duration(days: 6))),
  );
}

/// 去年：上一自然年 1 月 1 日 00:00 至 12 月 31 日 23:59:59.999
DateTimeRange rangeLastYear(DateTime now) => DateTimeRange(
      start: DateTime(now.year - 1),
      end: DateTime(now.year - 1, 12, 31, 23, 59, 59, 999),
    );

/// 会话开始时间（epoch ms）是否落在筛选范围内（含起止边界）。
bool sessionInRange(int startedAtMs, DateTimeRange range) {
  final t = DateTime.fromMillisecondsSinceEpoch(startedAtMs);
  return !t.isBefore(range.start) && !t.isAfter(range.end);
}

/// 从会话列表中计算默认范围：最早一条记录时间至最晚一条记录时间。
/// 列表不要求已排序；返回 null 表示没有记录。
DateTimeRange? defaultRangeFor(Iterable<int> startedAtMs) {
  int? min, max;
  for (final t in startedAtMs) {
    if (min == null || t < min) min = t;
    if (max == null || t > max) max = t;
  }
  if (min == null || max == null) return null;
  return DateTimeRange(
    start: DateTime.fromMillisecondsSinceEpoch(min),
    end: DateTime.fromMillisecondsSinceEpoch(max),
  );
}

/// 顶部按钮的简短标签：同一天显示到分钟，跨天只显示日期，避免溢出。
String formatRangeLabel(DateTimeRange range) {
  final a = range.start, b = range.end;
  if (a.year == b.year && a.month == b.month && a.day == b.day) {
    return '${formatDateOnly(a)} ${formatClockTime(a)} ~ ${formatClockTime(b)}';
  }
  return '${formatDateOnly(a)} 至 ${formatDateOnly(b)}';
}

/// 底部悬浮条用的紧凑标签：同一年只显示月日，跨年带两位年份。
String formatRangeLabelCompact(DateTimeRange range) {
  final a = range.start, b = range.end;
  String md(DateTime d) =>
      '${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';
  if (a.year == b.year && a.month == b.month && a.day == b.day) {
    return '${md(a)} ${formatClockTime(a)}-${formatClockTime(b)}';
  }
  if (a.year == b.year) return '${md(a)}-${md(b)}';
  final ya = (a.year % 100).toString().padLeft(2, '0');
  final yb = (b.year % 100).toString().padLeft(2, '0');
  return '$ya/${md(a)}-$yb/${md(b)}';
}
