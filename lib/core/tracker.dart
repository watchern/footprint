import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'db.dart';
import 'geo.dart';
import 'live_recording.dart';
import 'models.dart';
import 'recording_service.dart';
import 'track_sampling.dart';

enum TrackState { idle, recording }

/// 运动记录控制器：GPS 采集 → 本地计算距离/速度 → 边记录边落库。
///
/// 位置数据来自全局唯一的 [LocationProvider]，本控制器只负责采样与落库。
/// 无任何网络上传。
///
/// ## 为什么「边记录边保存」
///
/// 之前所有轨迹点只存在内存里，停止时才一次性入库。若进程在记录途中被系统
/// 杀死，这次记录会全部丢失。现在采集到的点会分批写入实时缓冲表，
/// 停止时统一并入会话表；进程被杀时下次启动可从缓冲中把已采集的点恢复成一条记录。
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

  /// 尚未写入实时缓冲的点（内存中已有点的尾部）
  final List<TrackPoint> _pendingPoints = [];

  /// 实时缓冲的累计写入时间，用于节流
  DateTime? _lastFlushAt;

  /// 落盘串行队列：保证写入顺序，且停止时可以等待在途写入完成，
  /// 避免出现「点写进已被清空的缓冲」这种竞态。
  Future<void> _flushChain = Future.value();

  /// 上次因进程被杀而恢复出来的记录（供界面提示）
  Session? _recoveredSession;

  /// 记录中切换运动方式：同步更新本次会话的类型（未记录时由页面持有选择）。
  void changeType(String t) {
    if (state != TrackState.recording || type == t) return;
    type = t;
    notifyListeners();
  }

  /// 数据版本号（保存新记录后递增）
  int get revision => _revision;

  /// 因进程被杀而恢复出来的记录；界面提示一次后调用 [acknowledgeRecovery] 清除。
  Session? get recoveredSession => _recoveredSession;

  void acknowledgeRecovery() {
    if (_recoveredSession == null) return;
    _recoveredSession = null;
    notifyListeners();
  }

  /// 通知外部数据已变化（例如记录被保存/删除），供页面监听刷新
  void markDataChanged() {
    _revision++;
    notifyListeners();
  }

  int get elapsedSeconds =>
      startTime == null ? 0 : DateTime.now().difference(startTime!).inSeconds;

  double get avgSpeed => elapsedSeconds > 0 ? distance / elapsedSeconds : 0;

  /// 启动时检查是否有上次未完成的记录（进程被系统杀死）。
  ///
  /// 若缓冲中已有足够的点，就把它恢复成一条正式记录，避免用户丢失轨迹。
  Future<void> recoverIfNeeded() async {
    final meta = await AppDb.liveSession();
    if (meta == null) return;
    final pts = await AppDb.livePoints();
    if (pts.isEmpty) {
      await AppDb.clearLiveSession();
      return;
    }
    final stats = computeLiveStats(pts, startedAt: meta.startedAt);
    if (!shouldKeepLive(stats)) {
      await AppDb.clearLiveSession();
      return;
    }
    final saved = await AppDb.commitLiveSession();
    if (saved != null) {
      _recoveredSession = saved;
      _revision++;
      notifyListeners();
    }
  }

  /// 开始记录。位置由 [LocationProvider] 的全局流提供。
  ///
  /// [firstFix] 为开始时已有的定位，立即作为轨迹起点写入，避免短记录没有起点。
  Future<bool> start(String t, {Position? firstFix}) async {
    type = t;
    startTime = DateTime.now();
    points.clear();
    _pendingPoints.clear();
    _lastFlushAt = null;
    distance = 0;
    maxSpeed = 0;
    state = TrackState.recording;

    // 先建好实时缓冲的会话元信息：即便进程立刻被杀，也能知道这条记录属于谁。
    await AppDb.beginLiveSession(
      type: t,
      startedAt: startTime!.millisecondsSinceEpoch,
    );

    if (firstFix != null) _onPosition(firstFix);
    await WakelockPlus.enable();
    // 前台服务保活：进程拿到前台优先级，切后台/锁屏也不会被系统回收
    await RecordingService.requestNotificationPermission();
    await RecordingService.start(
      title: '正在记录 · ${typeNameOf(t)}',
      text: '0 分钟 · 0.00 km',
    );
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
      _tickNotify();
    });
  }

  void detachLocationStream() {
    _sub?.cancel();
    _sub = null;
    _sampleTimer?.cancel();
    _sampleTimer = null;
    _currentPosition = null;
  }

  /// 通知栏计时：每 5 秒刷新一次常驻通知的时长与里程。
  int _notifyTick = 0;

  void _tickNotify() {
    _notifyTick++;
    if (_notifyTick % 5 != 0) return;
    final t = type;
    if (t == null) return;
    final mins = elapsedSeconds ~/ 60;
    final secs = elapsedSeconds % 60;
    RecordingService.update(
      title: '正在记录 · ${typeNameOf(t)}',
      text: '$mins 分 $secs 秒 · ${(distance / 1000).toStringAsFixed(2)} km',
    );
  }

  void _onPosition(Position p, {bool force = false}) {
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
    if (!shouldRecordPoint(last, pt, force: force)) return;
    if (last != null) {
      distance += haversine(last.lat, last.lng, pt.lat, pt.lng);
    }
    points.add(pt);
    _pendingPoints.add(pt);
    if (speed > maxSpeed) maxSpeed = speed;
    currentWgs = [pt.lat, pt.lng];
    currentSpeed = speed;
    _maybeFlush();
    notifyListeners();
  }

  /// 分批把点写入实时缓冲：攒够 20 个或距上次写入超过 5 秒就落一次盘。
  ///
  /// 落盘失败不会中断记录（内存里仍有完整数据，停止时会再尝试一次）。
  void _maybeFlush() {
    final now = DateTime.now();
    final last = _lastFlushAt;
    final timeDue = last == null ||
        now.difference(last) >= const Duration(seconds: 5);
    if (_pendingPoints.length < 20 && !timeDue) return;
    final batch = List<TrackPoint>.from(_pendingPoints);
    _pendingPoints.clear();
    _lastFlushAt = now;
    // 串行执行，保证写入顺序
    _flushChain = _flushChain.then((_) async {
      try {
        await AppDb.appendLivePoints(batch);
      } catch (_) {
        // 写盘失败：把点放回待写队列，下次再试
        _pendingPoints.insertAll(0, batch);
      }
    });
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
    if (lastKnown != null) _onPosition(lastKnown, force: true);
    detachLocationStream();
    await WakelockPlus.disable();
    await RecordingService.stop();
    state = TrackState.idle;
    final t = type ?? 'walk';
    final start = startTime;

    // 先留住内存中的点（清空前），供统计与兜底落库使用
    final memPoints = List<TrackPoint>.from(points);
    // 等在途写入结束，再取待写点：否则可能把点写进已清空的缓冲
    await _flushChain;
    // 待写点是内存点的子集，点数直接用内存中的总数，不能重复累加
    final leftover = List<TrackPoint>.from(_pendingPoints);
    final pointTotal = memPoints.length;
    // 里程同样要在重置前留住，否则下面的「零里程不保存」判断会永远成立
    final distTotal = distance;

    // 无论是否落库，都先无条件重置本次记录状态，
    // 否则「零里程不保存」时残留的距离/点数会污染下一次记录。
    type = null;
    startTime = null;
    currentWgs = null;
    currentSpeed = null;
    points.clear();
    _pendingPoints.clear();
    _lastFlushAt = null;
    distance = 0;
    maxSpeed = 0;
    notifyListeners();

    // 点数不足、时长无效、累计里程为 0（原地未移动）都不保存
    final ended = DateTime.now();
    final dur = start == null ? 0 : ended.difference(start).inSeconds;
    if (!shouldSave(
      pointCount: pointTotal,
      distanceMeters: distTotal,
      durationSeconds: dur,
      hasStart: start != null,
    )) {
      await AppDb.clearLiveSession();
      return null;
    }

    // 统计以实时缓冲中的点为准：内存里的点可能还没落盘，
    // 这里先把剩余点补写进去，再由数据库统一计算并生成正式会话。
    if (leftover.isNotEmpty) {
      try {
        await AppDb.appendLivePoints(leftover);
      } catch (_) {
        // 补写失败则退回用内存中的点直接落库，保证数据不丢
        final saved = await _saveFromMemory(t, start!, ended, dur, memPoints);
        if (saved != null) _revision++;
        notifyListeners();
        return saved;
      }
    }
    final saved = await AppDb.commitLiveSession();
    if (saved != null) {
      _revision++;
      notifyListeners();
    }
    return saved;
  }

  /// 兜底落库：实时缓冲不可用时，直接用内存中的点生成会话。
  Future<Session?> _saveFromMemory(
    String t,
    DateTime start,
    DateTime ended,
    int dur,
    List<TrackPoint> memPoints,
  ) async {
    final stats =
        computeLiveStats(memPoints, startedAt: start.millisecondsSinceEpoch);
    if (!shouldKeepLive(stats)) {
      await AppDb.clearLiveSession();
      return null;
    }
    final s = Session(
      type: t,
      startedAt: start.millisecondsSinceEpoch,
      endedAt: ended.millisecondsSinceEpoch,
      distance: stats.distance,
      duration: dur,
      maxSpeed: stats.maxSpeed,
      avgSpeed: dur > 0 ? stats.distance / dur : 0,
      pointCount: stats.pointCount,
    );
    final saved = await AppDb.insertSession(s, memPoints);
    await AppDb.clearLiveSession();
    return saved;
  }

  /// 放弃本次记录（不落库）
  Future<void> discard() async {
    detachLocationStream();
    await WakelockPlus.disable();
    await RecordingService.stop();
    state = TrackState.idle;
    type = null;
    startTime = null;
    currentWgs = null;
    currentSpeed = null;
    points.clear();
    _pendingPoints.clear();
    _lastFlushAt = null;
    distance = 0;
    maxSpeed = 0;
    notifyListeners();
    await AppDb.clearLiveSession();
  }

  @override
  void dispose() {
    detachLocationStream();
    WakelockPlus.disable();
    super.dispose();
  }
}
