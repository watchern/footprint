import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/core/tile_downloader.dart';

void main() {
  group('瓦片 URL 展开', () {
    test('XYZ 占位符与子域名轮询', () {
      const tpl = 'https://t{s}.example.com/{z}/{x}/{y}.png';
      expect(
        resolveTileUrl(
            template: tpl,
            subdomains: ['1', '2', '3'],
            key: null,
            z: 12,
            x: 4,
            y: 6),
        'https://t2.example.com/12/4/6.png',
      );
      expect(
        resolveTileUrl(
            template: tpl,
            subdomains: const [],
            key: null,
            z: 1,
            x: 0,
            y: 0),
        'https://t.example.com/1/0/0.png',
      );
    });

    test('天地图 key 占位符被替换', () {
      expect(
        resolveTileUrl(
            template: 'https://t0.tianditu.gov.cn/wmts?TILEMATRIX={z}'
                '&TILEROW={y}&TILECOL={x}&tk={key}',
            subdomains: const [],
            key: 'abc123',
            z: 8,
            x: 200,
            y: 100),
        contains('tk=abc123'),
      );
    });
  });
}
