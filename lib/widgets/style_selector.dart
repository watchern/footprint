import 'package:flutter/material.dart';

import '../core/app_theme.dart';

/// 「我的」页里的外观风格选择器：三档即时切换，风格说明跟随当前选择。
class StyleSelector extends StatelessWidget {
  final AppStyle current;
  final ValueChanged<AppStyle> onChanged;

  const StyleSelector({
    super.key,
    required this.current,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('外观风格',
            style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: color.onSurface)),
        const SizedBox(height: 10),
        SegmentedButton<AppStyle>(
          segments: [
            ButtonSegment(
              value: AppStyle.nature,
              label: const Text('自然'),
              icon: Icon(Icons.eco_outlined, size: 16, color: AppStyle.nature.swatch),
            ),
            ButtonSegment(
              value: AppStyle.tech,
              label: const Text('深空'),
              icon: Icon(Icons.dark_mode_outlined,
                  size: 16, color: AppStyle.tech.swatch),
            ),
            ButtonSegment(
              value: AppStyle.minimal,
              label: const Text('极简'),
              icon: Icon(Icons.format_paint_outlined,
                  size: 16, color: AppStyle.minimal.swatch),
            ),
          ],
          selected: {current},
          onSelectionChanged: (value) {
            if (value.isNotEmpty) onChanged(value.first);
          },
        ),
        const SizedBox(height: 8),
        Text(
          current.description,
          style: TextStyle(fontSize: 12, color: color.onSurfaceVariant),
        ),
      ],
    );
  }
}
