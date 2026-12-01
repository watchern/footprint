/// 按 XYZ 模板抓取瓦片并写入 MBTiles 生成器。
library;

import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'mbtiles_writer.dart';
import 'provinces.dart';

class TileFetchResult {
  int downloaded;
  int failed;
  bool cancelled;

  TileFetchResult({
    this.downloaded = 0,
    this.failed = 0,
    this.cancelled = false,
  });
}

/// 把 XYZ 模板展开成可请求的 URL。
/// 天地图模板中的 {key} 由用户填写的 Key 替换；{s} 用子域名轮询。
String resolveTileUrl({
  required String template,
  required List<String> subdomains,
  required String? key,
  required int z,
  required int x,
  required int y,
}) {
  final s = subdomains.isEmpty
      ? ''
      : subdomains[(x + y) % subdomains.length];
  return template
      .replaceAll('{s}', s)
      .replaceAll('{z}', '$z')
      .replaceAll('{x}', '$x')
      .replaceAll('{y}', '$y')
      .replaceAll('{key}', key ?? '');
}

class TileDownloader {
  /// 顺序分批抓取，避免对瓦片服务造成瞬时压力。
  static Future<TileFetchResult> download({
    required Iterable<TileCoord> tiles,
    required String urlTemplate,
    required List<String> subdomains,
    required String? key,
    required MbTilesWriter writer,
    required void Function(int done, int total) onProgress,
    required bool Function() isCancelled,
  }) async {
    final list = tiles.toList(growable: false);
    final result = TileFetchResult();
    final client = http.Client();
    try {
      const batchSize = 4;
      for (var start = 0; start < list.length; start += batchSize) {
        if (isCancelled()) {
          result.cancelled = true;
          break;
        }
        final end = (start + batchSize < list.length)
            ? start + batchSize
            : list.length;
        final batch = list.sublist(start, end);
        await Future.wait(batch.map((t) async {
          try {
            final url = resolveTileUrl(
              template: urlTemplate,
              subdomains: subdomains,
              key: key,
              z: t.z,
              x: t.x,
              y: t.y,
            );
            final resp = await client.get(Uri.parse(url));
            if (resp.statusCode == 200 && resp.bodyBytes.isNotEmpty) {
              await writer.writeTile(
                  t.z, t.x, t.y, Uint8List.fromList(resp.bodyBytes));
              result.downloaded++;
            } else {
              result.failed++;
            }
          } catch (_) {
            result.failed++;
          }
        }));
        onProgress(end, list.length);
      }
    } finally {
      client.close();
    }
    return result;
  }
}
