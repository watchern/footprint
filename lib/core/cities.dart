/// 城市级行政区边界与定位判定。
///
/// 数据来源与省份边界一致：阿里云 DataV GeoAtlas（GCJ-02），已简化并内置为 asset。
/// 台湾省暂无城市级边界数据，定位到该区域时会自动回退到省级下载。
library;

import 'dart:convert';

import 'package:flutter/services.dart';

import 'geo.dart';
import 'provinces.dart';

List<double> boundsOf(List<List<List<List<double>>>> polygons) {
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

class City {
  final String name;
  final String adcode;
  final String province;
  final List<List<List<List<double>>>> polygons;

  /// 解析时预计算，避免每次定位判定都遍历全部边界点。
  final List<double> bounds;

  City({
    required this.name,
    required this.adcode,
    required this.province,
    required this.polygons,
  }) : bounds = boundsOf(polygons);
}

class CityRepository {
  static List<City>? _cache;

  static Future<List<City>> load() async {
    final cached = _cache;
    if (cached != null) return cached;
    final text = await rootBundle.loadString(
        'assets/china_cities_simplified.json');
    final root = jsonDecode(text) as Map<String, dynamic>;
    final list = (root['cities'] as List).map((e) {
      final m = Map<String, dynamic>.from(e as Map);
      final polys = (m['polygons'] as List).map((poly) {
        return (poly as List).map((ring) {
          return (ring as List).map((pt) {
            final q = pt as List;
            return <double>[
              (q[0] as num).toDouble(),
              (q[1] as num).toDouble()
            ];
          }).toList();
        }).toList();
      }).toList();
      return City(
        name: m['name'] as String,
        adcode: m['adcode'] as String,
        province: m['province'] as String,
        polygons: polys,
      );
    }).toList();
    _cache = list;
    return list;
  }
}

/// 用 WGS-84 定位点查找所在城市（边界为 GCJ-02，故先转换）。
City? findCityAt(Iterable<City> cities, double lat, double lng) {
  final g = wgs84ToGcj02(lat, lng);
  final glat = g[0], glng = g[1];
  for (final c in cities) {
    final b = c.bounds;
    if (glng < b[0] || glng > b[2] || glat < b[1] || glat > b[3]) continue;
    for (final poly in c.polygons) {
      if (pointInPolygon(poly, glng, glat)) return c;
    }
  }
  return null;
}
