import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/scale.dart';

/// 左上角海拔卡片：半透明、避免遮挡地图。
///
/// 收起：海拔数值 / 海拔 / 展开箭头，纵向居中。
/// 展开：三列并排，每列「数值在上、标签在下」且居中：
///   海拔 | 速度 | 里程
/// 底部一行是运动模式切换（无对勾，仅靠反色表示选中）。
class AltitudePanel extends StatelessWidget {
  final double? altitude;
  final bool expanded;
  final String type;
  final double? speed;
  final double distance;
  final VoidCallback onToggleExpanded;
  final ValueChanged<String> onTypeChanged;

  const AltitudePanel({
    super.key,
    required this.altitude,
    required this.expanded,
    required this.type,
    required this.speed,
    required this.distance,
    required this.onToggleExpanded,
    required this.onTypeChanged,
  });

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    final decoration = BoxDecoration(
      color: color.surface.withValues(alpha: 0.92),
      borderRadius: BorderRadius.circular(14),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.12),
          blurRadius: 6,
          offset: const Offset(0, 1),
        ),
      ],
    );
    // 数值用常规字重、小字号，避免比标签过粗过黑
    final valueStyle = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w500,
      color: color.onSurface,
    );
    final labelStyle = TextStyle(fontSize: 10, color: color.onSurfaceVariant);

    if (!expanded) {
      return GestureDetector(
        onTap: onToggleExpanded,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: decoration,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(formatAltitudeValue(altitude), style: valueStyle),
              Text('海拔', style: labelStyle),
              Icon(Icons.keyboard_arrow_down,
                  size: 16, color: color.primary),
            ],
          ),
        ),
      );
    }

    // 整块可点击收起；子级 ChoiceChip 自己消费选择事件，不会触发父级收起
    return GestureDetector(
      onTap: onToggleExpanded,
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
        decoration: decoration,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          // 三列：数值在上、标签在下，均居中
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _metric(formatAltitudeValue(altitude), '海拔', valueStyle, labelStyle),
              _divider(color),
              _metric(formatSpeedKmh(speed), '速度', valueStyle, labelStyle),
              _divider(color),
              _metric(formatScaleMetric(distance), '里程', valueStyle, labelStyle),
            ],
          ),
          const SizedBox(height: 3),
          // 运动模式切换：无对勾，仅反色表示选中
          Row(mainAxisSize: MainAxisSize.min, children: [
            for (final e in typeNames.entries)
              Padding(
                padding: const EdgeInsets.only(right: 3),
                child: ChoiceChip(
                  label: Text(e.value, style: const TextStyle(fontSize: 10)),
                  selected: type == e.key,
                  showCheckmark: false,
                  selectedColor:
                      Color(typeColors[e.key]!).withValues(alpha: 0.22),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  labelPadding: const EdgeInsets.symmetric(horizontal: 2),
                  onSelected: (_) => onTypeChanged(e.key),
                ),
              ),
          ]),
        ]),
      ),
    );
  }

  /// 单列指标：数值在上、标签在下，整体居中对齐
  Widget _metric(
    String value,
    String label,
    TextStyle valueStyle,
    TextStyle labelStyle,
  ) {
    return SizedBox(
      width: 58,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(value, style: valueStyle),
          Text(label, style: labelStyle),
        ],
      ),
    );
  }

  Widget _divider(ColorScheme color) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Container(
          width: 1,
          height: 26,
          color: color.outlineVariant.withValues(alpha: 0.5),
        ),
      );
}
