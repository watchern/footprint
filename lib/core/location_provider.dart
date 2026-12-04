import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:geolocator/geolocator.dart';

import 'geo.dart';

/// 罗盘刷新最小间隔（毫秒）。传感器原始事件可达 60Hz，直接 notifyListeners
/// 会让整棵地图页面反复重建，是记录时的主要耗电来源之一。
const int kHeadingThrottleMs = 200;

/// 罗盘变化小于该角度时不刷新界面（度）
const double kHeadingMinDeltaDegrees = 2.0;

/// 无网络时 GPS 冷启动需要搜星/下载星历，10 秒常常不够。
/// 首次取位给 20 秒，随后再监听实时流最多 40 秒。
const Duration kOfflineFirstFixTimeout = Duration(seconds: 20);
const Duration kOfflineStreamWaitTimeout = Duration(seconds: 40);

/// 关网场景下取位失败的可操作提示。抽成纯函数便于单测。
String offlineLocationHint({
  required bool locationServiceEnabled,
  required bool gpsEnabled,
}) {
  if (!locationServiceEnabled) {
    return '系统定位服务未开启。请到系统设置打开定位，并选择「仅设备/GPS」或「高精度」。';
  }
  if (!gpsEnabled) {
    return '当前系统定位模式没有启用 GPS（常见于「低电量/仅网络」模式）。'
        '关闭网络后该模式无法定位，请切换到「仅设备/GPS」或「高精度」。';
  }
  return '正在等待 GPS 首定位：无网络时首次搜星可能需要 1～2 分钟，请到室外稍候；'
      '也可短暂联网让设备更新辅助定位数据后再关闭。';
}

/// 是否应当把一次罗盘事件推送给界面。
///
/// 抽成纯函数便于单测：节流只看时间，微小抖动看角度差（按圆周最短夹角）。
bool shouldUpdateHeading(
  double? lastHeading,
  double nextHeading,
  int nowMs,
  int? lastNotifiedMs,
) {
  if (lastHeading == null || lastNotifiedMs == null) return true;
  if (nowMs - lastNotifiedMs < kHeadingThrottleMs) return false;
  final diff = (nextHeading - lastHeading).abs() % 360;
  final delta = diff > 180 ? 360 - diff : diff;
  return delta >= kHeadingMinDeltaDegrees;
}

/// 位置服务：全应用唯一的 GPS 数据源。
///
/// 设计要点：
/// 1. **只存原始坐标**：对外暴露的一律是 WGS-84，坐标系转换交由渲染层按底图源决定。
/// 2. **朝向双来源**：优先使用罗盘（设备朝向，静止时依然有效），
///    无罗盘时回退到 GPS 航向（course over ground，移动时有效）。
/// 3. **单一订阅**：地图与运动记录共用同一条位置流，避免重复唤醒 GPS。
/// 4. **新鲜度校验**：Android 定位服务会优先下发系统缓存的「最后已知位置」，
///    取定位时必须校验时间戳，过旧的定位一律丢弃，否则地图会跳到旧位置。
class LocationProvider extends ChangeNotifier {
  /// 最新位置（WGS-84 原始坐标）
  Position? position;

  /// 罗盘朝向（0-360，正北为 0），null 表示设备无罗盘
  double? compassHeading;

  /// GPS 航向（移动方向），静止时通常为 0 或无效
  double? courseHeading;

  /// 定位是否可用
  bool get hasFix => position != null;

  double? get latitude => position?.latitude;
  double? get longitude => position?.longitude;
  double? get accuracy => position?.accuracy;
  double? get speed => position?.speed;

  /// 综合朝向：罗盘优先，其次 GPS 航向
  double? get heading {
    final c = compassHeading;
    if (c != null) return c;
    final g = courseHeading;
    if (g != null && g > 0) return g;
    return null;
  }

  /// 当前定位的年龄（秒），null 表示无定位
  int? get positionAgeSeconds {
    final p = position;
    if (p == null) return null;
    final age =
        DateTime.now().millisecondsSinceEpoch - p.timestamp.millisecondsSinceEpoch;
    return age < 0 ? 0 : (age / 1000).round();
  }

  /// 定位是否新鲜（年龄在容忍范围内）
  bool isFresh([int maxAgeSeconds = 15]) {
    final age = positionAgeSeconds;
    return age != null && age <= maxAgeSeconds;
  }

  final StreamController<Position> _controller =
      StreamController<Position>.broadcast();

  /// 位置流（供运动记录订阅）
  Stream<Position> get positionStream => _controller.stream;

  StreamSubscription<Position>? _posSub;
  StreamSubscription<CompassEvent>? _compassSub;
  bool _permissionGranted = false;
  int? _lastCompassNotifyMs;

  bool get isRunning => _posSub != null;
  bool get isCompassRunning => _compassSub != null;

  static const MethodChannel _diagnosticsChannel =
      MethodChannel('local.local_footprints/location');

  /// 系统是否启用了 GPS provider。通道不可用时保守返回 true，避免误报。
  Future<bool> isGpsProviderEnabled() async {
    try {
      return await _diagnosticsChannel
              .invokeMethod<bool>('isGpsProviderEnabled') ??
          true;
    } catch (_) {
      return true;
    }
  }

  /// 打开系统定位设置页（供失败提示里的「去设置」动作使用）。
  Future<bool> openLocationSettings() async {
    try {
      return await _diagnosticsChannel
              .invokeMethod<bool>('openLocationSettings') ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// 最近一次定位失败原因；null 表示没有已知错误。
  String? lastError;

  void _setError(String message) {
    if (lastError == message) return;
    lastError = message;
    notifyListeners();
  }

  void clearError() {
    if (lastError == null) return;
    lastError = null;
    notifyListeners();
  }

  /// 检查定位权限是否已授予（不触发授权弹窗）
  Future<bool> hasPermission() async {
    if (_permissionGranted) return true;
    if (!await Geolocator.isLocationServiceEnabled()) {
      _setError('系统定位服务未开启，请到系统设置打开定位。');
      return false;
    }
    final perm = await Geolocator.checkPermission();
    _permissionGranted = perm == LocationPermission.always ||
        perm == LocationPermission.whileInUse;
    if (!_permissionGranted) {
      _setError('定位权限未授予，请在系统设置中允许「始终允许」或「使用应用期间允许」。');
    }
    return _permissionGranted;
  }

  /// 请求定位权限（用户主动操作时调用）
  Future<bool> ensurePermission() async {
    if (_permissionGranted) return true;
    if (!await Geolocator.isLocationServiceEnabled()) {
      _setError('系统定位服务未开启，请到系统设置打开定位。');
      return false;
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      _setError('定位权限未授予，请在系统设置中允许定位权限。');
      return false;
    }
    _permissionGranted = true;
    clearError();
    return true;
  }

  /// 开始持续定位。若权限未授予则不弹窗，直接返回 false（由调用方决定是否请求）。
  Future<bool> start({
    bool requestIfNeeded = false,
    bool withCompass = true,
  }) async {
    if (_posSub != null) return true;
    final allowed =
        requestIfNeeded ? await ensurePermission() : await hasPermission();
    if (!allowed) return false;

    _posSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        // 不再按移动距离抑制：轨迹记录需要每一次定位更新（通常约 1Hz）。
        // 抽稀交给 Tracker.shouldRecordPoint：按 2 秒最小间隔保留定位，
        // 静止时的新 fix 仍会按该间隔保留，不按位移过滤。
        distanceFilter: 0,
      ),
    ).listen((p) {
      position = p;
      if (p.heading > 0) courseHeading = p.heading;
      clearError();
      _controller.add(p);
      notifyListeners();
    }, onError: (e) {
      _setError('定位流异常：$e');
    });

    if (withCompass) startCompass();
    return true;
  }

  /// 开始监听罗盘（事件按时间与角度双重节流）
  void startCompass() {
    if (_compassSub != null) return;
    try {
      _compassSub = FlutterCompass.events?.listen((e) {
        final h = e.heading;
        if (h == null) return;
        final now = DateTime.now().millisecondsSinceEpoch;
        if (!shouldUpdateHeading(compassHeading, h, now, _lastCompassNotifyMs)) {
          return;
        }
        compassHeading = h;
        _lastCompassNotifyMs = now;
        notifyListeners();
      }, onError: (_) {});
    } catch (_) {
      // 设备无罗盘传感器，忽略
    }
  }

  /// 应用切到后台：罗盘一定停止（后台看不到方向箭头）；
  /// 只有在记录中才保留 GPS，否则连定位一起停掉以省电。
  Future<void> pauseForBackground({required bool keepLocation}) async {
    await _compassSub?.cancel();
    _compassSub = null;
    if (!keepLocation) {
      await _posSub?.cancel();
      _posSub = null;
    }
  }

  /// 应用回到前台：按当前页签/记录状态恢复定位与罗盘。
  Future<void> resumeFromBackground({
    required bool restoreLocation,
    required bool showCompass,
  }) async {
    if (restoreLocation) {
      await start(withCompass: showCompass);
      return;
    }
    if (showCompass) startCompass();
  }

  /// 停止定位与罗盘
  Future<void> stop() async {
    await _posSub?.cancel();
    _posSub = null;
    await _compassSub?.cancel();
    _compassSub = null;
    _lastCompassNotifyMs = null;
  }

  /// 判断一个定位是否足够新（毫秒）
  bool _isFreshAt(Position p, int maxAgeMs) =>
      isPositionFresh(p.timestamp.millisecondsSinceEpoch, maxAgeMs: maxAgeMs);

  /// 立即获取一次当前位置。
  ///
  /// 注意：Android 的 `getCurrentPosition` 返回 provider 首次下发的位置，
  /// 该位置可能是系统缓存的「最后已知位置」（可能来自几分钟前）。
  /// 因此这里强制校验时间戳，过旧的定位直接判为无效（返回 null）。
  Future<Position?> refreshOnce({int maxAgeMs = 15000}) async {
    if (!await ensurePermission()) return null;
    try {
      final p = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: kOfflineFirstFixTimeout,
        ),
      );
      if (!_isFreshAt(p, maxAgeMs)) {
        _setError('系统返回的是旧定位，正在等待新的 GPS 定位…');
        return null; // 缓存旧定位，丢弃
      }
      position = p;
      clearError();
      _controller.add(p);
      notifyListeners();
      return p;
    } catch (_) {
      _setError('首次取位超时或失败：无网络时 GPS 冷启动可能需要 1～2 分钟。');
      return null;
    }
  }

  /// 等待一个新鲜定位（来自持续定位流）。
  ///
  /// 用于「一次性取位返回了缓存旧定位」的场景：改从实时流中等待新点。
  Future<Position?> waitForFresh({
    Duration timeout = kOfflineStreamWaitTimeout,
    int maxAgeMs = 10000,
  }) {
    final completer = Completer<Position?>();
    StreamSubscription<Position>? sub;
    Timer? timer;

    void finish(Position? p) {
      if (!completer.isCompleted) completer.complete(p);
      sub?.cancel();
      timer?.cancel();
      if (p == null) {
        _setError('仍未收到新的 GPS 定位，请确认处于室外且系统定位模式已启用 GPS。');
      } else {
        clearError();
      }
    }

    sub = _controller.stream.listen((p) {
      if (_isFreshAt(p, maxAgeMs)) finish(p);
    });
    timer = Timer(timeout, () => finish(null));
    return completer.future;
  }

  /// 获取用于「定位到当前位置」的可靠坐标。
  ///
  /// 策略：优先使用持续流中最新的新鲜定位；没有则主动取一次；
  /// 若取到的是缓存旧定位，则改为等待实时流下发新点。
  Future<Position?> acquireReliable({int maxAgeMs = 15000}) async {
    final p = position;
    if (p != null && _isFreshAt(p, maxAgeMs)) {
      clearError();
      return p;
    }

    final one = await refreshOnce(maxAgeMs: maxAgeMs);
    if (one != null) return one;

    // 一次性取位拿到的是缓存旧定位 → 等待实时流的新点
    return waitForFresh(maxAgeMs: maxAgeMs);
  }

  /// 按给定坐标系返回当前点（渲染层使用）
  List<double>? displayPoint(bool isGcj02) {
    final p = position;
    if (p == null) return null;
    return isGcj02
        ? wgs84ToGcj02(p.latitude, p.longitude)
        : [p.latitude, p.longitude];
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _compassSub?.cancel();
    _controller.close();
    super.dispose();
  }
}
