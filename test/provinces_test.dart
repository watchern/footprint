import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/core/provinces.dart';

void main() {
  // 一个覆盖经度 10~12、纬度 20~22 的矩形「省」，中间挖掉一个洞。
  Province squareProvince() => Province(
        name: '测试省',
        adcode: '999999',
        polygons: [
          [
            [
              [10.0, 20.0],
              [12.0, 20.0],
              [12.0, 22.0],
              [10.0, 22.0],
              [10.0, 20.0],
            ],
            [
              [10.8, 20.8],
              [11.2, 20.8],
              [11.2, 21.2],
              [10.8, 21.2],
              [10.8, 20.8],
            ],
          ],
        ],
      );

  group('省界与瓦片范围', () {
    test('点面判断支持孔洞', () {
      final p = squareProvince();
      expect(pointInPolygon(p.polygons.first, 10.2, 20.2), isTrue);
      expect(pointInPolygon(p.polygons.first, 11.0, 21.0), isFalse);
      expect(pointInPolygon(p.polygons.first, 13.0, 21.0), isFalse);
    });

    test('经纬度转瓦片编号', () {
      expect(tileXFromLng(0, 2), 2);
      expect(tileXFromLng(180, 2), 3);
      expect(tileYFromLat(0, 2), 2);
      expect(tileYFromLat(85, 2), 0);
    });

    test('外接矩形范围包含省界', () {
      final r = tileRangeForBounds(squareProvince().bounds, 4);
      expect(r.length, 4);
      expect(r[0] <= r[2], isTrue);
      expect(r[1] <= r[3], isTrue);
    });

    test('按省界轮廓生成瓦片，小孔洞不会造成整片漏格', () {
      final p = squareProvince();
      final tiles = tilesForProvince(p, 6);
      expect(tiles.isNotEmpty, isTrue);
      expect(tiles.every((t) => t.z == 6), isTrue);
      // 孔洞比单个瓦片小，瓦片级不剔除，避免离线地图出现空洞
      final holeX = tileXFromLng(11.0, 6);
      final holeY = tileYFromLat(21.0, 6);
      expect(
          tiles.any((t) => t.x == holeX && t.y == holeY), isTrue);
      expect(estimateTileCount(p, 6, 6), tiles.length);
    });

    test('逐层缓存估算与总量一致', () {
      final p = squareProvince();
      final counts = estimateTileCountsPerZoom(p.polygons, 6, 7);
      expect(counts.length, 2);
      expect(counts[6], tilesForProvince(p, 6).length);
      expect(counts.values.reduce((a, b) => a + b),
          estimateTileCount(p, 6, 7));
    });

    test('层级范围按当前源上限夹紧', () {
      expect(clampZoomRange(10, 19, 18), [10, 18]);
      expect(clampZoomRange(19, 19, 18), [18, 18]);
      expect(clampZoomRange(10, 13, 19), [10, 13]);
      expect(clampZoomRange(12, 8, 18), [12, 12]);
    });
  });
}
