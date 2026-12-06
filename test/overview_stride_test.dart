import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/pages/map_page.dart';

void main() {
  group('全览足迹点抽稀', () {
    test('点数未超上限时不抽稀', () {
      expect(overviewStride(0), 1);
      expect(overviewStride(kMaxOverviewDots), 1);
    });

    test('超过上限时按上限计算步长', () {
      expect(overviewStride(kMaxOverviewDots + 1), 2);
      expect(overviewStride(kMaxOverviewDots * 3), 3);
    });

    test('可自定义上限', () {
      expect(overviewStride(101, maxDots: 100), 2);
      expect(overviewStride(100, maxDots: 100), 1);
    });
  });
}
