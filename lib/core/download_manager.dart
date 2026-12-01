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

class DownloadTask {
  final String id;
  final String areaName;
  final String provinceName;
  final String? cityName;
  final int minZoom;
  final int maxZoom;

  /// 下载时使用的源快照，中途改设置也不影响正在排队的任务。
  final String urlTemplate;
  final List<String> subdomains;
  final String tiandituKey;
  final CoordSystem coordSystem;
  final String outputPath;
  final DateTime createdAt;

  DownloadStatus status;
  int total;
  int done;
  String? error;

  DownloadTask({
    required this.id,
    required this.areaName,
    required this.provinceName,
    this.cityName,
    required this.minZoom,
    required this.maxZoom,
    required this.urlTemplate,
    required this.subdomains,
    required this.tiandituKey,
    required this.coordSystem,
    required this.outputPath,
    required this.createdAt,
    this.status = DownloadStatus.queued,
    this.total = 0,
    this.done = 0,
    this.error,
  });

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
        'status': status.name,
        'total': total,
        'done': done,
        'error': error,
      };

  factory DownloadTask.fromMap(Map<String, dynamic> m) => DownloadTask(
        id: m['id'] as String,
        areaName: m['areaName'] as String,
        provinceName: m['provinceName'] as String,
        cityName: m['cityName'] as String?,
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

  /// 返回 false 表示同区域同层级的任务已在队列中。
  Future<bool> enqueue({
    required String provinceName,
    String? cityName,
    required int minZoom,
    required int maxZoom,
  }) async {
    final areaName = cityName == null ? provinceName : '$provinceName $cityName';
    final duplicate = _tasks.any((t) =>
        t.isActive &&
        t.areaName == areaName &&
        t.minZoom == minZoom &&
        t.maxZoom == maxZoom);
    if (duplicate) return false;

    final src = settings.effectiveSource;
    final dir = await getApplicationDocumentsDirectory();
    final id = const Uuid().v4();
    final task = DownloadTask(
      id: id,
      areaName: areaName,
      provinceName: provinceName,
      cityName: cityName,
      minZoom: minZoom,
      maxZoom: maxZoom,
      urlTemplate: settings.effectiveUrlTemplate,
      subdomains: src.subdomains,
      tiandituKey: settings.tiandituKey,
      coordSystem: src.coordSystem,
      outputPath: p.join(dir.path, 'offline', '$id.mbtiles'),
      createdAt: DateTime.now(),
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

  Future<void> remove(String id) async {
    final f = File(_tasks.firstWhere((e) => e.id == id).outputPath);
    if (f.existsSync()) await f.delete();
    _tasks.removeWhere((e) => e.id == id);
    await _persist();
    notifyListeners();
  }

  Future<List<List<List<List<double>>>>?> _polygonsFor(DownloadTask t) async {
    if (t.cityName == null) {
      final provinces = await ProvinceRepository.load();
      for (final p in provinces) {
        if (p.name == t.provinceName) return p.polygons;
      }
      return null;
    }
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
    final writer = MbTilesWriter(task.outputPath);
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
      final file = File(task.outputPath);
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
