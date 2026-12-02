import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/core/app_theme.dart';
import 'package:local_footprints/core/tile_source.dart';

void main() {
  group('底图配色模式', () {
    test('深空科技主题 → 跟随主题时底图转深色', () {
      expect(AppStyle.tech.isDark, isTrue);
      expect(
        resolveMapTint(mode: MapTintMode.auto, themeIsDark: AppStyle.tech.isDark),
        MapTintMode.dark,
      );
      expect(
        resolveMapTint(
            mode: MapTintMode.auto, themeIsDark: AppStyle.nature.isDark),
        MapTintMode.light,
      );
      expect(
        resolveMapTint(
            mode: MapTintMode.auto, themeIsDark: AppStyle.minimal.isDark),
        MapTintMode.light,
      );
    });

    test('手动指定覆盖主题联动', () {
      expect(
        resolveMapTint(mode: MapTintMode.light, themeIsDark: true),
        MapTintMode.light,
      );
      expect(
        resolveMapTint(mode: MapTintMode.dark, themeIsDark: false),
        MapTintMode.dark,
      );
    });

    test('模式字符串可往返解析，未知值回退到跟随主题', () {
      for (final m in MapTintMode.values) {
        expect(mapTintModeFromId(m.id), m);
      }
      expect(mapTintModeFromId('unknown'), MapTintMode.auto);
      expect(mapTintModeFromId(null), MapTintMode.auto);
    });
  });

  group('瓦片源深色适配', () {
    test('卫星影像源标记为影像，不参与反色', () {
      final sat = TileSource.byId('amap_satellite');
      expect(sat.isSatellite, isTrue);
    });

    test('矢量源不是影像，参与反色', () {
      for (final id in ['amap', 'tianditu', 'osm']) {
        expect(TileSource.byId(id).isSatellite, isFalse, reason: id);
      }
    });

    test('离线包来源标记可持久化往返', () {
      final pkg = OfflinePackage(
        id: 'x',
        name: '测试包',
        path: '/tmp/a.mbtiles',
        coordSystem: CoordSystem.gcj02,
        minZoom: 13,
        maxZoom: 16,
        tileCount: 10,
        sizeBytes: 1024,
        importedAt: DateTime.fromMillisecondsSinceEpoch(1000),
        isSatellite: true,
      );
      final back = OfflinePackage.fromMap(pkg.toMap());
      expect(back.isSatellite, isTrue);
      // 旧版本没有该字段时应按矢量处理
      final legacy = pkg.toMap()..remove('isSatellite');
      expect(OfflinePackage.fromMap(legacy).isSatellite, isFalse);
    });
  });
}
