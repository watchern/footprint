import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/pages/offline_download_page.dart';

void main() {
  test('城市固定 z13-z16，省份固定 z13', () {
    expect(zoomRangeForScope(DownloadScope.city, 19), [13, 16]);
    expect(zoomRangeForScope(DownloadScope.province, 19), [13, 13]);
  });

  test('层级上限跟随地图源', () {
    expect(zoomRangeForScope(DownloadScope.city, 18), [13, 16]);
    expect(zoomRangeForScope(DownloadScope.city, 14), [13, 14]);
    expect(zoomRangeForScope(DownloadScope.province, 12), [12, 12]);
  });
}
