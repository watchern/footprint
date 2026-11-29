import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/core/models.dart';
import 'package:local_footprints/core/track_sampling.dart';

TrackPoint pt(int ts, double lat, double lng) => TrackPoint(
      sessionId: 0,
      lat: lat,
      lng: lng,
      ts: ts,
      speed: 0,
      altitude: 0,
    );

void main() {
  group('采样去重（记录每一次新定位）', () {
    test('第一个点直接记录', () {
      expect(shouldRecordPoint(null, pt(1000, 30.0, 120.0)), isTrue);
    });

    test('同一份定位被定时采样重复读取时不重复记录', () {
      final last = pt(1000, 30.0, 120.0);
      expect(shouldRecordPoint(last, pt(1000, 30.0, 120.0)), isFalse);
    });

    test('静止时新时间戳的定位仍要记录（不再按位移过滤）', () {
      final last = pt(1000, 30.0, 120.0);
      expect(shouldRecordPoint(last, pt(2000, 30.0, 120.0)), isTrue);
    });

    test('微小位移的新定位也要记录（旧版会丢掉这些点）', () {
      final last = pt(1000, 30.0, 120.0);
      expect(shouldRecordPoint(last, pt(2000, 30.000001, 120.000001)), isTrue);
    });

    test('时间戳倒退的旧定位不记录，避免轨迹折返', () {
      final last = pt(2000, 30.0, 120.0);
      expect(shouldRecordPoint(last, pt(1000, 30.1, 120.1)), isFalse);
    });

    test('连续 60 次每秒采样全部保留', () {
      TrackPoint? last;
      var kept = 0;
      for (var i = 0; i < 60; i++) {
        final next = pt(1000 + i * 1000, 30.0 + i * 0.00001, 120.0);
        if (shouldRecordPoint(last, next)) {
          kept++;
          last = next;
        }
      }
      expect(kept, 60);
    });
  });
}
