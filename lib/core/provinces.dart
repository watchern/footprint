/// 省级行政区边界与瓦片范围计算。
///
/// 数据来源：阿里云 DataV GeoAtlas 省级边界（GCJ-02），已做坐标精度简化并内置为 asset。
/// 包含台湾省、香港、澳门与南海诸岛，符合国家标准地图的领土表达要求。
///
/// 定位点是 WGS-84，判定省份前先转换为 GCJ-02 再与边界作点面判断。
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';

import 'geo.dart';

class Province {
  final String name;
  final String adcode;

  /// 多边形列表；每个多边形第一 ring 为外环，其余为孔洞。
  /// 点的顺序为 [lng, lat]，坐标系 GCJ-02。
  final List<List<List<List<double>>>> polygons;

  const Province({
    required this.name,
    required this.adcode,
    required this.polygons,
  });

  List<double> get bounds {
    double minLng = 180, minLat = 90, maxLng = -180, maxLat = -90;
    for (final poly in polygons) {
      for (final ring in poly) {
        for (final p in ring) {
          if (p[0] < minLng) minLng = p[0];
          if (p[0] > maxLng) maxLng = p[0];
          if (p[1] < minLat) minLat = p[1];
          if (p[1] > maxLat) maxLat = p[1];
        }
      }
    }
    return [minLng, minLat, maxLng, maxLat];
  }
}

class ProvinceRepository {
  static List<Province>? _cache;

  static Future<List<Province>> load() async {
    final cached = _cache;
    if (cached != null) return cached;
    final text = await rootBundle.loadString(
        'assets/china_provinces_simplified.json');
    final root = jsonDecode(text) as Map<String, dynamic>;
    final list = (root['provinces'] as List)
        .map((e) {
          final m = Map<String, dynamic>.from(e as Map);
          final polys = (m['polygons'] as List).map((poly) {
            return (poly as List).map((ring) {
              return (ring as List).map((p) {
                final q = p as List;
                return <double>[(q[0] as num).toDouble(), (q[1] as num).toDouble()];
              }).toList();
            }).toList();
          }).toList();
          return Province(
            name: m['name'] as String,
            adcode: m['adcode'] as String,
            polygons: polys,
          );
        })
        .toList();
    _cache = list;
    return list;
  }
}

/// 用 WGS-84 定位点查找所在省份（边界为 GCJ-02，故先转换）。
Province? findProvinceAt(
  Iterable<Province> provinces,
  double lat,
  double lng,
) {
  final g = wgs84ToGcj02(lat, lng);
  final glat = g[0], glng = g[1];
  for (final p in provinces) {
    final b = p.bounds;
    if (glng < b[0] || glng > b[2] || glat < b[1] || glat > b[3]) continue;
    for (final poly in p.polygons) {
      if (pointInPolygon(poly, glng, glat)) return p;
    }
  }
  return null;
}

/// 奇偶规则点面判断：外环包含且不在孔洞内即为省内。
bool pointInPolygon(List<List<List<double>>> polygon, double lng, double lat) {
  if (!pointInRing(polygon.first, lng, lat)) return false;
  for (var i = 1; i < polygon.length; i++) {
    if (pointInRing(polygon[i], lng, lat)) return false;
  }
  return true;
}

bool pointInRing(List<List<double>> ring, double lng, double lat) {
  var inside = false;
  for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    final xi = ring[i][0], yi = ring[i][1];
    final xj = ring[j][0], yj = ring[j][1];
    final intersect = ((yi > lat) != (yj > lat)) &&
        (lng < (xj - xi) * (lat - yi) / (yj - yi) + xi);
    if (intersect) inside = !inside;
  }
  return inside;
}

class TileCoord {
  final int z, x, y;
  const TileCoord(this.z, this.x, this.y);

  @override
  bool operator ==(Object other) =>
      other is TileCoord && other.z == z && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(z, x, y);

  @override
  String toString() => '$z/$x/$y';
}

int _n(int z) => 1 << z;

int tileXFromLng(double lng, int z) {
  final n = _n(z).toDouble();
  final x = (lng + 180.0) / 360.0 * n;
  return x.floor().clamp(0, _n(z) - 1);
}

int tileYFromLat(double lat, int z) {
  final n = _n(z).toDouble();
  final rad = lat * math.pi / 180.0;
  final y = (1.0 -
          math.log(math.tan(rad) + 1.0 / math.cos(rad)) / math.pi) /
      2.0 *
      n;
  return y.floor().clamp(0, _n(z) - 1);
}

double _fractionalX(double lng, int z) =>
    (lng + 180.0) / 360.0 * _n(z);

double _fractionalY(double lat, int z) {
  final rad = lat * math.pi / 180.0;
  return (1.0 -
          math.log(math.tan(rad) + 1.0 / math.cos(rad)) / math.pi) /
      2.0 *
      _n(z);
}

/// 省界外接矩形在该层级的瓦片范围（用于预估与兜底）。
List<int> tileRangeForBounds(
  List<double> bounds,
  int z,
) {
  final minX = tileXFromLng(bounds[0], z);
  final maxX = tileXFromLng(bounds[2], z);
  final maxY = tileYFromLat(bounds[1], z);
  final minY = tileYFromLat(bounds[3], z);
  return [minX, minY, maxX, maxY];
}

/// 按省界真实轮廓计算该层级需要下载的瓦片。
Set<TileCoord> tilesForProvince(Province p, int z) =>
    tilesForPolygons(p.polygons, z);

/// 与 [tilesForProvince] 相同，但只依赖多边形数据，便于在后台 isolate 中调用。
Set<TileCoord> tilesForPolygons(
  List<List<List<List<double>>>> polygons,
  int z,
) {
  final result = <TileCoord>{};
  double minLng = 180, minLat = 90, maxLng = -180, maxLat = -90;
  for (final poly in polygons) {
    for (final ring in poly) {
      for (final pt in ring) {
        if (pt[0] < minLng) minLng = pt[0];
        if (pt[0] > maxLng) maxLng = pt[0];
        if (pt[1] < minLat) minLat = pt[1];
        if (pt[1] > maxLat) maxLat = pt[1];
      }
    }
  }
  final range = tileRangeForBounds([minLng, minLat, maxLng, maxLat], z);
  final minX = range[0], minY = range[1], maxX = range[2], maxY = range[3];
  if (minX > maxX || minY > maxY) return result;

  // 孔洞（如省内湖泊）通常远小于一个瓦片，瓦片级不做剔除，
  // 否则会把同时覆盖省界与孔洞的整块瓦片误删，导致离线地图出现空洞。
  for (final poly in polygons) {
    result.addAll(_tilesForRing(poly.first, z, minX, minY, maxX, maxY));
  }
  return result;
}

Set<TileCoord> _tilesForRing(
  List<List<double>> ring,
  int z,
  int minX,
  int minY,
  int maxX,
  int maxY,
) {
  final pts = ring
      .map((p) => [_fractionalX(p[0], z), _fractionalY(p[1], z)])
      .toList();
  final result = <TileCoord>{};
  // 多扫一行并用行内多个采样位置，避免边界比单个瓦片还窄时漏格。
  final rowFrom = math.max(0, minY - 1);
  final rowTo = math.min(_n(z) - 1, maxY + 1);
  for (var y = rowFrom; y <= rowTo; y++) {
    List<double> xs = <double>[];
    for (final offset in const [
      0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9,
    ]) {
      final scanY = y + offset;
      final found = <double>[];
      for (var i = 0, j = pts.length - 1; i < pts.length; j = i++) {
        final y1 = pts[i][1], y2 = pts[j][1];
        if ((y1 <= scanY && y2 > scanY) || (y2 <= scanY && y1 > scanY)) {
          final x1 = pts[i][0], x2 = pts[j][0];
          found.add(x1 + (scanY - y1) * (x2 - x1) / (y2 - y1));
        }
      }
      if (found.length >= 2) {
        xs = found;
        break;
      }
    }
    if (xs.length < 2) continue;
    xs.sort();
    for (var k = 0; k + 1 < xs.length; k += 2) {
      final from = xs[k].floor().clamp(minX, maxX);
      final to = xs[k + 1].ceil().clamp(minX, maxX);
      for (var x = from; x <= to && x <= maxX; x++) {
        result.add(TileCoord(z, x, y));
      }
    }
  }
  return result;
}

/// 预估算力与包体：按省界轮廓统计 [minZoom,maxZoom] 的瓦片总数。
int estimateTileCount(Province p, int minZoom, int maxZoom) {
  var count = 0;
  for (var z = minZoom; z <= maxZoom; z++) {
    count += tilesForProvince(p, z).length;
  }
  return count;
}

/// 逐层缓存用：只依赖多边形，可在后台 isolate 中安全传递。
Map<int, int> estimateTileCountsPerZoom(
  List<List<List<List<double>>>> polygons,
  int minZoom,
  int maxZoom,
) {
  final result = <int, int>{};
  for (var z = minZoom; z <= maxZoom; z++) {
    result[z] = tilesForPolygons(polygons, z).length;
  }
  return result;
}

/// 把用户选择的层级范围夹紧到当前瓦片源支持的上限。
/// 返回 [minZoom, maxZoom]。
List<int> clampZoomRange(int minZoom, int maxZoom, int maxAllowed) {
  final hi = maxAllowed.clamp(0, 19);
  final lo = minZoom.clamp(0, hi);
  final hiZoom = maxZoom.clamp(lo, hi);
  return [lo, hiZoom];
}
