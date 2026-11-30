import 'package:flutter/material.dart';

/// 详情页的视图模式。
enum DetailViewMode { track, points }

/// 详情页面右上角切换按钮：图标表示「点按后会切换到的模式」。
class DetailModeButton extends StatelessWidget {
  final DetailViewMode mode;
  final ValueChanged<DetailViewMode> onChanged;

  const DetailModeButton({
    super.key,
    required this.mode,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final toPoints = mode == DetailViewMode.track;
    return IconButton(
      key: const Key('detail-mode-button'),
      icon: Icon(toPoints ? Icons.scatter_plot : Icons.timeline),
      tooltip: toPoints ? '切换为足迹点模式' : '切换为轨迹模式',
      onPressed: () =>
          onChanged(toPoints ? DetailViewMode.points : DetailViewMode.track),
    );
  }
}
