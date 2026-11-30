import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/core/models.dart';

TrackPoint point(double altitude) => TrackPoint(
      sessionId: 1,
      lat: 39.9,
      lng: 116.4,
      ts: 1,
      speed: 1,
      altitude: altitude,
    );

void main() {
  group('轨迹海拔极值', () {
    test('返回最低与最高海拔', () {
      final r = altitudeRange([point(12.4), point(35.8), point(-2.1), point(9)]);
      expect(r.min, -2.1);
      expect(r.max, 35.8);
    });

    test('忽略非有限值', () {
      final r = altitudeRange([
        point(double.nan),
        point(double.infinity),
        point(8),
        point(20),
      ]);
      expect(r.min, 8);
      expect(r.max, 20);
    });

    test('无有效数据时返回 null', () {
      final r = altitudeRange([point(double.nan), point(double.infinity)]);
      expect(r.min, isNull);
      expect(r.max, isNull);
      expect(altitudeRange([]).min, isNull);
    });
  });
}
