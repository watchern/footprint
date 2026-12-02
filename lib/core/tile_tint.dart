/// 底图深色着色。
///
/// 深色主题下，浅色栅格底图与界面格格不入。这里对**整个瓦片图层**施加一次
/// 反色 + 色相旋转（与 flutter_map 官方 darkMode 方案同一套矩阵），
/// 让底图变成深底深字，界面观感统一。
///
/// 为什么用容器级而不是逐瓦片：逐瓦片着色会在相邻瓦片之间产生接缝，
/// 且每个瓦片都要单独走一遍滤镜；容器级只着色一次，开销更小。
///
/// 为什么不用「容器包一层」而始终保持同一结构：切换主题时若在
/// 「裸图层」和「滤镜图层」之间来回替换，Flutter 会重建该位置的子树，
/// 导致已下载的瓦片被丢弃重下。这里始终套一层 ColorFiltered，
/// 只切换矩阵，元素结构不变，瓦片缓存得以复用。
library;

import 'package:flutter/material.dart';

/// 深色矩阵：反色后色相旋转 180°。
const List<double> kDarkTileMatrix = <double>[
  0.5740000009536743, -1.4299999475479126, -0.14399999380111694, 0, 255, // R
  -0.4259999990463257, -0.429999977350235, -0.14399999380111694, 0, 255, // G
  -0.4259999990463257, -1.4299999475479126, 0.8559999465942383, 0, 255, // B
  0, 0, 0, 1, 0, // A
];

/// 原样矩阵：保持瓦片颜色不变。
const List<double> kIdentityMatrix = <double>[
  1, 0, 0, 0, 0, //
  0, 1, 0, 0, 0, //
  0, 0, 1, 0, 0, //
  0, 0, 0, 1, 0, //
];

/// 给底图图层套上着色滤镜。
///
/// [dark] 为 true 时反色；false 时保持原样。
/// 结构始终是「ColorFiltered → 子图层」，切换时不会重建子树。
Widget tintTileLayer(Widget child, {required bool dark}) {
  return ColorFiltered(
    colorFilter: ColorFilter.matrix(
      dark ? kDarkTileMatrix : kIdentityMatrix,
    ),
    child: child,
  );
}
