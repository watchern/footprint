import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../core/cities.dart';
import '../core/location_provider.dart';
import '../core/map_settings.dart';
import '../core/mbtiles_writer.dart';
import '../core/provinces.dart';
import '../core/tile_downloader.dart';
import '../core/tile_source.dart';

enum DownloadScope { city, province }

/// 在后台 isolate 中逐层统计瓦片数，避免阻塞下拉交互。
Map<int, int> _estimateZoomCounts(List<dynamic> args) {
  final polygons = args[0] as List<List<List<List<double>>>>;
  return estimateTileCountsPerZoom(polygons, args[1] as int, args[2] as int);
}

/// 从当前在线底图源下载「当前省份」的瓦片并生成离线包。
class OfflineDownloadPage extends StatefulWidget {
  const OfflineDownloadPage({super.key});

  @override
  State<OfflineDownloadPage> createState() => _OfflineDownloadPageState();
}

class _OfflineDownloadPageState extends State<OfflineDownloadPage> {
  DownloadScope _scope = DownloadScope.city;
  List<Province> _provinces = [];
  Province? _province;
  List<City> _cities = [];
  City? _city;
  int _minZoom = 10;
  int _maxZoom = 13;
  bool _agreed = false;
  bool _busy = false;
  bool _cancelled = false;
  int _done = 0;
  int _total = 0;
  int _estimate = 0;
  bool _estimating = false;
  Map<int, int> _zoomCounts = {};
  Timer? _estimateTimer;
  int _estimateGeneration = 0;
  String? _message;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _estimateTimer?.cancel();
    super.dispose();
  }

  Future<void> _init() async {
    final loc = context.read<LocationProvider>();
    final maxAllowed = context.read<MapSettings>().effectiveSource.maxZoom;
    final loaded = await Future.wait([
      ProvinceRepository.load(),
      CityRepository.load(),
    ]);
    final provinces = loaded[0] as List<Province>;
    final cities = loaded[1] as List<City>;
    final pos = loc.position;
    City? foundCity;
    Province? foundProvince;
    if (pos != null) {
      foundCity = findCityAt(cities, pos.latitude, pos.longitude);
      foundProvince = findProvinceAt(provinces, pos.latitude, pos.longitude);
    }
    if (!mounted) return;
    final zoomRange = clampZoomRange(_minZoom, _maxZoom, maxAllowed);
    setState(() {
      _provinces = provinces;
      _cities = cities;
      _province = foundProvince ?? provinces.first;
      _city = foundCity ??
          cities.firstWhere((c) => c.province == _province!.name,
              orElse: () => cities.first);
      if (foundCity != null) {
        _province = provinces.firstWhere(
            (e) => e.name == foundCity!.province,
            orElse: () => _province!);
      }
      _scope = foundCity != null ? DownloadScope.city : DownloadScope.province;
      _minZoom = zoomRange[0];
      _maxZoom = zoomRange[1];
      _message = pos == null
          ? '尚未获取当前位置，已默认选择 ${_city!.name}，可点「定位」自动识别所在城市。'
          : foundCity == null
              ? '当前位置未匹配到城市边界，已使用省级范围，可手动切换。'
              : null;
    });
    _scheduleEstimate();
  }

  /// 下拉切换只做缓存求和，真正的扫描线计算在后台进行。
  void _recompute() {
    if (_zoomCounts.isEmpty) {
      _estimate = 0;
      return;
    }
    var total = 0;
    for (var z = _minZoom; z <= _maxZoom; z++) {
      total += _zoomCounts[z] ?? 0;
    }
    _estimate = total;
  }

  List<List<List<List<double>>>>? get _currentPolygons {
    if (_scope == DownloadScope.city) return _city?.polygons;
    return _province?.polygons;
  }

  String get _areaName {
    if (_scope == DownloadScope.city && _city != null) {
      return '${_city!.province} ${_city!.name}';
    }
    return _province?.name ?? '';
  }

  void _scheduleEstimate() {
    final polygons = _currentPolygons;
    if (polygons == null) return;
    _estimateTimer?.cancel();
    final generation = ++_estimateGeneration;
    setState(() {
      _estimating = true;
      _recompute();
    });
    final maxAllowed = context.read<MapSettings>().effectiveSource.maxZoom;
    _estimateTimer = Timer(const Duration(milliseconds: 120), () async {
      final counts = await compute(_estimateZoomCounts, <dynamic>[
        polygons,
        6,
        maxAllowed,
      ]);
      if (!mounted || generation != _estimateGeneration) return;
      setState(() {
        _zoomCounts = counts;
        _estimating = false;
        _recompute();
      });
    });
  }

  Future<void> _locate() async {
    final loc = context.read<LocationProvider>();
    final ok = await loc.start(requestIfNeeded: true);
    if (!ok || !mounted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('无法定位，请检查系统定位权限与开关')));
      }
      return;
    }
    final p = await loc.acquireReliable();
    if (!mounted || p == null) return;
    final foundCity = findCityAt(_cities, p.latitude, p.longitude);
    final foundProvince = findProvinceAt(_provinces, p.latitude, p.longitude);
    if (foundCity == null && foundProvince == null) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('当前位置不在内置边界范围内，请手动选择区域')));
      return;
    }
    setState(() {
      if (foundCity != null) {
        _city = foundCity;
        _province = _provinces.firstWhere(
            (e) => e.name == foundCity.province,
            orElse: () => _province ?? _provinces.first);
        _scope = DownloadScope.city;
      } else if (foundProvince != null) {
        _province = foundProvince;
        _scope = DownloadScope.province;
      }
    });
    _scheduleEstimate();
  }

  Future<void> _start() async {
    final polygons = _currentPolygons;
    if (polygons == null || !_agreed) return;
    final areaName = _areaName;
    final settings = context.read<MapSettings>();
    final src = settings.effectiveSource;
    final zoomRange = clampZoomRange(_minZoom, _maxZoom, src.maxZoom);
    final minZ = zoomRange[0], maxZ = zoomRange[1];
    if (minZ > maxZ || _estimate <= 0) return;

    setState(() {
      _busy = true;
      _cancelled = false;
      _done = 0;
      _total = _estimate;
    });

    final dir = await getApplicationDocumentsDirectory();
    final id = const Uuid().v4();
    final outPath = p.join(dir.path, 'offline', '$id.mbtiles');
    final writer = MbTilesWriter(outPath);
    try {
      await writer.open();
      final tiles = <TileCoord>[];
      for (var z = minZ; z <= maxZ; z++) {
        tiles.addAll(tilesForPolygons(polygons, z));
      }
      final res = await TileDownloader.download(
        tiles: tiles,
        urlTemplate: settings.effectiveUrlTemplate,
        subdomains: src.subdomains,
        key: settings.tiandituKey,
        writer: writer,
        isCancelled: () => _cancelled,
        onProgress: (done, total) {
          if (mounted) setState(() => _done = done);
        },
      );
      if (res.cancelled) {
        await writer.discard();
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('已取消下载')));
        }
        return;
      }
      final name = '$areaName ${src.name} z$minZ-$maxZ';
      await writer.finish(
        name: name,
        coordSystem: src.coordSystem,
        minZoom: minZ,
        maxZoom: maxZ,
        tileCount: res.downloaded,
      );
      final countFile = File(outPath);
      final pkg = OfflinePackage(
        id: id,
        name: name,
        path: outPath,
        coordSystem: src.coordSystem,
        minZoom: minZ,
        maxZoom: maxZ,
        tileCount: res.downloaded,
        sizeBytes: await countFile.length(),
        importedAt: DateTime.now(),
      );
      await settings.addOfflinePackage(pkg);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('下载完成：${res.downloaded} 张瓦片'
              '${res.failed > 0 ? '，${res.failed} 张失败' : ''}')));
      Navigator.pop(context);
    } catch (e) {
      await writer.discard();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('下载失败：$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _zoomPicker(
    String label,
    int value,
    int maxAllowed,
    bool enabled,
    ValueChanged<int> onChanged,
  ) {
    final upper = maxAllowed.clamp(6, 19);
    return Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontSize: 12)),
        const SizedBox(height: 4),
        DropdownButtonFormField<int>(
          initialValue: value.clamp(6, upper),
          decoration: const InputDecoration(
              border: OutlineInputBorder(), isDense: true),
          items: List.generate(
            upper - 5,
            (i) => i + 6,
          ).map((z) => DropdownMenuItem(value: z, child: Text('z$z'))).toList(),
          onChanged: enabled
              ? (v) {
                  if (v != null) onChanged(v);
                }
              : null,
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<MapSettings>();
    final src = settings.effectiveSource;
    final progress = _total == 0 ? 0.0 : (_done / _total).clamp(0.0, 1.0);

    return Scaffold(
      appBar: AppBar(title: const Text('下载离线包')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('当前在线源：${src.name}',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          if (settings.usingCustomTemplate)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('镜像：${settings.effectiveUrlTemplate}',
                  style: const TextStyle(fontSize: 10, color: Colors.grey)),
            ),
          const SizedBox(height: 12),
          SegmentedButton<DownloadScope>(
            segments: const [
              ButtonSegment(
                  value: DownloadScope.city,
                  icon: Icon(Icons.location_city, size: 16),
                  label: Text('当前城市')),
              ButtonSegment(
                  value: DownloadScope.province,
                  icon: Icon(Icons.map, size: 16),
                  label: Text('整个省份')),
            ],
            selected: {_scope},
            onSelectionChanged: _busy
                ? null
                : (set) {
                    setState(() => _scope = set.first);
                    _scheduleEstimate();
                  },
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<Province>(
                initialValue: _province,
                isExpanded: true,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  labelText: '省份',
                  isDense: true,
                ),
                items: _provinces
                    .map((p) =>
                        DropdownMenuItem(value: p, child: Text(p.name)))
                    .toList(),
                onChanged: _busy
                    ? null
                    : (v) {
                        setState(() {
                          _province = v;
                          if (_scope == DownloadScope.city && v != null) {
                            _city = _cities.firstWhere(
                                (c) => c.province == v.name,
                                orElse: () => _cities.first);
                          }
                        });
                        _scheduleEstimate();
                      },
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : _locate,
              icon: const Icon(Icons.my_location, size: 18),
              label: const Text('定位'),
            ),
          ]),
          if (_scope == DownloadScope.city) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<City>(
              initialValue: _city,
              isExpanded: true,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                labelText: '城市',
                isDense: true,
              ),
              items: _cities
                  .where((c) => c.province == _province?.name)
                  .map((c) =>
                      DropdownMenuItem(value: c, child: Text(c.name)))
                  .toList(),
              onChanged: _busy
                  ? null
                  : (v) {
                      setState(() => _city = v);
                      _scheduleEstimate();
                    },
            ),
          ],
          if (_message != null) ...[
            const SizedBox(height: 8),
            Text(_message!,
                style: const TextStyle(fontSize: 12, color: Colors.orange)),
          ],
          const SizedBox(height: 16),
          Row(children: [
            _zoomPicker('最小层级', _minZoom, src.maxZoom, !_busy, (v) => setState(() {
                  _minZoom = v;
                  if (_maxZoom < v) _maxZoom = v;
                  _recompute();
                })),
            const SizedBox(width: 12),
            _zoomPicker('最大层级', _maxZoom, src.maxZoom, !_busy, (v) => setState(() {
                  _maxZoom = v;
                  if (_minZoom > v) _minZoom = v;
                  _recompute();
                })),
          ]),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('当前源最高支持 z${src.maxZoom}，已自动限制可选范围。',
                style: const TextStyle(fontSize: 11, color: Colors.grey)),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_estimating ? '正在估算瓦片数…' : '预计瓦片：$_estimate 张',
                    style: const TextStyle(fontSize: 14)),
                const SizedBox(height: 4),
                Text('按每张约 15 KB 估算，约 ${(_estimate * 15 / 1024).round()} MB。'
                    '实际以${_scope == DownloadScope.city ? '城市边界' : '省界轮廓'}与瓦片服务返回为准。',
                    style: const TextStyle(fontSize: 11, color: Colors.grey)),
                if (_estimate > 200000)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text('数量较大，建议缩小层级范围。',
                        style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context).colorScheme.error)),
                  ),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '提示：批量下载瓦片可能违反地图服务方的使用条款。'
            '请确认你已获得该源（或你的自定义镜像）的离线缓存授权；'
            '下载内容仅保存在本机，本应用不承担因第三方条款产生的责任。',
            style: const TextStyle(fontSize: 11, height: 1.5),
          ),
          CheckboxListTile(
            value: _agreed,
            onChanged: _busy ? null : (v) => setState(() => _agreed = v ?? false),
            title: const Text('我已确认并获得该瓦片源的离线缓存授权',
                style: TextStyle(fontSize: 12)),
            controlAffinity: ListTileControlAffinity.leading,
            dense: true,
          ),
          if (_busy) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(value: progress),
            const SizedBox(height: 6),
            Text('$_done / $_total 张${_cancelled ? '（正在取消…）' : ''}',
                style: const TextStyle(fontSize: 12)),
            TextButton(
              onPressed: () => setState(() => _cancelled = true),
              child: const Text('取消下载'),
            ),
          ],
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy ||
                    !_agreed ||
                    _currentPolygons == null ||
                    _estimate == 0
                ? null
                : _start,
            icon: const Icon(Icons.download),
            label: Text(_busy ? '下载中…' : '开始下载并生成离线包'),
          ),
        ],
      ),
    );
  }
}
