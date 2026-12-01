/// 将下载的瓦片写入标准 MBTiles（SQLite）文件。
///
/// MBTiles 的 tile_row 为 TMS 编号，写入时需把 XYZ 的 y 翻转。
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import 'mbtiles.dart';
import 'tile_source.dart';

class MbTilesWriter {
  final String path;
  Database? _db;

  MbTilesWriter(this.path);

  Future<void> open() async {
    final dir = Directory(File(path).parent.path);
    if (!dir.existsSync()) await dir.create(recursive: true);
    _db = await openDatabase(
      path,
      version: 1,
      singleInstance: false,
      onCreate: (db, _) async {
        await db.execute(
          'CREATE TABLE metadata (name TEXT, value TEXT)',
        );
        await db.execute(
          'CREATE TABLE tiles (zoom_level INTEGER, tile_column INTEGER, '
          'tile_row INTEGER, tile_data BLOB)',
        );
        await db.execute(
          'CREATE UNIQUE INDEX tile_index ON tiles '
          '(zoom_level, tile_column, tile_row)',
        );
      },
    );
  }

  Future<void> writeTile(int z, int x, int y, Uint8List bytes) async {
    final db = _db;
    if (db == null) return;
    await db.insert(
      'tiles',
      {
        'zoom_level': z,
        'tile_column': x,
        'tile_row': mbtilesRow(z, y),
        'tile_data': bytes,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 已完成（可续传）的瓦片键，键格式为 z/x/y（XYZ 的 y）。
  Future<Set<String>> existingTileKeys() async {
    final db = _db;
    if (db == null) return <String>{};
    final rows = await db.query('tiles',
        columns: ['zoom_level', 'tile_column', 'tile_row']);
    return rows.map((r) {
      final z = (r['zoom_level'] as num).toInt();
      final x = (r['tile_column'] as num).toInt();
      final row = (r['tile_row'] as num).toInt();
      return '$z/$x/${mbtilesRow(z, row)}';
    }).toSet();
  }

  /// 暂停时保留已下载瓦片，仅关闭数据库供下次续传。
  Future<void> closeForResume() async {
    await _db?.close();
    _db = null;
  }

  Future<void> finish({
    required String name,
    required CoordSystem coordSystem,
    required int minZoom,
    required int maxZoom,
    required int tileCount,
  }) async {
    final db = _db;
    if (db == null) return;
    final meta = <String, String>{
      'name': name,
      'format': 'png',
      'bounds': '',
      'center': '',
      'minzoom': '$minZoom',
      'maxzoom': '$maxZoom',
      'type': 'baselayer',
      'attribution': '由用户下载并缓存，版权归原瓦片服务方所有',
      'coordSystem': coordSystem.name,
      'tileCount': '$tileCount',
      'generatedAt': DateTime.now().toIso8601String(),
    };
    final batch = db.batch();
    for (final entry in meta.entries) {
      batch.insert('metadata', {'name': entry.key, 'value': entry.value});
    }
    await batch.commit(noResult: true);
    await db.close();
    _db = null;
  }

  /// 取消或失败时丢弃半成品，避免污染离线包列表。
  Future<void> discard() async {
    try {
      await _db?.close();
    } catch (_) {}
    _db = null;
    try {
      final f = File(path);
      if (f.existsSync()) await f.delete();
    } catch (_) {}
  }
}
