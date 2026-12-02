import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'live_recording.dart';
import 'models.dart';

/// 本地 SQLite 数据库。所有数据只存在用户设备上。
class AppDb {
  static Database? _db;

  /// 仅供测试使用：重置数据库连接
  @visibleForTesting
  static Future<void> resetForTest() async {
    await _db?.close();
    _db = null;
  }

  static Future<Database> _open() async {
    if (_db != null) return _db!;
    final dir = await getDatabasesPath();
    _db = await openDatabase(
      p.join(dir, 'footprints.db'),
      version: 2,
      onCreate: (db, v) async {
        await db.execute('''
          CREATE TABLE settings(
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
          )''');
        await db.execute('''
          CREATE TABLE sessions(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            type TEXT NOT NULL,
            startedAt INTEGER NOT NULL,
            endedAt INTEGER,
            distance REAL NOT NULL DEFAULT 0,
            duration INTEGER NOT NULL DEFAULT 0,
            maxSpeed REAL NOT NULL DEFAULT 0,
            avgSpeed REAL NOT NULL DEFAULT 0,
            pointCount INTEGER NOT NULL DEFAULT 0
          )''');
        await db.execute('''
          CREATE TABLE points(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            sessionId INTEGER NOT NULL,
            lat REAL NOT NULL,
            lng REAL NOT NULL,
            ts INTEGER NOT NULL,
            speed REAL NOT NULL DEFAULT 0,
            altitude REAL NOT NULL DEFAULT 0,
            FOREIGN KEY(sessionId) REFERENCES sessions(id) ON DELETE CASCADE
          )''');
        await db.execute('CREATE INDEX idx_points_session ON points(sessionId)');
        await _createLiveTables(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await _createLiveTables(db);
      },
    );
    return _db!;
  }

  /// 「边记录边保存」的实时缓冲表：记录过程中分批写入，
  /// 进程被系统杀死时已写入的点不会丢失，可在下次启动时恢复成完整记录。
  static Future<void> _createLiveTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS live_points(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        lat REAL NOT NULL,
        lng REAL NOT NULL,
        ts INTEGER NOT NULL,
        speed REAL NOT NULL DEFAULT 0,
        altitude REAL NOT NULL DEFAULT 0
      )''');
  }

  /// 通用设置项读取（键值对）
  static Future<String?> getSetting(String key) async {
    final db = await _open();
    final rows = await db.query('settings', where: 'key=?', whereArgs: [key]);
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  /// 通用设置项写入
  static Future<void> setSetting(String key, String value) async {
    final db = await _open();
    await db.insert('settings', {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// 「自动生成账号」：首次启动在本地生成一个 UUID 作为数据主键。
  /// 该 ID 只存在于设备数据库中，没有任何服务器交互。
  static Future<String> localId() async {
    final db = await _open();
    final rows = await db.query('settings', where: 'key=?', whereArgs: ['local_id']);
    if (rows.isNotEmpty) return rows.first['value'] as String;
    final id = const Uuid().v4();
    await db.insert('settings', {'key': 'local_id', 'value': id});
    return id;
  }

  static Future<List<Session>> sessions() async {
    final db = await _open();
    final rows = await db.query('sessions', orderBy: 'startedAt DESC');
    return rows.map(Session.fromMap).toList();
  }

  static Future<List<TrackPoint>> points(int sessionId) async {
    final db = await _open();
    final rows = await db
        .query('points', where: 'sessionId=?', whereArgs: [sessionId], orderBy: 'ts ASC');
    return rows.map(TrackPoint.fromMap).toList();
  }

  static Future<Session> insertSession(Session s, List<TrackPoint> pts) async {
    final db = await _open();
    final id = await db.transaction<int>((txn) async {
      final sid = await txn.insert('sessions', s.toMap());
      final batch = txn.batch();
      for (final pt in pts) {
        batch.insert('points', pt.toMap(sid));
      }
      await batch.commit(noResult: true);
      return sid;
    });
    return Session(
      id: id,
      type: s.type,
      startedAt: s.startedAt,
      endedAt: s.endedAt,
      distance: s.distance,
      duration: s.duration,
      maxSpeed: s.maxSpeed,
      avgSpeed: s.avgSpeed,
      pointCount: s.pointCount,
    );
  }

  /// 批量导入一条完整轨迹（会话 + 点），每条轨迹一个事务
  static Future<void> insertTrack(
    Session session,
    List<TrackPoint> points,
  ) async {
    final db = await _open();
    await db.transaction<void>((txn) async {
      final sid = await txn.insert('sessions', session.toMap());
      final batch = txn.batch();
      for (final pt in points) {
        batch.insert('points', pt.toMap(sid));
      }
      await batch.commit(noResult: true);
    });
  }

  // ---------------------------------------------------------------------------
  // 实时缓冲（「边记录边保存」）
  //
  // 记录过程中把轨迹点分批写入 live_points 表。这样即使进程被系统杀死，
  // 已经采集到的点也不会丢失，下次启动可以从缓冲中恢复出一条完整记录。
  // ---------------------------------------------------------------------------

  /// 开始一次新的实时记录：清空上一次残留的缓冲并记录会话元信息。
  static Future<void> beginLiveSession({
    required String type,
    required int startedAt,
  }) async {
    final db = await _open();
    await db.delete('live_points');
    await setSetting('live_session', jsonEncode({
      'type': type,
      'startedAt': startedAt,
    }));
  }

  /// 把一批轨迹点写入实时缓冲。
  static Future<void> appendLivePoints(List<TrackPoint> pts) async {
    if (pts.isEmpty) return;
    final db = await _open();
    final batch = db.batch();
    for (final pt in pts) {
      batch.insert('live_points', {
        'lat': pt.lat,
        'lng': pt.lng,
        'ts': pt.ts,
        'speed': pt.speed,
        'altitude': pt.altitude,
      });
    }
    await batch.commit(noResult: true);
  }

  /// 读取实时缓冲中的全部点（按时间升序）。
  static Future<List<TrackPoint>> livePoints() async {
    final db = await _open();
    final rows = await db.query('live_points', orderBy: 'ts ASC, id ASC');
    return rows.map((r) {
      return TrackPoint(
        id: r['id'] as int?,
        sessionId: 0,
        lat: (r['lat'] as num).toDouble(),
        lng: (r['lng'] as num).toDouble(),
        ts: r['ts'] as int,
        speed: (r['speed'] as num?)?.toDouble() ?? 0,
        altitude: (r['altitude'] as num?)?.toDouble() ?? 0,
      );
    }).toList();
  }

  /// 读取当前实时会话的元信息；没有进行中的会话时返回 null。
  static Future<LiveSession?> liveSession() async {
    final raw = await getSetting('live_session');
    if (raw == null || raw.isEmpty) return null;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return LiveSession(
        type: m['type'] as String,
        startedAt: (m['startedAt'] as num).toInt(),
      );
    } catch (_) {
      return null;
    }
  }

  /// 结束实时会话：把缓冲中的点转成一条正式记录写入会话表。
  ///
  /// 统计口径与记录过程中完全一致；点数不足或累计里程为 0 的按既有规则不保存，
  /// 但缓冲会被清空，不会残留脏数据。
  static Future<Session?> commitLiveSession() async {
    final meta = await liveSession();
    if (meta == null) return null;
    final pts = await livePoints();
    final stats = computeLiveStats(pts, startedAt: meta.startedAt);
    if (!shouldKeepLive(stats)) {
      await clearLiveSession();
      return null;
    }
    final endedAt = pts.isEmpty ? meta.startedAt : pts.last.ts;
    final s = Session(
      type: meta.type,
      startedAt: meta.startedAt,
      endedAt: endedAt,
      distance: stats.distance,
      duration: stats.duration,
      maxSpeed: stats.maxSpeed,
      avgSpeed: stats.avgSpeed,
      pointCount: stats.pointCount,
    );
    await insertSession(s, pts);
    await clearLiveSession();
    return s;
  }

  /// 丢弃实时缓冲（放弃本次记录）。
  static Future<void> clearLiveSession() async {
    final db = await _open();
    await db.delete('live_points');
    await setSetting('live_session', '');
  }

  /// 汇总统计：总里程、总时长、记录次数、记录天数
  static Future<Map<String, num>> totals() async {
    final db = await _open();
    final rows = await db.rawQuery('''
      SELECT COALESCE(SUM(distance),0) AS dist,
             COALESCE(SUM(duration),0) AS dur,
             COUNT(*) AS cnt,
             COUNT(DISTINCT date(startedAt/1000, 'unixepoch', 'localtime')) AS days
      FROM sessions''');
    final r = rows.first;
    return {
      'distance': r['dist'] as num,
      'duration': r['dur'] as num,
      'count': r['cnt'] as num,
      'days': r['days'] as num,
    };
  }
}
