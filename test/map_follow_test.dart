import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/core/map_follow.dart';

void main() {
  group('记录跟随', () {
    test('默认把目标点放在屏幕 68% 高度处', () {
      const size = Size(400, 800);
      final center = followCenterOffset(
        targetPixel: const Offset(200, 1000),
        viewport: size,
      );
      // 中心需比目标点偏北 0.18 * 800 = 144 像素
      expect(center.dx, 200);
      expect(center.dy, 856);
    });

    test('目标回到屏幕中心时不产生偏移', () {
      final center = followCenterOffset(
        targetPixel: const Offset(120, 300),
        viewport: const Size(400, 800),
        verticalRatio: 0.5,
      );
      expect(center, const Offset(120, 300));
    });

    test('比例可调，目标更靠下时中心更偏北', () {
      final low = followCenterOffset(
        targetPixel: const Offset(50, 500),
        viewport: const Size(300, 600),
        verticalRatio: 0.75,
      );
      final high = followCenterOffset(
        targetPixel: const Offset(50, 500),
        viewport: const Size(300, 600),
        verticalRatio: 0.6,
      );
      expect(low.dy < high.dy, isTrue);
      expect(low.dy, 350);
    });
  });
}
