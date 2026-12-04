import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/core/location_provider.dart';

void main() {
  group('罗盘事件节流', () {
    test('首次事件立即推送', () {
      expect(shouldUpdateHeading(null, 90, 1000, null), isTrue);
    });

    test('200ms 内的重复事件不推送', () {
      expect(shouldUpdateHeading(90, 100, 1199, 1000), isFalse);
    });

    test('超过节流时间但角度变化不足 2 度时不推送', () {
      expect(shouldUpdateHeading(90, 91.5, 1200, 1000), isFalse);
    });

    test('超过节流时间且角度变化足够时推送', () {
      expect(shouldUpdateHeading(90, 95, 1200, 1000), isTrue);
    });

    test('跨 0 度时按圆周最短夹角计算', () {
      expect(shouldUpdateHeading(359, 1, 1200, 1000), isTrue);
      expect(shouldUpdateHeading(359, 358.5, 1200, 1000), isFalse);
    });
  });
}
