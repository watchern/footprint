import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/cities.dart';
import '../core/download_manager.dart';
import '../core/location_provider.dart';
import '../core/map_settings.dart';
import '../core/provinces.dart';

/// 城市离线包固定街道级层级 z13–z16，并按当前源上限夹紧。
List<int> cityZoomRange(int sourceMaxZoom) {
  final hi = sourceMaxZoom.clamp(6, 19);
  final maxZ = 16 < hi ? 16 : hi;
  final minZ = 13 < maxZ ? 13 : maxZ;
  return [minZ, maxZ];
}

/// 在后台 isolate 中逐层统计瓦片数，避免阻塞下拉交互。
Map<int, int> _estimateZoomCounts(List<dynamic> args) {
  final polygons = args[0] as List<List<List<List<double>>>>;
  return estimateTileCountsPerZoom(polygons, args[1] as int, args[2] as int);
}

/// 从在线底图源下载「当前城市 / 整个省份」的瓦片并生成离线包。
class OfflineDownloadPage extends StatefulWidget {
  const OfflineDownloadPage({super.key});

  @override
  State<OfflineDownloadPage> createState() => _OfflineDownloadPageState();
}

class _OfflineDownloadPageState extends State<OfflineDownloadPage> {
  List<Province> _provinces = [];
  Province? _province;
  List<City> _cities = [];
  City? _city;
  int _minZoom = 13;
  int _maxZoom = 16;
  bool _agreed = false;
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
    if (pos != null) {
      foundCity = findCityAt(cities, pos.latitude, pos.longitude);
    }
    if (!mounted) return;
    final zoomRange = cityZoomRange(maxAllowed);
    var province = provinces.first;
    City city = foundCity ?? cities.first;
    if (foundCity != null) {
      province = provinces.firstWhere((e) => e.name == foundCity!.province,
          orElse: () => province);
    } else {
      province = provinces.firstWhere((e) => e.name == city.province,
          orElse: () => province);
    }
    setState(() {
      _provinces = provinces;
      _cities = cities;
      _province = province;
      _city = city;
      _minZoom = zoomRange[0];
      _maxZoom = zoomRange[1];
      _message = pos == null
          ? '尚未获取当前位置，已默认选择 ${city.name}，可点「定位」自动识别所在城市。'
          : foundCity == null
              ? '当前位置未匹配到城市边界，已默认选择 ${city.name}，可手动切换。'
              : null;
    });
    _scheduleEstimate();
  }

  List<List<List<List<double>>>>? get _currentPolygons => _city?.polygons;

  String get _areaName =>
      _city == null ? '' : '${_city!.province} ${_city!.name}';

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
    if (foundCity == null) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('当前位置未匹配到城市边界，请手动选择城市')));
      return;
    }
    setState(() {
      _city = foundCity;
      _province = _provinces.firstWhere((e) => e.name == foundCity.province,
          orElse: () => _province ?? _provinces.first);
    });
    _scheduleEstimate();
  }

  Future<void> _enqueue() async {
    final province = _province;
    if (province == null || !_agreed || _estimate <= 0) return;
    final manager = context.read<DownloadManager>();
    final city = _city;
    if (city == null) return;
    final ok = await manager.enqueue(
      provinceName: province.name,
      cityName: city.name,
      minZoom: _minZoom,
      maxZoom: _maxZoom,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok
            ? '「$_areaName」已加入下载队列，可继续添加其他城市'
            : '该城市的下载已在队列中')));
  }

  Widget _queueSection(DownloadManager manager) {
    if (manager.tasks.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        const Text('下载队列',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
        const SizedBox(height: 8),
        ...manager.tasks.map((t) {
          final progress = t.total == 0
              ? 0.0
              : (t.done / t.total).clamp(0.0, 1.0);
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                      child: Text(t.areaName,
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w500))),
                  Text(t.statusLabel,
                      style: TextStyle(
                          fontSize: 12,
                          color: t.status == DownloadStatus.failed
                              ? Theme.of(context).colorScheme.error
                              : Theme.of(context).colorScheme.primary)),
                ]),
                const SizedBox(height: 4),
                Text('z${t.minZoom}-${t.maxZoom} · ${t.done}/${t.total} 张',
                    style: const TextStyle(fontSize: 11)),
                if (t.status == DownloadStatus.running ||
                    t.status == DownloadStatus.queued ||
                    t.status == DownloadStatus.paused)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: LinearProgressIndicator(value: progress),
                  ),
                if (t.error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(t.error!,
                        style: TextStyle(
                            fontSize: 11,
                            color: Theme.of(context).colorScheme.error)),
                  ),
                Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  if (t.status == DownloadStatus.running ||
                      t.status == DownloadStatus.queued)
                    TextButton(
                        onPressed: () => manager.pause(t.id),
                        child: const Text('暂停')),
                  if (t.status == DownloadStatus.paused ||
                      t.status == DownloadStatus.failed)
                    TextButton(
                        onPressed: () => manager.resume(t.id),
                        child: const Text('继续')),
                  TextButton(
                      onPressed: () => manager.cancel(t.id),
                      child: Text(t.status == DownloadStatus.done
                          ? '移除记录'
                          : '取消')),
                ]),
              ]),
            ),
          );
        }),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<MapSettings>();
    final manager = context.watch<DownloadManager>();
    final src = settings.effectiveSource;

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
          const Text('选择要下载的城市',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<Province>(
                initialValue: _province,
                isExpanded: true,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  labelText: '省份（用于筛选城市）',
                  isDense: true,
                ),
                items: _provinces
                    .map((p) =>
                        DropdownMenuItem(value: p, child: Text(p.name)))
                    .toList(),
                onChanged: (v) {
                  setState(() {
                    _province = v;
                    if (v != null) {
                      _city = _cities.firstWhere((c) => c.province == v.name,
                          orElse: () => _cities.first);
                    }
                  });
                  _scheduleEstimate();
                },
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: _locate,
              icon: const Icon(Icons.my_location, size: 18),
              label: const Text('定位'),
            ),
          ]),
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
                .map((c) => DropdownMenuItem(value: c, child: Text(c.name)))
                .toList(),
            onChanged: (v) {
              setState(() => _city = v);
              _scheduleEstimate();
            },
          ),
          if (_message != null) ...[
            const SizedBox(height: 8),
            Text(_message!,
                style: const TextStyle(fontSize: 12, color: Colors.orange)),
          ],
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest
                  .withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '下载层级：z$_minZoom${_minZoom == _maxZoom ? '' : '–z$_maxZoom'}'
              '（城市街道级，固定层级）',
              style: const TextStyle(fontSize: 13),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('当前源最高支持 z${src.maxZoom}，层级已自动限制。',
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
                    '实际以城市边界与瓦片服务返回为准。',
                    style: const TextStyle(fontSize: 11, color: Colors.grey)),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '提示：批量下载瓦片可能违反地图服务方的使用条款。'
            '请确认你已获得该源（或你的自定义镜像）的离线缓存授权；'
            '下载内容仅保存在本机。下载任务在退出本页后仍会继续，可排队多个城市；'
            '同一城市且同一底图源只保留一份离线包，重复下载会覆盖旧包。',
            style: const TextStyle(fontSize: 11, height: 1.5),
          ),
          CheckboxListTile(
            value: _agreed,
            onChanged: (v) => setState(() => _agreed = v ?? false),
            title: const Text('我已确认并获得该瓦片源的离线缓存授权',
                style: TextStyle(fontSize: 12)),
            controlAffinity: ListTileControlAffinity.leading,
            dense: true,
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: !_agreed || _currentPolygons == null || _estimate == 0
                ? null
                : _enqueue,
            icon: const Icon(Icons.add_task),
            label: const Text('加入下载队列'),
          ),
          _queueSection(manager),
        ],
      ),
    );
  }
}
