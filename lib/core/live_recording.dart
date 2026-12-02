/// 「边记录边保存」的纯逻辑：统计口径与保留规则。
///
/// 记录期间轨迹点分批写入实时缓冲表，停止时统一并入会话表；
/// 若进程中途被系统杀死，下次启动可用同一套口径把缓冲里的点恢复成一条完整记录。
library;

import 'geo.dart';
import 'models.dart';

/// 实时记录缓冲中的会话信息。
class LiveSession {
  final String type;
  final int startedAt;

  const LiveSession({required this.type, required this.startedAt});
}

/// 由轨迹点序列计算出的会话统计。
class LiveStats {
  final int pointCount;
  final double distance;
  final int duration;
  final double maxSpeed;

  const LiveStats({
    required this.pointCount,
    required this.distance,
    required this.duration,
    required this.maxSpeed,
  });

  double get avgSpeed => duration > 0 ? distance / duration : 0;
}

/// 由轨迹点序列计算统计，口径与正常停止记录时完全一致。
///
/// [endedAt] 为空时取最后一个点的时间戳——这正是「进程被杀」场景下的结束时间。
LiveStats computeLiveStats(
  List<TrackPoint> points, {
  required int startedAt,
  int? endedAt,
}) {
  if (points.isEmpty) {
    return const LiveStats(pointCount: 0, distance: 0, duration: 0, maxSpeed: 0);
  }
  var distance = 0.0;
  var maxSpeed = 0.0;
  for (var i = 1; i < points.length; i++) {
    final a = points[i - 1];
    final b = points[i];
    distance += haversine(a.lat, a.lng, b.lat, b.lng);
  }
  // 最高速统计所有点（含第一个点），与记录过程中实时统计的口径一致
  for (final p in points) {
    if (p.speed > maxSpeed) maxSpeed = p.speed;
  }
  final end = endedAt ?? points.last.ts;
  final durationMs = end - startedAt;
  final duration = durationMs > 0 ? durationMs ~/ 1000 : 0;
  return LiveStats(
    pointCount: points.length,
    distance: distance,
    duration: duration,
    maxSpeed: maxSpeed,
  );
}

/// 这段实时记录是否值得保留成一条正式记录。
///
/// 规则与正常停止记录一致：点数不足、时长无效或累计里程为 0 的都不保存。
bool shouldKeepLive(LiveStats stats) =>
    stats.pointCount >= 2 && stats.distance > 0 && stats.duration > 0;
