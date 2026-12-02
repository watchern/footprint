import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/core/live_recording.dart';
import 'package:local_footprints/core/models.dart';

void main() {
  TrackPoint pt(int ts, double lat, double lng, {double speed = 0}) =>
      TrackPoint(
        sessionId: 0,
        lat: lat,
        lng: lng,
        ts: ts,
        speed: speed,
        altitude: 0,
      );

  group('实时记录统计', () {
    test('里程按相邻点累加，时长取首尾差', () {
      final pts = [
        pt(1000, 30.0, 120.0),
        pt(61000, 30.01, 120.0),
        pt(121000, 30.02, 120.0),
      ];
      final stats = computeLiveStats(pts, startedAt: 1000);
      expect(stats.pointCount, 3);
      expect(stats.duration, 120);
      expect(stats.distance, greaterThan(2000));
      expect(stats.avgSpeed, stats.distance / 120);
    });

    test('最高速统计所有点，含第一个点', () {
      final pts = [
        pt(1000, 30.0, 120.0, speed: 5.5),
        pt(2000, 30.001, 120.0, speed: 2.0),
      ];
      final stats = computeLiveStats(pts, startedAt: 1000);
      expect(stats.maxSpeed, 5.5);
    });

    test('点数不足或里程为 0 的不保留', () {
      final single = computeLiveStats([pt(1000, 30.0, 120.0)], startedAt: 1000);
      expect(shouldKeepLive(single), isFalse);

      // 原地不动：两个点坐标相同，里程为 0
      final still = computeLiveStats(
        [pt(1000, 30.0, 120.0), pt(61000, 30.0, 120.0)],
        startedAt: 1000,
      );
      expect(still.distance, 0);
      expect(shouldKeepLive(still), isFalse);

      final moving = computeLiveStats(
        [pt(1000, 30.0, 120.0), pt(61000, 30.01, 120.0)],
        startedAt: 1000,
      );
      expect(shouldKeepLive(moving), isTrue);
    });

    test('空点序列返回零统计', () {
      final stats = computeLiveStats(const [], startedAt: 1000);
      expect(stats.pointCount, 0);
      expect(stats.distance, 0);
      expect(stats.duration, 0);
      expect(stats.avgSpeed, 0);
    });

    test('进程被杀时以最后一个点的时间作为结束时间', () {
      final pts = [pt(1000, 30.0, 120.0), pt(61000, 30.01, 120.0)];
      // 不传 endedAt 时回退到最后一个点的时间戳
      final stats = computeLiveStats(pts, startedAt: 1000);
      expect(stats.duration, 60);
    });
  });
}
