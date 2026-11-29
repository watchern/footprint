import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'db.dart';
import 'geo.dart';
import 'models.dart';
import 'track_sampling.dart';

enum TrackState { idle, recording }

/// 运动记录控制器：GPS 采集 → 本地计算距离/速度 → 停止时一次性写入 SQLite。
///
/// 位置数据来自全局唯一的 [LocationProvider]，本控制器只负责采样与落库。
/// 无任何网络上传。
class Tracker extends ChangeNotifier {
  TrackState state = TrackState.idle;
  String? type;
  DateTime? startTime;
  final List<TrackPoint> points = [];
  double distance = 0;
  double maxSpeed = 0;

  /// 最新一个点（WGS-84 原始坐标）。坐标系转换由渲染层按底图源决定，此处不做纠偏。
  List<double>? currentWgs;
  double? currentSpeed;

  StreamSubscription<Position>? _sub;

  /// 每秒主动读取最新定位的兜底定时器：
  /// 即使系统因省电策略未按 1Hz 下发流事件，也能按秒采样一次。
  Timer? _sampleTimer;
  Position? Function()? _currentPosition;

  /// 每次成功保存一条记录后 +1，供时间轴页等监听数据变化
  int _revision = 0;

  /// 记录中切换运动方式：同步更新本次会话的类型（未记录时由页面持有选择）。
  void changeType(String t) {
    if (state != TrackState.recording || type == t) return;
    type = t;
    notifyListeners();
  }

  /// 数据版本号（保存新记录后递增）
  int get revision => _revision;

  /// 通知外部数据已变化（例如记录被保存/删除），供页面监听刷新
  void markDataChanged() {
    _revision++;
    notifyListeners();
  }

  int get elapsedSeconds =>
      startTime == null ? 0 : DateTime.now().difference(startTime!).inSeconds;

  double get avgSpeed => elapsedSeconds > 0 ? distance / elapsedSeconds : 0;

  /// 开始记录。位置由 [LocationProvider] 的全局流提供。
  ///
  /// [firstFix] 为开始时已有的定位，立即作为轨迹起点写入，避免短记录没有起点。
  Future<bool> start(String t, {Position? firstFix}) async {
    type = t;
    startTime = DateTime.now();
    points.clear();
    distance = 0;
    maxSpeed = 0;
    state = TrackState.recording;
    if (firstFix != null) _onPosition(firstFix);
    await WakelockPlus.enable();
    notifyListeners();
    return true;
  }

  /// 绑定位置流，并启动每秒采样兜底。
  ///
  /// [currentPosition] 返回全局定位服务当前持有的最新定位；
  /// 定时器重复读到同一份定位时会被去重，不会写入重复点。
  void attachLocationStream(
    Stream<Position> stream, {
    Position? Function()? currentPosition,
  }) {
    _sub?.cancel();
    _sub = stream.listen(_onPosition, onError: (_) {});
    _currentPosition = currentPosition;
    _sampleTimer?.cancel();
    _sampleTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (state != TrackState.recording) return;
      final p = _currentPosition?.call();
      if (p != null) _onPosition(p);
    });
  }

  void detachLocationStream() {
    _sub?.cancel();
    _sub = null;
    _sampleTimer?.cancel();
    _sampleTimer = null;
    _currentPosition = null;
  }

  void _onPosition(Position p) {
    if (state != TrackState.recording) return;
    final speed = (p.speed.isNaN || p.speed < 0) ? 0.0 : p.speed;
    if (p.latitude.isNaN || p.longitude.isNaN) return;
    final pt = TrackPoint(
      sessionId: 0, // 停止时统一回填
      lat: p.latitude,
      lng: p.longitude,
      ts: p.timestamp.millisecondsSinceEpoch,
      speed: speed,
      altitude: p.altitude.isNaN ? 0 : p.altitude,
    );
    final last = points.isEmpty ? null : points.last;
    if (!shouldRecordPoint(last, pt)) return;
    if (last != null) {
      distance += haversine(last.lat, last.lng, pt.lat, pt.lng);
    }
    points.add(pt);
    if (speed > maxSpeed) maxSpeed = speed;
    currentWgs = [pt.lat, pt.lng];
    currentSpeed = speed;
    notifyListeners();
  }

  /// 判断本次记录是否值得落库：点数足够、时长有效、且有实际里程。
  /// 抽成纯函数便于测试「原地不动（0 米）不保存」的规则。
  static bool shouldSave({
    required int pointCount,
    required double distanceMeters,
    required int durationSeconds,
    required bool hasStart,
  }) =>
      hasStart && pointCount >= 2 && distanceMeters > 0 && durationSeconds > 0;

  /// 停止并落库。返回保存后的 Session；点数不足或累计里程为 0 时返回 null。
  Future<Session?> stop() async {
    // 停止前再采一次最新定位，避免轨迹终点漏在最后一个采样周期之外。
    final lastKnown = _currentPosition?.call();
    if (lastKnown != null) _onPosition(lastKnown);
    detachLocationStream();
    await WakelockPlus.disable();
    state = TrackState.idle;
    final t = type ?? 'walk';
    final start = startTime;
    final pts = List<TrackPoint>.from(points);
    final dist = distance;
    final maxSp = maxSpeed;

    // 无论是否落库，都先无条件重置本次记录状态，
    // 否则「零里程不保存」时残留的距离/点数会污染下一次记录。
    type = null;
    startTime = null;
    currentWgs = null;
    currentSpeed = null;
    points.clear();
    distance = 0;
    maxSpeed = 0;
    notifyListeners();

    // 点数不足、时长无效、累计里程为 0（原地未移动）都不保存
    final ended = DateTime.now();
    final dur = start == null ? 0 : ended.difference(start).inSeconds;
    if (!shouldSave(
      pointCount: pts.length,
      distanceMeters: dist,
      durationSeconds: dur,
      hasStart: start != null,
    )) {
      return null;
    }
    final s = Session(
      type: t,
      startedAt: start!.millisecondsSinceEpoch,
      endedAt: ended.millisecondsSinceEpoch,
      distance: dist,
      duration: dur,
      maxSpeed: maxSp,
      avgSpeed: dist / dur,
      pointCount: pts.length,
    );
    final saved = await AppDb.insertSession(s, pts);
    _revision++;
    notifyListeners();
    return saved;
  }

  /// 放弃本次记录（不落库）
  Future<void> discard() async {
    detachLocationStream();
    await WakelockPlus.disable();
    state = TrackState.idle;
    type = null;
    startTime = null;
    currentWgs = null;
    currentSpeed = null;
    points.clear();
    distance = 0;
    maxSpeed = 0;
    notifyListeners();
  }

  @override
  void dispose() {
    detachLocationStream();
    WakelockPlus.disable();
    super.dispose();
  }
}
