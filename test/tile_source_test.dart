import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/core/tile_source.dart';

void main() {
  group('无注记瓦片源', () {
    test('已加入内置源，坐标仍是 GCJ-02，最大级别 18', () {
      final src = TileSource.byId('amap_nolabel');
      expect(src.id, 'amap_nolabel');
      expect(src.coordSystem, CoordSystem.gcj02);
      expect(src.maxZoom, 18);
      expect(src.urlTemplate, TileSource.noLabelAmapTemplate);
    });

    test('无注记模板使用 wprd 节点与 ltype=3', () {
      expect(TileSource.noLabelAmapTemplate, contains('wprd0{s}'));
      expect(TileSource.noLabelAmapTemplate, contains('ltype=3'));
    });
  });

  group('生效模板优先级', () {
    test('默认使用源地址', () {
      expect(
        effectiveTemplateFor(
          sourceId: 'amap',
          customTemplate: '',
          hideLabels: false,
        ),
        TileSource.byId('amap').urlTemplate,
      );
    });

    test('高德矢量开启隐藏注记后改用无注记模板', () {
      expect(
        effectiveTemplateFor(
          sourceId: 'amap',
          customTemplate: '',
          hideLabels: true,
        ),
        TileSource.noLabelAmapTemplate,
      );
    });

    test('自定义镜像始终优先', () {
      const custom = 'https://example.com/{z}/{x}/{y}.png';
      expect(
        effectiveTemplateFor(
          sourceId: 'amap',
          customTemplate: custom,
          hideLabels: true,
        ),
        custom,
      );
    });

    test('非高德源不隐藏注记', () {
      expect(
        effectiveTemplateFor(
          sourceId: 'osm',
          customTemplate: '',
          hideLabels: true,
        ),
        TileSource.byId('osm').urlTemplate,
      );
    });
  });
}
