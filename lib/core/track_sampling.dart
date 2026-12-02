import 'models.dart';

/// 轨迹采样判定：按最小时间间隔抽取定位，密度约为原来的二分之一。
///
/// 过滤规则：
/// 1. 时间戳倒退（系统缓存的旧定位）不记录，避免轨迹折返；
/// 2. 与上一个点「时间戳 + 坐标」完全一致（同一份定位被流和定时采样重复送入）不记录；
/// 3. 距上一个已记录点不足 [kMinSampleIntervalMs] 的定位不记录（约 0.5Hz）。
///
/// 不再按「位移 < 1 米且速度 < 0.5 m/s」过滤：那会把静止或慢速时的几乎所有点丢掉，
/// 导致一次记录只剩开始/结束两三个点，无法绘制轨迹。
/// 停止时会以 [force] 强制补采终点，避免最后一段轨迹缺失。
const int kMinSampleIntervalMs = 2000;

bool shouldRecordPoint(TrackPoint? last, TrackPoint next, {bool force = false}) {
  if (last == null) return true;
  if (next.ts < last.ts) return false;
  if (next.ts == last.ts && next.lat == last.lat && next.lng == last.lng) {
    return false;
  }
  if (!force && next.ts - last.ts < kMinSampleIntervalMs) return false;
  return true;
}
