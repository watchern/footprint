import 'models.dart';

/// 轨迹采样判定：记录期间拿到的每一个「新的定位」都应该入库。
///
/// 只做两类必要的去重：
/// 1. 时间戳倒退（系统缓存的旧定位）不记录，避免轨迹折返；
/// 2. 与上一个点「时间戳 + 坐标」完全一致（同一份定位被流和定时采样重复送入）不记录。
///
/// 不再按「位移 < 1 米且速度 < 0.5 m/s」过滤：那会把静止或慢速时的几乎所有点丢掉，
/// 导致一次记录只剩开始/结束两三个点，无法绘制轨迹。
bool shouldRecordPoint(TrackPoint? last, TrackPoint next) {
  if (last == null) return true;
  if (next.ts < last.ts) return false;
  if (next.ts == last.ts && next.lat == last.lat && next.lng == last.lng) {
    return false;
  }
  return true;
}
