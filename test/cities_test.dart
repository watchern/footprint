import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/core/cities.dart';

void main() {
  // 经度 110~112、纬度 20~22 的矩形「城市」，坐标系 GCJ-02。
  City squareCity() => City(
        name: '测试市',
        adcode: '999999',
        province: '测试省',
        polygons: [
          [
            [
              [110.0, 20.0],
              [112.0, 20.0],
              [112.0, 22.0],
              [110.0, 22.0],
              [110.0, 20.0],
            ],
          ],
        ],
      );

  test('定位点按 GCJ-02 判定城市', () {
    final city = squareCity();
    // 矩形中心按 GCJ-02 给出，转换前的 WGS-84 会略有偏移，但仍落在市内。
    expect(findCityAt([city], 21.0, 111.0)?.name, '测试市');
    expect(findCityAt([city], 30.0, 121.0), isNull);
    expect(city.bounds, [110.0, 20.0, 112.0, 22.0]);
  });
}
