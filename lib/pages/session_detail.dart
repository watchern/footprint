import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:provider/provider.dart';

import '../core/date_text.dart';
import '../core/db.dart';
import '../core/map_settings.dart';
import '../core/models.dart';
import '../core/mbtiles.dart';
import '../core/scale.dart';
import '../widgets/detail_mode_button.dart';
import 'map_page.dart';

class SessionDetail extends StatefulWidget {
  final Session session;
  const SessionDetail({super.key, required this.session});

  @override
  State<SessionDetail> createState() => _SessionDetailState();
}

class _SessionDetailState extends State<SessionDetail> {
  List<TrackPoint> _points = [];
  bool _loaded = false;
  MbTilesReader? _offlineReader;

  /// 详情地图视图：默认连线看轨迹，也可切换为逐个查看足迹点。
  DetailViewMode _viewMode = DetailViewMode.track;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _offlineReader?.close();
    super.dispose();
  }

  Future<void> _load() async {
    final pts = await AppDb.points(widget.session.id!);
    if (!mounted) return;
    setState(() {
      _points = pts;
      _loaded = true;
    });
  }

  String _fmtDur(int s) {
    final h = s ~/ 3600, m = (s % 3600) ~/ 60;
    return h > 0 ? '$h 小时 $m 分' : '$m 分钟';
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final settings = context.watch<MapSettings>();
    final sys = settings.coordSystem;
    final gcj = toDisplay(_points, sys);
    final color = Color(typeColorOf(s.type));
    final start = DateTime.fromMillisecondsSinceEpoch(s.startedAt);
    final startStr = formatDateTime(start);
    final endStr = s.endedAt == null
        ? '--'
        : formatDateTime(DateTime.fromMillisecondsSinceEpoch(s.endedAt!));
    final altitude = altitudeRange(_points);

    final offline = settings.activeOffline;
    final TileLayer baseLayer;
    if (offline != null) {
      _offlineReader ??= MbTilesReader(offline.path);
      baseLayer = TileLayer(
        key: ValueKey('offline-detail-${offline.id}'),
        tileProvider: MbTilesProvider(
          reader: _offlineReader!,
          minZoom: offline.minZoom,
          maxZoom: offline.maxZoom,
        ),
        userAgentPackageName: 'local.local_footprints',
        maxNativeZoom: offline.maxZoom,
      );
    } else {
      baseLayer = settings.effectiveSource.toTileLayer(
        template: settings.effectiveUrlTemplate,
        keyValue: settings.tiandituKey,
      );
    }

    final markers = <Marker>[];
    if (gcj.isNotEmpty) {
      markers.add(Marker(
        point: gcj.first,
        width: 20,
        height: 20,
        child: Container(
            decoration: BoxDecoration(
                color: Colors.green,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2))),
      ));
      markers.add(Marker(
        point: gcj.last,
        width: 20,
        height: 20,
        child: Container(
            decoration: BoxDecoration(
                color: Colors.red,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2))),
      ));
    }

    return Scaffold(
      appBar: AppBar(
        title: Text('${typeNameOf(s.type)}详情'),
        actions: [
          DetailModeButton(
            mode: _viewMode,
            onChanged: (mode) => setState(() => _viewMode = mode),
          ),
        ],
      ),
      body: Column(children: [
        Expanded(
          flex: 3,
          child: _loaded && gcj.length >= 2
              ? FlutterMap(
                  options: MapOptions(
                    // 按整条轨迹的地理范围自适应缩放居中，便于直接看全
                    initialCenter: LatLngBounds.fromPoints(gcj).center,
                    initialCameraFit: CameraFit.bounds(
                      bounds: LatLngBounds.fromPoints(gcj),
                      padding: const EdgeInsets.all(32),
                      maxZoom: 15,
                    ),
                    maxZoom: offlineZoomLimit(
                      offline?.maxZoom,
                      settings.effectiveSource.maxZoom,
                    ),
                    minZoom: 3,
                    // 栅格瓦片文字随旋转会倒转，禁用旋转手势
                    interactionOptions: const InteractionOptions(
                      flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                    ),
                  ),
                  children: [
                    baseLayer,
                    // 轨迹模式画连线；足迹点模式逐个显示采样点
                    if (_viewMode == DetailViewMode.track)
                      PolylineLayer(polylines: [
                        Polyline(points: gcj, strokeWidth: 5, color: color),
                      ])
                    else
                      CircleLayer(
                        circles: [
                          for (final p in gcj)
                            CircleMarker(
                              point: p,
                              radius: 4,
                              color: color,
                              borderColor: Colors.white,
                              borderStrokeWidth: 1,
                              useRadiusInMeter: false,
                            ),
                        ],
                      ),
                    MarkerLayer(markers: markers),
                  ],
                )
              : const Center(child: Text('轨迹点不足，无法绘制路线')),
        ),
        Expanded(
          flex: 2,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerLowest,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                // 顶部信息行：开始时间 / 结束时间 / 时长
                Row(children: [
                  Expanded(child: _cell(startStr, '开始时间')),
                  Expanded(child: _cell(endStr, '结束时间')),
                  Expanded(child: _cell(_fmtDur(s.duration), '时长')),
                ]),
                const SizedBox(height: 16),
                Row(children: [
                  Expanded(child: _cell('${(s.distance / 1000).toStringAsFixed(2)}km', '里程')),
                  Expanded(child: _cell('${kmh(s.avgSpeed).toStringAsFixed(1)}km/h', '均速')),
                  Expanded(
                      child: _cell(
                          '${kmh(s.maxSpeed).toStringAsFixed(1)}km/h', '最高速')),
                ]),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(child: _cell(formatAltitudeValue(altitude.min), '最低海拔')),
                  Expanded(child: _cell(formatAltitudeValue(altitude.max), '最高海拔')),
                ]),
                const SizedBox(height: 12),
                Text('${s.pointCount} 个轨迹点',
                    style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ]),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _cell(String value, String label) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value,
                maxLines: 1,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
          ),
          const SizedBox(height: 3),
          Text(label,
              style: TextStyle(
                  fontSize: 10,
                  color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ],
      );
}
