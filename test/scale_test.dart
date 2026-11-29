import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/core/scale.dart';

void main() {
  group('最大缩放限制', () {
    test('离线包有自己的级别范围时优先采用', () {
      expect(offlineZoomLimit(16, 19), 16);
      expect(offlineZoomLimit(14, 18), 14);
    });

    test('无离线包时采用在线源上限', () {
      expect(offlineZoomLimit(null, 18), 18);
      expect(offlineZoomLimit(0, 19), 19);
    });

    test('高德矢量上限 18 低于测绘级别时钳制生效', () {
      // 500m 的反解 zoom 远低于 18，不受影响
      final z500 = zoomForScaleMetric(500, 39.9, 90);
      expect(z500.clamp(0.0, 18.0), z500);
      // 20m 反解约 19，会被 18 钳制（避免空白瓦片）
      final z20 = zoomForScaleMetric(20, 39.9, 90);
      expect(z20, greaterThan(18));
      expect(z20.clamp(0.0, 18.0), 18);
    });
  });

  group('海拔文本', () {
    test('正常海拔取整显示', () {
      expect(formatAltitude(52.6), '当前海拔 53 米');
      expect(formatAltitude(0), '当前海拔 0 米');
      expect(formatAltitude(-3.4), '当前海拔 -3 米');
    });

    test('无定位数据时显示占位', () {
      expect(formatAltitude(null), '当前海拔 -- 米');
      expect(formatAltitude(double.nan), '当前海拔 -- 米');
    });

    test('左上角面板使用紧凑数值格式', () {
      expect(formatAltitudeValue(30.4), '30m');
      expect(formatAltitudeValue(-3.4), '-3m');
      expect(formatAltitudeValue(null), '--m');
      expect(formatAltitudeValue(double.nan), '--m');
    });
  });

  group('速度文本', () {
    test('m/s 转换为 km/h 并保留一位小数', () {
      expect(formatSpeedKmh(1), '3.6 km/h');
      expect(formatSpeedKmh(2.5), '9.0 km/h');
      expect(formatSpeedKmh(0), '0.0 km/h');
    });

    test('无效速度显示占位', () {
      expect(formatSpeedKmh(null), '-- km/h');
      expect(formatSpeedKmh(double.nan), '-- km/h');
      expect(formatSpeedKmh(-1), '-- km/h');
    });
  });

  group('米/像素换算', () {
    test('赤道 z=0 时每像素约 156543 米', () {
      expect(metersPerPixel(0, 0), closeTo(156543.03392804097, 0.001));
    });

    test('缩放一级，米/像素减半', () {
      final a = metersPerPixel(10, 39.9);
      final b = metersPerPixel(11, 39.9);
      expect(a / b, closeTo(2.0, 1e-9));
    });

    test('高纬度米/像素更小（墨卡托压缩）', () {
      expect(metersPerPixel(14, 60), lessThan(metersPerPixel(14, 20)));
    });
  });

  group('刻度选取', () {
    test('选出的刻度宽度不超过上限', () {
      for (final zoom in [8.0, 12.0, 16.0, 18.0]) {
        for (final lat in [20.0, 39.9, 60.0]) {
          final mpp = metersPerPixel(zoom, lat);
          final metric = pickScaleMetric(mpp, kScaleBarMaxWidth);
          expect(metric / mpp, lessThanOrEqualTo(kScaleBarMaxWidth + 1e-6));
        }
      }
    });

    test('总是选到不超过上限的最大候选值', () {
      final mpp = metersPerPixel(14, 39.9);
      final metric = pickScaleMetric(mpp, kScaleBarMaxWidth);
      final next = scaleMetrics.firstWhere((m) => m > metric);
      expect(next / mpp, greaterThan(kScaleBarMaxWidth));
    });

    test('超出所有候选时返回最小值', () {
      expect(pickScaleMetric(0.0000001, 90), 1);
    });
  });

  group('缩放级别反解（定位到 500 米）', () {
    test('反解后比例尺读数恰好为 500 米', () {
      for (final lat in [0.0, 23.1, 39.9, 45.8, 60.0]) {
        final zoom = zoomForScaleMetric(500, lat, kScaleBarMaxWidth);
        final mpp = metersPerPixel(zoom, lat);
        final metric = pickScaleMetric(mpp, kScaleBarMaxWidth);
        expect(metric, 500,
            reason: '纬度 $lat 时应显示 500 米，实际为 $metric');
      }
    });

    test('反解结果在合理缩放区间内', () {
      final zoom = zoomForScaleMetric(500, 39.9, kScaleBarMaxWidth);
      expect(zoom, greaterThan(8));
      expect(zoom, lessThan(20));
    });

    test('纬度越高，同一目标距离所需缩放级别越低', () {
      // 墨卡托在高纬度拉伸更严重：同一 zoom 下 90px 覆盖的地面更少，
      // 因此要把 500m 铺满 90px 需要更大的米/像素，即更低的缩放级别。
      final low = zoomForScaleMetric(500, 20, kScaleBarMaxWidth);
      final high = zoomForScaleMetric(500, 60, kScaleBarMaxWidth);
      expect(high, lessThan(low));
    });

    test('目标距离越大，缩放级别越低', () {
      final near = zoomForScaleMetric(100, 39.9, kScaleBarMaxWidth);
      final far = zoomForScaleMetric(2000, 39.9, kScaleBarMaxWidth);
      expect(far, lessThan(near));
    });
  });

  group('刻度文本格式化', () {
    test('米与千米切换正确', () {
      expect(formatScaleMetric(50), '50 m');
      expect(formatScaleMetric(500), '500 m');
      expect(formatScaleMetric(1000), '1 km');
      expect(formatScaleMetric(2000), '2 km');
      expect(formatScaleMetric(5000), '5 km');
    });
  });

  group('默认视图比例尺（2 公里）', () {
    test('进入应用时的默认缩放使比例尺读数为 2 km', () {
      for (final lat in [0.0, 23.1, 39.909, 45.8, 60.0]) {
        final zoom = zoomForScaleMetric(2000, lat, kScaleBarMaxWidth);
        final mpp = metersPerPixel(zoom, lat);
        final metric = pickScaleMetric(mpp, kScaleBarMaxWidth);
        expect(metric, 2000, reason: '纬度 $lat 时应显示 2 km，实际 $metric');
        expect(formatScaleMetric(metric), '2 km');
      }
    });

    test('默认缩放级别落在合理区间', () {
      final zoom = zoomForScaleMetric(2000, 39.909, kScaleBarMaxWidth);
      expect(zoom, greaterThan(8));
      expect(zoom, lessThan(18));
    });
  });
}
