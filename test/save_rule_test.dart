import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/core/tracker.dart';

void main() {
  group('零里程不保存', () {
    test('正常记录应保存', () {
      expect(
        Tracker.shouldSave(
          pointCount: 10,
          distanceMeters: 123.4,
          durationSeconds: 60,
          hasStart: true,
        ),
        isTrue,
      );
    });

    test('累计里程为 0（原地不动）不保存', () {
      expect(
        Tracker.shouldSave(
          pointCount: 60,
          distanceMeters: 0,
          durationSeconds: 60,
          hasStart: true,
        ),
        isFalse,
      );
    });

    test('里程极小但大于 0 仍保存', () {
      expect(
        Tracker.shouldSave(
          pointCount: 3,
          distanceMeters: 0.5,
          durationSeconds: 2,
          hasStart: true,
        ),
        isTrue,
      );
    });

    test('点数不足或时长无效不保存', () {
      expect(
        Tracker.shouldSave(
          pointCount: 1,
          distanceMeters: 10,
          durationSeconds: 5,
          hasStart: true,
        ),
        isFalse,
      );
      expect(
        Tracker.shouldSave(
          pointCount: 5,
          distanceMeters: 10,
          durationSeconds: 0,
          hasStart: true,
        ),
        isFalse,
      );
      expect(
        Tracker.shouldSave(
          pointCount: 5,
          distanceMeters: 10,
          durationSeconds: 5,
          hasStart: false,
        ),
        isFalse,
      );
    });
  });
}
