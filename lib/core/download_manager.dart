/// 全局离线包下载队列。
///
/// 任务写入本地设置表，页面退出或 App 重启后仍可继续；每个任务对应一个
/// 独立的 MBTiles 文件，续传时跳过文件中已有的瓦片。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'cities.dart';
import 'db.dart';
import 'map_settings.dart';
import 'mbtiles_writer.dart';
import 'provinces.dart';
import 'tile_downloader.dart';
import 'tile_source.dart';

enum DownloadStatus { queued, running, paused, done, cancelled, failed }

/// 同一城市 + 同一底图源模板只对应一个离线包 id，重复下载会覆盖旧包。
String offlinePackageKey(
  String provinceName,
  String cityName,
  String urlTemplate,
) =>
    const Uuid().v5(
      Namespace.url.value,
      '$provinceName|$cityName|$urlTemplate',
    );

class DownloadTask {
  final String id;
  final String areaName;
  final String provinceName;
  final String cityName;
  final int minZoom;
  final int maxZoom;

  /// 下载时使用的源快照，中途改设置也不影响正在排队的任务。
  final String urlTemplate;
  final List<String> subdomains;
  final String tiandituKey;
  final CoordSystem coordSystem;
  final String outputPath;
  final DateTime createdAt;

  /// 源是否为卫星影像（决定深色主题下是否反色）。
  final bool isSatellite;

  DownloadStatus status;
  int total;
  int done;
  String? error;

  DownloadTask({
    required this.id,
    required this.areaName,
    required this.provinceName,
    required this.cityName,
    required this.minZoom,
    required this.maxZoom,
    required this.urlTemplate,
    required this.subdomains,
    required this.tiandituKey,
    required this.coordSystem,
    required this.outputPath,
    required this.createdAt,
    this.isSatellite = false,
    this.status = DownloadStatus.queued,
    this.total = 0,
    this.done = 0,
    this.error,
  });

  /// 下载过程中的临时文件；成功后再原子替换正式离线包。
  String get tempPath => '$outputPath.downloading';

  bool get isActive =>
      status == DownloadStatus.queued || status == DownloadStatus.running;

  Map<String, dynamic> toMap() => {
        'id': id,
        'areaName': areaName,
        'provinceName': provinceName,
        'cityName': cityName,
        'minZoom': minZoom,
        'maxZoom': maxZoom,
        'urlTemplate': urlTemplate,
        'subdomains': subdomains,
        'tiandituKey': tiandituKey,
        'coordSystem': coordSystem.name,
        'outputPath': outputPath,
        'createdAt': createdAt.millisecondsSinceEpoch,
        'isSatellite': isSatellite,
        'status': status.name,
        'total': total,
        'done': done,
        'error': error,
      };

  factory DownloadTask.fromMap(Map<String, dynamic> m) => DownloadTask(
        id: m['id'] as String,
        areaName: m['areaName'] as String,
        provinceName: m['provinceName'] as String,
        cityName: m['cityName'] as String? ?? '',
        minZoom: (m['minZoom'] as num).toInt(),
        maxZoom: (m['maxZoom'] as num).toInt(),
        urlTemplate: m['urlTemplate'] as String,
        subdomains: (m['subdomains'] as List? ?? [])
            .map((e) => e.toString())
            .toList(),
        tiandituKey: m['tiandituKey'] as String? ?? '',
        coordSystem: CoordSystem.values.firstWhere(
          (e) => e.name == m['coordSystem'],
          orElse: () => CoordSystem.wgs84,
        ),
        outputPath: m['outputPath'] as String,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
            (m['createdAt'] as num).toInt()),
        isSatellite: m['isSatellite'] as bool? ?? false,
        status: DownloadStatus.values.firstWhere(
          (e) => e.name == m['status'],
          orElse: () => DownloadStatus.queued,
        ),
        total: (m['total'] as num?)?.toInt() ?? 0,
        done: (m['done'] as num?)?.toInt() ?? 0,
        error: m['error'] as String?,
      );

  String get statusLabel => switch (status) {
        DownloadStatus.queued => '排队中',
        DownloadStatus.running => '下载中',
        DownloadStatus.paused => '已暂停',
        DownloadStatus.done => '已完成',
        DownloadStatus.cancelled => '已取消',
        DownloadStatus.failed => '失败',
      };
}

class DownloadManager extends ChangeNotifier {
  static const _storeKey = 'offline_download_queue';

  final MapSettings settings;
  List<DownloadTask> _tasks = [];
  bool _pumping = false;
  bool _loaded = false;

  DownloadManager(this.settings);

  List<DownloadTask> get tasks => List.unmodifiable(_tasks);
  bool get loaded => _loaded;
  DownloadTask? get current {
    for (final t in _tasks) {
      if (t.status == DownloadStatus.running) return t;
    }
    return null;
  }

  Future<void> load() async {
    if (_loaded) return;
    final raw = await AppDb.getSetting(_storeKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw) as List;
        _tasks = list
            .map((e) => DownloadTask.fromMap(Map<String, dynamic>.from(e as Map)))
            .where((t) => t.cityName.isNotEmpty)
            .toList();
        // 上次运行中被中断的任务重新入队，已下载瓦片会被跳过。
        for (final t in _tasks) {
          if (t.isActive) {
            t.status = DownloadStatus.queued;
            t.error = null;
          }
        }
      } catch (_) {
        _tasks = [];
      }
    }
    _loaded = true;
    notifyListeners();
    _pump();
  }

  Future<void> _persist() async {
    await AppDb.setSetting(
      _storeKey,
      jsonEncode(_tasks.map((t) => t.toMap()).toList()),
    );
  }

  /// 返回 false 表示该城市 + 该底图源已有正在进行的任务。
  /// 已完成的历史任务会被新任务替换，成功后覆盖旧离线包。
  Future<bool> enqueue({
    required String provinceName,
    required String cityName,
    required int minZoom,
    required int maxZoom,
  }) async {
    final urlTemplate = settings.effectiveUrlTemplate;
    final id = offlinePackageKey(provinceName, cityName, urlTemplate);
    if (_tasks.any((t) => t.id == id && t.isActive)) return false;

    final src = settings.effectiveSource;
    final dir = await getApplicationDocumentsDirectory();
    // 保留已完成任务的离线包记录，只移除队列里的旧条目。
    _tasks.removeWhere((t) => t.id == id);
    final task = DownloadTask(
      id: id,
      areaName: '$provinceName $cityName',
      provinceName: provinceName,
      cityName: cityName,
      minZoom: minZoom,
      maxZoom: maxZoom,
      urlTemplate: urlTemplate,
      subdomains: src.subdomains,
      tiandituKey: settings.tiandituKey,
      coordSystem: src.coordSystem,
      outputPath: p.join(dir.path, 'offline', '$id.mbtiles'),
      createdAt: DateTime.now(),
      isSatellite: src.isSatellite,
    );
    _tasks.insert(0, task);
    await _persist();
    notifyListeners();
    _pump();
    return true;
  }

  Future<void> pause(String id) async {
    final t = _tasks.firstWhere((e) => e.id == id);
    if (t.status == DownloadStatus.running ||
        t.status == DownloadStatus.queued) {
      t.status = DownloadStatus.paused;
      await _persist();
      notifyListeners();
    }
  }

  Future<void> resume(String id) async {
    final t = _tasks.firstWhere((e) => e.id == id);
    if (t.status == DownloadStatus.paused || t.status == DownloadStatus.failed) {
      t.status = DownloadStatus.queued;
      t.error = null;
      await _persist();
      notifyListeners();
      _pump();
    }
  }

  Future<void> cancel(String id) async {
    final t = _tasks.firstWhere((e) => e.id == id);
    if (t.status == DownloadStatus.done) {
      _tasks.removeWhere((e) => e.id == id);
    } else {
      t.status = DownloadStatus.cancelled;
    }
    await _persist();
    notifyListeners();
    if (t.status == DownloadStatus.cancelled) _pump();
  }

  /// 只移除任务记录，不删除已生成的离线包；删除离线包请在设置页操作。
  Future<void> remove(String id) async {
    final temp = File(_tasks.firstWhere((e) => e.id == id).tempPath);
    if (temp.existsSync()) await temp.delete();
    _tasks.removeWhere((e) => e.id == id);
    await _persist();
    notifyListeners();
  }

  Future<List<List<List<List<double>>>>?> _polygonsFor(DownloadTask t) async {
    final cities = await CityRepository.load();
    for (final c in cities) {
      if (c.province == t.provinceName && c.name == t.cityName) {
        return c.polygons;
      }
    }
    return null;
  }

  Future<void> _pump() async {
    if (_pumping || !_loaded) return;
    _pumping = true;
    try {
      while (true) {
        DownloadTask? next;
        for (final t in _tasks) {
          if (t.status == DownloadStatus.queued) {
            next = t;
            break;
          }
        }
        if (next == null) break;
        await _run(next);
      }
    } finally {
      _pumping = false;
    }
  }

  Future<void> _run(DownloadTask task) async {
    task.status = DownloadStatus.running;
    task.error = null;
    notifyListeners();

    final dir = File(task.outputPath).parent;
    if (!dir.existsSync()) await dir.create(recursive: true);
    final writer = MbTilesWriter(task.tempPath);
    try {
      await writer.open();
      final polygons = await _polygonsFor(task);
      if (polygons == null) throw const FileSystemException('找不到该区域的边界数据');

      final allTiles = <TileCoord>[];
      for (var z = task.minZoom; z <= task.maxZoom; z++) {
        allTiles.addAll(tilesForPolygons(polygons, z));
      }
      final existing = await writer.existingTileKeys();
      final pending = allTiles
          .where((t) => !existing.contains('${t.z}/${t.x}/${t.y}'))
          .toList();
      task.total = allTiles.length;
      task.done = existing.length;
      notifyListeners();

      final result = await TileDownloader.download(
        tiles: pending,
        urlTemplate: task.urlTemplate,
        subdomains: task.subdomains,
        key: task.tiandituKey,
        writer: writer,
        isCancelled: () => task.status != DownloadStatus.running,
        onProgress: (done, total) {
          task.done = existing.length + done;
          notifyListeners();
        },
      );

      if (task.status == DownloadStatus.paused ||
          task.status == DownloadStatus.cancelled) {
        await writer.closeForResume();
        if (task.status == DownloadStatus.cancelled) {
          await writer.discard();
          _tasks.removeWhere((e) => e.id == task.id);
        }
        await _persist();
        notifyListeners();
        return;
      }
      if (result.cancelled) {
        await writer.closeForResume();
        return;
      }

      await writer.finish(
        name: '${task.areaName} z${task.minZoom}-${task.maxZoom}',
        coordSystem: task.coordSystem,
        minZoom: task.minZoom,
        maxZoom: task.maxZoom,
        tileCount: task.done,
      );
      // 同城市 + 同源只保留一份：用新包原子替换旧文件与旧登记。
      if (settings.activeOfflineId == task.id) {
        await settings.setActiveOffline(null);
      }
      final old = File(task.outputPath);
      if (old.existsSync()) await old.delete();
      final file = await File(task.tempPath).rename(task.outputPath);
      await settings.addOfflinePackage(OfflinePackage(
        id: task.id,
        name: '${task.areaName} z${task.minZoom}-${task.maxZoom}',
        path: task.outputPath,
        coordSystem: task.coordSystem,
        minZoom: task.minZoom,
        maxZoom: task.maxZoom,
        tileCount: task.done,
        sizeBytes: await file.length(),
        importedAt: DateTime.now(),
        isSatellite: task.isSatellite,
      ));
      task.status = DownloadStatus.done;
      task.done = task.total;
      await _persist();
      notifyListeners();
    } catch (e) {
      await writer.discard();
      task.status = DownloadStatus.failed;
      task.error = e.toString();
      await _persist();
      notifyListeners();
    }
  }
}
