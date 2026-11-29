import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/scale.dart';

/// 左上角海拔卡片：半透明、避免遮挡地图。
///
/// 收起：三行——海拔数值 / 海拔 / 向下展开箭头。
/// 展开：仍是三行——第一行补上当前速度、第二行补上本次累计里程，
/// 第三行放运动模式切换，当前模式默认选中并与底部控制条同步。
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
      borderRadius: BorderRadius.circular(16),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.12),
          blurRadius: 6,
          offset: const Offset(0, 1),
        ),
      ],
    );
    final valueStyle = TextStyle(
      fontSize: 18,
      fontWeight: FontWeight.w700,
      color: color.onSurface,
    );
    final labelStyle = TextStyle(fontSize: 11, color: color.onSurfaceVariant);
    final metricStyle =
        TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color.primary);

    if (!expanded) {
      return GestureDetector(
        onTap: onToggleExpanded,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: decoration,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(formatAltitudeValue(altitude), style: valueStyle),
              Text('海拔', style: labelStyle),
              Icon(Icons.keyboard_arrow_down, size: 18, color: color.primary),
            ],
          ),
        ),
      );
    }

    return Container(
      width: 260,
      padding: const EdgeInsets.fromLTRB(12, 8, 5, 6),
      decoration: decoration,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        GestureDetector(
          onTap: onToggleExpanded,
          child: Row(children: [
            Text(formatAltitudeValue(altitude), style: valueStyle),
            const SizedBox(width: 5),
            Text('海拔', style: labelStyle),
            const Spacer(),
            Text('速度', style: labelStyle),
            const SizedBox(width: 4),
            Text(formatSpeedKmh(speed), style: metricStyle),
          ]),
        ),
        const SizedBox(height: 2),
        GestureDetector(
          onTap: onToggleExpanded,
          child: Row(children: [
            const Spacer(),
            Text('里程', style: labelStyle),
            const SizedBox(width: 4),
            Text(formatScaleMetric(distance), style: metricStyle),
          ]),
        ),
        const SizedBox(height: 4),
        Row(children: [
          for (final e in typeNames.entries)
            Padding(
              padding: const EdgeInsets.only(right: 2),
              child: ChoiceChip(
                label: Text(e.value, style: const TextStyle(fontSize: 11)),
                selected: type == e.key,
                selectedColor:
                    Color(typeColors[e.key]!).withValues(alpha: 0.22),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                labelPadding: const EdgeInsets.symmetric(horizontal: 2),
                onSelected: (_) => onTypeChanged(e.key),
              ),
            ),
          const Spacer(),
          IconButton(
            icon: const Icon(Icons.keyboard_arrow_up),
            iconSize: 18,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            tooltip: '收起',
            onPressed: onToggleExpanded,
          ),
        ]),
      ]),
    );
  }
}
