import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/core/download_manager.dart';
import 'package:local_footprints/pages/offline_download_page.dart';

void main() {
  test('城市固定 z13-z16，并按源上限夹紧', () {
    expect(cityZoomRange(19), [13, 16]);
    expect(cityZoomRange(18), [13, 16]);
    expect(cityZoomRange(14), [13, 14]);
    expect(cityZoomRange(12), [12, 12]);
  });

  test('同城市同底图源生成稳定 id，换源则不同', () {
    final a = offlinePackageKey('广东省', '深圳市', 'https://tile/a/{z}/{x}/{y}.png');
    final b = offlinePackageKey('广东省', '深圳市', 'https://tile/a/{z}/{x}/{y}.png');
    final c = offlinePackageKey('广东省', '深圳市', 'https://tile/b/{z}/{x}/{y}.png');
    final d = offlinePackageKey('广东省', '广州市', 'https://tile/a/{z}/{x}/{y}.png');
    expect(a, b);
    expect(a, isNot(c));
    expect(a, isNot(d));
  });
}
