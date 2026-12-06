import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../core/app_nav.dart';
import '../core/app_theme.dart';
import '../core/date_range.dart';
import '../core/date_text.dart';
import '../core/db.dart';
import '../core/location_provider.dart';
import '../core/map_follow.dart';
import '../core/map_settings.dart';
import '../core/mbtiles.dart';
import '../core/models.dart';
import '../core/scale.dart';
import '../core/tile_source.dart';
import '../core/tile_tint.dart';
import '../core/tracker.dart';
import '../widgets/altitude_panel.dart';
import '../widgets/detail_mode_button.dart';
import '../widgets/map_overlays.dart';
import '../widgets/track_range_chip.dart';
import 'map_settings_page.dart';

/// 全览时足迹点模式最多绘制的采样点数量，超出后等距抽稀，避免卡顿。
const int kMaxOverviewDots = 2000;

/// 足迹点模式下全览点的抽稀步长：超过上限才等距取样。
int overviewStride(int total, {int maxDots = kMaxOverviewDots}) =>
    total > maxDots ? (total / maxDots).ceil() : 1;

/// 依据坐标系统一转换：数据库存 WGS-84，渲染时按底图坐标系换算
List<LatLng> toDisplay(List<TrackPoint> pts, CoordSystem sys) => pts
    .map((p) => sys.fromWgs84(p.lat, p.lng))
    .map((c) => LatLng(c[0], c[1]))
    .toList();

class MapPage extends StatefulWidget {
  const MapPage({super.key});

  @override
  State<MapPage> createState() => _MapPageState();
}

class _MapPageState extends State<MapPage> {
  List<Session> _sessions = [];
  Map<int, List<TrackPoint>> _points = {};
  final MapController _mapController = MapController();
  MbTilesReader? _offlineReader;
  bool _startupLocateHintShown = false;

  /// 定位按钮是否正在获取位置
  bool _locating = false;

  /// 记录类型（开始按钮与左上角面板共用同一份选择）
  String _recordType = 'walk';

  /// 左上角海拔面板是否展开运动模式切换
  bool _altitudeExpanded = false;

  /// 是否显示历史轨迹线：默认不显示，点「全览所有轨迹」才显示，刷新清除。
  bool _showTracks = false;

  /// 全览时是否隐藏底图：只保留轨迹线与标记，便于查看轨迹形状。
  bool _hideBaseMap = false;

  /// 主图显示模式：轨迹连线或逐个足迹点。
  DetailViewMode _viewMode = DetailViewMode.track;

  /// 是否隐藏当前定位箭头与精度圈（不影响轨迹记录）。
  bool _hideCurrentLocation = false;

  /// 全览时的时间筛选范围；首次加载数据后默认为最早一条记录到最后一条记录。
  DateTimeRange? _trackRange;

  /// 统一切换运动类型：记录中同步改动当前会话，保证保存后的类型一致。
  void _changeRecordType(String t) {
    if (_recordType != t) setState(() => _recordType = t);
    context.read<Tracker>().changeType(t);
  }

  /// 计时器：刷新记录中的时长
  Timer? _timer;

  /// 记录期间跟随定位流，持续把当前位置固定在屏幕中下方
  StreamSubscription<Position>? _followSub;

  /// 上次触发刷新的数据标记（标签页 + 记录版本号）
  String? _stamp;

  @override
  void initState() {
    super.initState();
    _load();
    // 记录中的导航式跟随：与轨迹采样共用同一条定位流，不额外唤醒 GPS。
    _followSub =
        context.read<LocationProvider>().positionStream.listen(_followWhileRecording);
    // 启动后自动定位到当前位置：仅当权限已授予时静默执行（不主动弹窗）。
    // 首次安装未授权时不强弹，待用户点「定位」/「开始记录」授权后，后续启动即可自动定位。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _autoLocateOnStart();
      if (mounted) _showRecoveredNotice();
    });
  }

  /// 上次记录因进程被系统杀死而中断时，提示用户已恢复的轨迹。
  void _showRecoveredNotice() {
    final tracker = context.read<Tracker>();
    final s = tracker.recoveredSession;
    if (s == null) return;
    tracker.acknowledgeRecovery();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 6),
      content: Text('上次记录被中断，已为你恢复 ${s.pointCount} 个轨迹点'
          '（${(s.distance / 1000).toStringAsFixed(2)} km）'),
    ));
  }

  /// 启动自动定位：保持默认 2km 比例尺，只把地图中心移到当前位置
  Future<void> _autoLocateOnStart() async {
    final loc = context.read<LocationProvider>();
    // 已授权才启动定位流；未授权不弹窗（尊重按需授权约定）
    final started = await loc.start();
    if (!mounted) return;
    if (!started) {
      await _showLocationFailureHint();
      return;
    }
    final p = await _moveToCurrent(
      targetScaleMeters: 2000,
      requestPermission: false,
      silent: true,
      showFailure: false,
    );
    if (p == null && !_startupLocateHintShown) {
      _startupLocateHintShown = true;
      await _showLocationFailureHint();
    }
  }

  /// 关网/首定位失败时给出可操作提示，而不是笼统地报「定位失败」。
  Future<void> _showLocationFailureHint() async {
    if (!mounted) return;
    final loc = context.read<LocationProvider>();
    final serviceOn = await Geolocator.isLocationServiceEnabled();
    final gpsOn = await loc.isGpsProviderEnabled();
    if (!mounted) return;
    final needSettings = !serviceOn || !gpsOn;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 12),
      content: Text(offlineLocationHint(
        locationServiceEnabled: serviceOn,
        gpsEnabled: gpsOn,
      )),
      action: needSettings
          ? SnackBarAction(
              label: '去设置',
              onPressed: () => unawaited(loc.openLocationSettings()),
            )
          : null,
    ));
  }

  void _toggleViewMode() {
    setState(() => _viewMode = _viewMode == DetailViewMode.track
        ? DetailViewMode.points
        : DetailViewMode.track);
  }

  /// 右下角设置：底部抽屉，改动即时生效，关闭即保存
  Future<void> _openMapOptions() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => _MapOptionsSheet(
        mode: _viewMode,
        hideLocation: _hideCurrentLocation,
        onModeChanged: (m) {
          if (mounted) setState(() => _viewMode = m);
        },
        onHideLocationChanged: (v) {
          if (mounted) setState(() => _hideCurrentLocation = v);
        },
      ),
    );
  }

  /// 切回本页或新增记录时刷新轨迹数据
  void _maybeReload() {
    final navIndex = context.select<AppNav, int>((n) => n.index);
    final revision = context.select<Tracker, int>((t) => t.revision);
    final stamp = '$navIndex-$revision';
    if (stamp == _stamp) return;
    _stamp = stamp;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _followSub?.cancel();
    _offlineReader?.close();
    super.dispose();
  }

  Future<void> _load() async {
    final sessions = await AppDb.sessions();
    final map = <int, List<TrackPoint>>{};
    for (final s in sessions) {
      map[s.id!] = await AppDb.points(s.id!);
    }
    if (!mounted) return;
    setState(() {
      _sessions = sessions;
      _points = map;
      // 默认范围：全部记录中最早一条到最后一条（与数据库排序无关）
      _trackRange ??= defaultRangeFor(sessions.map((s) => s.startedAt));
    });
  }

  /// 当前筛选范围内的会话（含起止边界）；未设置范围时返回全部。
  Iterable<Session> _sessionsInRange() {
    final r = _trackRange;
    if (r == null) return _sessions;
    return _sessions.where((s) => sessionInRange(s.startedAt, r));
  }

  /// 全览所有轨迹：显示筛选范围内的历史轨迹线并缩放到能看全
  void _fitAll() {
    final sys = context.read<MapSettings>().coordSystem;
    final all = <LatLng>[];
    for (final s in _sessionsInRange()) {
      all.addAll(toDisplay(_points[s.id!] ?? [], sys));
    }
    setState(() => _showTracks = true);
    if (all.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('所选时间段内暂无轨迹，可点击顶部时间段调整')));
      }
      return;
    }
    final bounds = LatLngBounds.fromPoints(all);
    _mapController.fitCamera(
        CameraFit.bounds(bounds: bounds, padding: const EdgeInsets.all(48)));
  }

  /// 刷新：重新加载数据，清除已显示的轨迹线与时间筛选，
  /// 并以当前比例尺（不改变缩放级别）重新定位到当前位置。
  Future<void> _refresh() async {
    if (_showTracks || _trackRange != null || _hideBaseMap) {
      setState(() {
        _showTracks = false;
        _trackRange = null;
        _hideBaseMap = false;
      });
    }
    await _load();
    await _moveToCurrent(
      targetScaleMeters: null, // 保留当前比例尺
      requestPermission: true,
      silent: false,
    );
  }

  /// 从底部抽屉选择时间周期：快捷预设 + 自定义起止时间。
  Future<void> _openRangeSheet() async {
    final current = _trackRange;
    if (current == null) return;
    DateTime start = current.start;
    DateTime end = current.end;

    Future<void> pickDateTime(
        BuildContext ctx, bool isStart, StateSetter setSheetState) async {
      final initial = isStart ? start : end;
      final date = await showDatePicker(
        context: ctx,
        initialDate: initial,
        firstDate: DateTime(2000),
        lastDate: DateTime.now().add(const Duration(days: 366)),
        helpText: isStart ? '选择开始日期' : '选择结束日期',
      );
      if (date == null || !ctx.mounted) return;
      final time = await showTimePicker(
        context: ctx,
        initialTime: TimeOfDay.fromDateTime(initial),
        helpText: isStart ? '选择开始时间' : '选择结束时间',
      );
      if (!ctx.mounted) return;
      final picked = time == null
          ? (isStart ? startOfDay(date) : endOfDay(date))
          : DateTime(date.year, date.month, date.day, time.hour, time.minute,
              isStart ? 0 : 59, isStart ? 0 : 999);
      setSheetState(() {
        if (isStart) {
          start = picked;
        } else {
          end = picked;
        }
      });
    }

    final picked = await showModalBottomSheet<DateTimeRange>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        final color = Theme.of(sheetContext).colorScheme;
        return StatefulBuilder(builder: (sheetContext, setSheetState) {
          void applyPreset(DateTimeRange r) =>
              setSheetState(() {
                start = r.start;
                end = r.end;
              });

          Widget preset(String label, DateTimeRange Function() build) => Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ActionChip(
                  label: Text(label),
                  onPressed: () => applyPreset(build()),
                ),
              );

          Widget timeTile({required bool isStart}) => ListTile(
                leading: Icon(isStart ? Icons.play_arrow : Icons.stop,
                    size: 18, color: color.primary),
                title: Text(isStart ? '开始时间' : '结束时间'),
                trailing: Text(formatDateTime(isStart ? start : end),
                    style: TextStyle(fontSize: 13, color: color.primary)),
                onTap: () => pickDateTime(sheetContext, isStart, setSheetState),
              );

          return Padding(
            padding: EdgeInsets.only(
                left: 16,
                right: 16,
                bottom: 16 + MediaQuery.of(sheetContext).viewPadding.bottom),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      margin: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: color.outlineVariant,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Text('选择轨迹时间范围',
                      style: Theme.of(sheetContext).textTheme.titleMedium),
                  const SizedBox(height: 12),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(children: [
                      preset('本年', () => rangeThisYear(DateTime.now())),
                      preset('本月', () => rangeThisMonth(DateTime.now())),
                      preset('本周', () => rangeThisWeek(DateTime.now())),
                      preset('去年', () => rangeLastYear(DateTime.now())),
                    ]),
                  ),
                  const SizedBox(height: 4),
                  timeTile(isStart: true),
                  timeTile(isStart: false),
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(sheetContext),
                        child: const Text('取消'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: () {
                          if (start.isAfter(end)) {
                            ScaffoldMessenger.of(sheetContext).showSnackBar(
                                const SnackBar(content: Text('开始时间不能晚于结束时间')));
                            return;
                          }
                          Navigator.pop(
                              sheetContext,
                              DateTimeRange(start: start, end: end));
                        },
                        child: const Text('确定'),
                      ),
                    ),
                  ]),
                ],
              ),
            ),
          );
        });
      },
    );
    if (!mounted || picked == null) return;
    setState(() => _trackRange = picked);
    _fitAll();
  }

  /// 定位到当前位置，并把比例尺缩放到 500 米
  Future<void> _locateMe() async {
    await _moveToCurrent(
      targetScaleMeters: 500,
      requestPermission: true,
      silent: false,
    );
  }

  /// 记录中每次定位更新都把当前位置固定在屏幕中下方，避免定位标走出画面。
  /// 只改变地图中心，不改用户当前的缩放级别。
  void _followWhileRecording(Position p) {
    if (!mounted || context.read<Tracker>().state != TrackState.recording) {
      return;
    }
    final camera = _mapController.camera;
    final viewport = camera.size;
    if (viewport == Size.zero) return;

    final sys = context.read<MapSettings>().coordSystem;
    final disp = sys.fromWgs84(p.latitude, p.longitude);
    final target = LatLng(disp[0], disp[1]);
    final zoom = camera.zoom;
    final targetPixel = camera.projectAtZoom(target, zoom);
    final centerPixel =
        followCenterOffset(targetPixel: targetPixel, viewport: viewport);
    final center = camera.unprojectAtZoom(centerPixel, zoom);
    _mapController.move(center, zoom);
  }

  /// 把地图移到当前位置。
  ///
  /// [targetScaleMeters] 非空时按该比例尺反解缩放级别（定位按钮用）；
  /// 为 null 时保留当前缩放级别不变（刷新按钮用）。
  /// [requestPermission] 为 true 时会按需申请权限（用户主动点击定位）；
  /// [silent] 为 true 时不显示 loading 与失败提示（启动自动定位用）。
  Future<Position?> _moveToCurrent({
    required double? targetScaleMeters,
    required bool requestPermission,
    required bool silent,
    bool showFailure = true,
  }) async {
    if (!silent) setState(() => _locating = true);
    final loc = context.read<LocationProvider>();
    // 先确保定位流在跑，等待新点时才有数据可等
    await loc.start(requestIfNeeded: requestPermission);
    // 取可靠坐标：拒绝系统缓存的「最后已知位置」
    final p = await loc.acquireReliable();
    if (!mounted) return null;
    if (!silent) setState(() => _locating = false);

    if (p == null) {
      if (showFailure) await _showLocationFailureHint();
      return null;
    }

    final sys = context.read<MapSettings>().coordSystem;
    final disp = sys.fromWgs84(p.latitude, p.longitude);
    final target = LatLng(disp[0], disp[1]);
    final settings = context.read<MapSettings>();
    final maxZoom = offlineZoomLimit(
      settings.activeOffline?.maxZoom,
      settings.effectiveSource.maxZoom,
    );
    final double zoom = targetScaleMeters == null
        ? _mapController.camera.zoom
        : zoomForScaleMetric(targetScaleMeters, disp[0], kScaleBarMaxWidth)
            .clamp(0.0, maxZoom)
            .toDouble();
    // 记录中统一采用「中下方跟随」视角，避免定位后被拉回屏幕正中
    final camera = _mapController.camera;
    final center = (context.read<Tracker>().state == TrackState.recording &&
            camera.size != Size.zero)
        ? camera.unprojectAtZoom(
            followCenterOffset(
              targetPixel: camera.projectAtZoom(target, zoom),
              viewport: camera.size,
            ),
            zoom,
          )
        : target;
    _mapController.move(center, zoom);

    // 精度过差时给出可操作的提示（Android 12+ 可能是「大致位置」授权）
    final acc = p.accuracy;
    if (!silent && acc > 30) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          duration: const Duration(seconds: 5),
      content: Text('当前定位精度约 ${acc.round()} 米，'
          '如偏差较大请检查系统设置中是否已授予「精确位置」权限')));
    }
    return p;
  }

  /// 开始 / 停止记录
  Future<void> _toggleRecord() async {
    final tracker = context.read<Tracker>();
    if (tracker.state == TrackState.recording) {
      _timer?.cancel();
      final session = await tracker.stop();
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(session != null
                ? '已保存：${typeNameOf(session.type)} '
                    '${(session.distance / 1000).toStringAsFixed(2)} km'
                : '未产生有效里程，本次记录未保存')),
      );
      return;
    }

    // 开始：确保位置流已启动并订阅（此处按需请求定位权限）
    final loc = context.read<LocationProvider>();
    final ok = await loc.start(requestIfNeeded: true);
    if (!mounted) return;
    if (!ok) {
      await _showLocationFailureHint();
      return;
    }
    // 从全览状态直接开始记录时恢复常规地图，避免底图仍处于隐藏状态。
    if (_showTracks || _hideBaseMap || _trackRange != null) {
      setState(() {
        _showTracks = false;
        _trackRange = null;
        _hideBaseMap = false;
      });
    }
    // 先绑定采样源再置为记录中：start() 内部的 await 期间也不会漏掉定位更新。
    // 第二个参数是每秒兜底采样用的最新定位读取器。
    tracker.attachLocationStream(
      loc.positionStream,
      currentPosition: () => loc.position,
    );
    // 用当前已获取的新鲜定位作为轨迹起点（过旧的缓存点不作为起点）。
    final firstFix = loc.isFresh() ? loc.position : null;
    await tracker.start(_recordType, firstFix: firstFix);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && tracker.state == TrackState.recording) {
        setState(() {});
      }
    });
    setState(() {});
    // 开始记录后自动以当前比例尺定位到当前位置（不阻塞记录启动）。
    // requestPermission 已在上面确认，这里只复用定位与相机移动逻辑。
    unawaited(_moveToCurrent(
      targetScaleMeters: null,
      requestPermission: false,
      silent: false,
    ));
  }

  @override
  Widget build(BuildContext context) {
    _maybeReload();
    final tracker = context.watch<Tracker>();
    final settings = context.watch<MapSettings>();
    final themeSettings = context.watch<ThemeSettings>();
    final location = context.watch<LocationProvider>();
    final sys = settings.coordSystem;
    final recording = tracker.state == TrackState.recording;
    // 关闭底图后，地图空白区直接暴露出来，需跟随界面明暗；
    // 深色空白背景上再用高亮轨迹色，避免深绿/深蓝轨迹看不清。
    final themeIsDark = Theme.of(context).colorScheme.brightness == Brightness.dark;
    final boostTrackColor = themeIsDark && _hideBaseMap;

    // 历史轨迹默认不画；点「全览」后才显示
    final polylines = <Polyline>[];
    final pointCircles = <CircleMarker>[];
    final showPoints = _viewMode == DetailViewMode.points;
    LatLng? lastTrackPoint;

    if (_showTracks) {
      // 全览可能包含上万采样点，足迹点模式下等距抽稀，避免一次性画爆
      final total = _sessionsInRange().fold<int>(
          0, (sum, s) => sum + (_points[s.id!]?.length ?? 0));
      final stride = showPoints ? overviewStride(total) : 1;
      for (final s in _sessionsInRange()) {
        final pts = toDisplay(_points[s.id!] ?? [], sys);
        if (pts.length < 2) continue;
        lastTrackPoint = pts.last;
        final color =
            Color(typeDisplayColorOf(s.type, darkBackground: boostTrackColor));
        if (showPoints) {
          for (var i = 0; i < pts.length; i += stride) {
            pointCircles.add(CircleMarker(
              point: pts[i],
              radius: 4,
              color: color,
              borderColor: Colors.white.withValues(alpha: 0.75),
              borderStrokeWidth: 1,
              useRadiusInMeter: false,
            ));
          }
        } else {
          polylines.add(Polyline(points: pts, strokeWidth: 4, color: color));
        }
      }
    }

    // 记录中的实时轨迹：轨迹模式画连线，足迹点模式逐个显示采样点
    final livePoints = recording ? toDisplay(tracker.points, sys) : <LatLng>[];
    final liveColor =
        Color(typeDisplayColorOf(_recordType, darkBackground: boostTrackColor));
    if (livePoints.length >= 2) {
      lastTrackPoint = livePoints.last;
      if (!showPoints) {
        polylines.add(Polyline(
          points: livePoints,
          strokeWidth: 5,
          color: liveColor,
        ));
      }
    }
    if (showPoints && livePoints.isNotEmpty) {
      // 实时点只画最近一段，长时间记录也不会叠加过多圆
      final from = livePoints.length > 160 ? livePoints.length - 160 : 0;
      for (final p in livePoints.skip(from)) {
        pointCircles.add(CircleMarker(
          point: p,
          radius: 4,
          color: liveColor,
          borderColor: Colors.white.withValues(alpha: 0.75),
          borderStrokeWidth: 1,
          useRadiusInMeter: false,
        ));
      }
    }

    // 当前位置（渲染层按底图坐标系换算）
    final curRaw = location.position != null
        ? [location.position!.latitude, location.position!.longitude]
        : tracker.currentWgs;
    final curDisp = curRaw == null ? null : sys.fromWgs84(curRaw[0], curRaw[1]);
    final curPoint = curDisp == null ? null : LatLng(curDisp[0], curDisp[1]);

    LatLng? center;
    if (lastTrackPoint != null) {
      center = lastTrackPoint;
    } else if (curPoint != null) {
      center = curPoint;
    }
    center ??= const LatLng(39.909, 116.397);

    // 当前底图（离线包优先）
    final offline = settings.activeOffline;
    // 离线包被停用后及时释放已打开的 MBTiles 句柄
    final reader = _offlineReader;
    if (offline == null && reader != null) {
      _offlineReader = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => reader.close());
    }
    // 最大缩放：跟随当前底图源。超过此级别瓦片返回空白，必须限制。
    final maxZoom = offlineZoomLimit(
      offline?.maxZoom,
      settings.effectiveSource.maxZoom,
    );
    // 初始缩放：使比例尺读数为 2 公里；不得超过底图最大级别
    final initialZoom = zoomForScaleMetric(2000, center.latitude, kScaleBarMaxWidth)
        .clamp(0.0, maxZoom);

    final markers = <Marker>[];
    final circles = <CircleMarker>[...pointCircles];

    if (curPoint != null && !_hideCurrentLocation) {
      // 精度圈
      final acc = location.accuracy;
      if (acc != null && acc > 0) {
        circles.add(CircleMarker(
          point: curPoint,
          radius: acc,
          useRadiusInMeter: true,
          color: const Color(0xFF1A73E8).withValues(alpha: 0.13),
          borderColor: const Color(0xFF1A73E8).withValues(alpha: 0.32),
          borderStrokeWidth: 1,
        ));
      }
      // 方向箭头标
      markers.add(Marker(
        point: curPoint,
        width: 88,
        height: 88,
        alignment: Alignment.center,
        child: HeadingIndicator(
          heading: location.heading,
          accuracy: acc,
        ),
      ));
    }

    // 底图配色：跟随主题时深色主题自动把矢量底图反色成深色；
    // 卫星影像本身偏暗，反色会变成负片，因此保持原样。
    final darkBase = themeSettings.effectiveMapTint == MapTintMode.dark;

    // 底图：离线包优先，否则在线源
    final TileLayer rawLayer;
    final bool isSatelliteLayer;
    if (offline != null) {
      _offlineReader ??= MbTilesReader(offline.path);
      rawLayer = TileLayer(
        // key 不含配色：切换深浅时保持瓦片层状态，已下载的瓦片无需重新拉取，
        // 只让图层换一个滤镜重新着色。
        key: ValueKey('offline-${offline.id}'),
        tileProvider: MbTilesProvider(
          reader: _offlineReader!,
          minZoom: offline.minZoom,
          maxZoom: offline.maxZoom,
        ),
        userAgentPackageName: 'local.local_footprints',
        maxNativeZoom: offline.maxZoom,
      );
      isSatelliteLayer = offline.isSatellite;
    } else {
      rawLayer = settings.effectiveSource.toTileLayer(
        template: settings.effectiveUrlTemplate,
        keyValue: settings.tiandituKey,
      );
      isSatelliteLayer = settings.effectiveSource.isSatellite;
    }
    // 整层着色：比逐瓦片着色更顺滑，也不会在瓦片接缝处出现错位。
    final baseLayer = tintTileLayer(
      rawLayer,
      dark: darkBase && !isSatelliteLayer,
    );

    final attribution = offline != null
        ? '离线包：${offline.name}'
        : '${settings.effectiveSource.attribution}'
            '${settings.usingCustomTemplate ? ' · 自定义镜像' : ''}';

    return Scaffold(
      appBar: AppBar(
        title: const Text('我的轨迹'),
        actions: [
          if (_showTracks)
            IconButton(
              icon: Icon(_hideBaseMap ? Icons.map_outlined : Icons.map),
              tooltip: _hideBaseMap ? '显示底图' : '关闭底图',
              onPressed: () =>
                  setState(() => _hideBaseMap = !_hideBaseMap),
            ),
          IconButton(
              icon: const Icon(Icons.fit_screen),
              tooltip: '全览所有轨迹',
              onPressed: _fitAll),
          IconButton(
            icon: const Icon(Icons.layers_outlined),
            tooltip: '底图与离线地图',
            onPressed: () async {
              await Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const MapSettingsPage()));
              if (mounted) _load();
            },
          ),
          IconButton(
              icon: const Icon(Icons.refresh), tooltip: '刷新', onPressed: _refresh),
        ],
      ),
      body: Stack(children: [
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: center,
            initialZoom: initialZoom,
            maxZoom: maxZoom,
            minZoom: 3,
            // 默认 #E0E0E0 在深空主题下会变成刺眼的亮色空白
            backgroundColor: Theme.of(context).colorScheme.surface,
            // 禁用旋转：栅格底图的文字烘焙在瓦片图片中，旋转地图时文字会一起倒转
            // 无法阅读。方向标已用罗盘指示设备朝向，无需旋转地图本身。
            interactionOptions: const InteractionOptions(
              flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
            ),
          ),
          children: [
            if (!_hideBaseMap) baseLayer,
            CircleLayer(circles: circles),
            PolylineLayer(polylines: polylines),
            MarkerLayer(markers: markers),
            // 左下角比例尺；关闭底图时对应来源署名也不再显示
            ScaleBar(
              maxWidth: kScaleBarMaxWidth,
              attribution: _hideBaseMap ? '' : attribution,
            ),
          ],
        ),

        // 左上角：海拔（点击展开切换运动模式）
        Positioned(
          top: 12,
          left: 12,
          child: AltitudePanel(
            altitude: location.position?.altitude,
            expanded: _altitudeExpanded,
            type: _recordType,
            speed: tracker.currentSpeed ?? location.speed,
            distance: tracker.distance,
            onToggleExpanded: () =>
                setState(() => _altitudeExpanded = !_altitudeExpanded),
            onTypeChanged: _changeRecordType,
          ),
        ),

        // 左下角：文字直接切换「轨迹 / 足迹点」，位于比例尺上方
        Positioned(
          left: 10,
          bottom: 58,
          child: Material(
            color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              onTap: _toggleViewMode,
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(
                    _viewMode == DetailViewMode.track
                        ? Icons.timeline
                        : Icons.scatter_plot,
                    size: 14,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    _viewMode == DetailViewMode.track ? '轨迹' : '足迹点',
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),

        // 右下角：地图显示设置
        Positioned(
          right: 12,
          bottom: 68,
          child: FloatingActionButton.small(
            heroTag: 'map_options',
            onPressed: _openMapOptions,
            backgroundColor: Theme.of(context).colorScheme.surface,
            foregroundColor: Theme.of(context).colorScheme.primary,
            tooltip: '地图显示设置',
            child: const Icon(Icons.tune),
          ),
        ),

        // 右下角：定位到当前位置
        Positioned(
          right: 12,
          bottom: 10,
          child: FloatingActionButton.small(
            heroTag: 'locate',
            onPressed: _locating ? null : _locateMe,
            backgroundColor: Theme.of(context).colorScheme.surface,
            foregroundColor: Theme.of(context).colorScheme.primary,
            tooltip: '定位到当前位置（比例尺 500 米）',
            child: _locating
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.my_location),
          ),
        ),

        // 底部正中央：全览状态下的时间范围悬浮条
        // 与左下角比例尺、右下角定位按钮处于同一水平视觉中线
        if (_showTracks && _trackRange != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 16,
            child: Center(
              child: TrackRangeChip(
                label: formatRangeLabelCompact(_trackRange!),
                onTap: _openRangeSheet,
              ),
            ),
          ),

        // 底部中间：开始 / 停止记录
        Positioned(
          left: 0,
          right: 0,
          bottom: 56,
          child: Center(
            child: _RecordBar(
              recording: recording,
              elapsed: tracker.elapsedSeconds,
              distance: tracker.distance,
              onToggle: _toggleRecord,
            ),
          ),
        ),
      ]),
    );
  }
}

/// 底部记录控制条：未记录时只显示圆形启动按钮，记录中显示实时数据 + 停止按钮。
/// 运动模式已移到左上角海拔面板。
class _RecordBar extends StatelessWidget {
  final bool recording;
  final int elapsed;
  final double distance;
  final VoidCallback onToggle;

  const _RecordBar({
    required this.recording,
    required this.elapsed,
    required this.distance,
    required this.onToggle,
  });

  String _fmtDur(int s) {
    final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
    return h > 0
        ? '$h:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}'
        : '${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;

    // 未记录：只显示一个圆形启动按钮，运动模式已在左上角面板选择
    if (!recording) {
      return FloatingActionButton(
        heroTag: 'startRecord',
        onPressed: onToggle,
        backgroundColor: color.primary,
        foregroundColor: Colors.white,
        tooltip: '开始记录',
        child: const Icon(Icons.play_arrow, size: 28),
      );
    }

    // 记录中：胶囊显示实时时长与里程 + 停止按钮
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: color.surface.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(28),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(children: [
            Text(_fmtDur(elapsed),
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w500)),
            const SizedBox(width: 10),
            Text('${(distance / 1000).toStringAsFixed(2)} km',
                style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: color.primary)),
          ]),
        ),
        const SizedBox(width: 4),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: color.error,
            foregroundColor: Colors.white,
            shape: const CircleBorder(),
            padding: const EdgeInsets.all(12),
            minimumSize: const Size(46, 46),
          ),
          onPressed: onToggle,
          child: const Icon(Icons.stop, size: 22),
        ),
      ]),
    );
  }
}



class _MapOptionsSheet extends StatefulWidget {
  final DetailViewMode mode;
  final bool hideLocation;
  final ValueChanged<DetailViewMode> onModeChanged;
  final ValueChanged<bool> onHideLocationChanged;

  const _MapOptionsSheet({
    required this.mode,
    required this.hideLocation,
    required this.onModeChanged,
    required this.onHideLocationChanged,
  });

  @override
  State<_MapOptionsSheet> createState() => _MapOptionsSheetState();
}

/// 底部抽屉版显示设置：无标题、无按钮，改动即时生效，关闭即视为保存。
class _MapOptionsSheetState extends State<_MapOptionsSheet> {
  late DetailViewMode _mode = widget.mode;
  late bool _hideLocation = widget.hideLocation;

  @override
  Widget build(BuildContext context) {
    // 用 watch：切换底图源/离线包后抽屉内容立即跟着更新
    final settings = context.watch<MapSettings>();
    final noLabelSource = settings.sourceHasNoLabels;
    final canToggle = settings.canToggleHideLabels;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<DetailViewMode>(
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: const [
                  ButtonSegment(
                    value: DetailViewMode.track,
                    icon: Icon(Icons.timeline, size: 16),
                    label: Text('轨迹'),
                  ),
                  ButtonSegment(
                    value: DetailViewMode.points,
                    icon: Icon(Icons.scatter_plot, size: 16),
                    label: Text('足迹点'),
                  ),
                ],
                selected: {_mode},
                onSelectionChanged: (set) {
                  setState(() => _mode = set.first);
                  widget.onModeChanged(set.first);
                },
              ),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('隐藏标注'),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    noLabelSource
                        ? '当前「高德无注记」底图本身不含文字'
                        : settings.offlineMode
                            ? '离线包自带文字，无法单独隐藏'
                            : '仅高德矢量在线底图可用',
                    style: const TextStyle(fontSize: 11),
                  ),
                  // 置灰时给一条明确出路：显式切换到无注记在线底图
                  if (!noLabelSource && !canToggle)
                    TextButton(
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () => settings.useNoLabelOnlineSource(),
                      child: Text(settings.offlineMode
                          ? '停用离线并切到高德无注记'
                          : '切到高德无注记'),
                    ),
                ],
              ),
              value: settings.labelsHidden,
              onChanged: canToggle
                  ? (v) => settings.setHideLabels(v)
                  : null,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('隐藏定位'),
              value: _hideLocation,
              onChanged: (v) {
                setState(() => _hideLocation = v);
                widget.onHideLocationChanged(v);
              },
            ),
          ],
        ),
      ),
    );
  }
}
