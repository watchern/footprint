import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/core/location_provider.dart';

void main() {
  group('离线定位失败提示', () {
    test('定位服务未开启时提示打开系统定位', () {
      final hint = offlineLocationHint(
        locationServiceEnabled: false,
        gpsEnabled: false,
      );
      expect(hint, contains('系统定位服务未开启'));
      expect(hint, contains('仅设备/GPS'));
    });

    test('服务已开启但未启用 GPS 时提示定位模式问题', () {
      final hint = offlineLocationHint(
        locationServiceEnabled: true,
        gpsEnabled: false,
      );
      expect(hint, contains('低电量/仅网络'));
      expect(hint, contains('高精度'));
    });

    test('GPS 已启用时提示冷启动等待', () {
      final hint = offlineLocationHint(
        locationServiceEnabled: true,
        gpsEnabled: true,
      );
      expect(hint, contains('1～2 分钟'));
      expect(hint, contains('室外'));
    });
  });
}
