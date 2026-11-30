import 'dart:ui';

/// 记录时的「导航式跟随」：把目标点固定在屏幕中下方。
///
/// 输入是目标点在地图投影坐标系中的像素位置，以及当前视口尺寸；
/// 返回应当设置的地图中心像素位置。地图中心需要比目标点更靠北
/// （y 更小），这样目标点才会落在屏幕纵向 [verticalRatio] 处。
Offset followCenterOffset({
  required Offset targetPixel,
  required Size viewport,
  double verticalRatio = 0.68,
}) {
  final shift = viewport.height * (verticalRatio - 0.5);
  return Offset(targetPixel.dx, targetPixel.dy - shift);
}
