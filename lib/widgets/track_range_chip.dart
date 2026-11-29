import 'package:flutter/material.dart';

/// 地图顶部中央的悬浮时间范围按钮，样式与左上角海拔面板一致。
class TrackRangeChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const TrackRangeChip({
    super.key,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: color.surface.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(14),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.12),
                blurRadius: 6,
                offset: const Offset(0, 1),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.date_range, size: 14, color: color.primary),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(fontSize: 11, color: color.onSurface),
              ),
              const SizedBox(width: 3),
              Icon(Icons.expand_more, size: 14, color: color.primary),
            ],
          ),
        ),
      ),
    );
  }
}
