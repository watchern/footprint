import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/core/map_settings.dart';

void main() {
  group('隐藏标注生效判定', () {
    test('高德无注记源：恒为生效，且不随用户偏好变化', () {
      expect(
        resolveLabelsHidden(
          offlineMode: false,
          sourceHasNoLabels: true,
          canToggle: false,
          flag: false,
        ),
        isTrue,
      );
      expect(
        resolveLabelsHidden(
          offlineMode: false,
          sourceHasNoLabels: true,
          canToggle: false,
          flag: true,
        ),
        isTrue,
      );
    });

    test('高德矢量：按用户偏好生效', () {
      expect(
        resolveLabelsHidden(
          offlineMode: false,
          sourceHasNoLabels: false,
          canToggle: true,
          flag: true,
        ),
        isTrue,
      );
      expect(
        resolveLabelsHidden(
          offlineMode: false,
          sourceHasNoLabels: false,
          canToggle: true,
          flag: false,
        ),
        isFalse,
      );
    });

    test('不可切换的源忽略用户偏好', () {
      expect(
        resolveLabelsHidden(
          offlineMode: false,
          sourceHasNoLabels: false,
          canToggle: false,
          flag: true,
        ),
        isFalse,
      );
    });

    test('离线底图自带文字，与在线源无关', () {
      expect(
        resolveLabelsHidden(
          offlineMode: true,
          sourceHasNoLabels: false,
          canToggle: false,
          flag: true,
        ),
        isFalse,
      );
      expect(
        resolveLabelsHidden(
          offlineMode: true,
          sourceHasNoLabels: true,
          canToggle: false,
          flag: true,
        ),
        isFalse,
      );
    });
  });
}
