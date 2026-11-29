import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/core/app_theme.dart';

void main() {
  group('外观主题', () {
    test('风格 id 可持久化并安全回退', () {
      expect(appStyleFromId('tech'), AppStyle.tech);
      expect(appStyleFromId('minimal'), AppStyle.minimal);
      expect(appStyleFromId('nature'), AppStyle.nature);
      expect(appStyleFromId('unknown'), AppStyle.nature);
      expect(appStyleFromId(null), AppStyle.nature);
      for (final style in AppStyle.values) {
        expect(appStyleFromId(style.id), style);
        expect(style.label.isNotEmpty, isTrue);
        expect(style.description.isNotEmpty, isTrue);
      }
    });

    test('深空风格为深色，其余为浅色', () {
      expect(buildTheme(AppStyle.nature).brightness, Brightness.light);
      expect(buildTheme(AppStyle.minimal).brightness, Brightness.light);
      expect(buildTheme(AppStyle.tech).brightness, Brightness.dark);
    });

    test('三套主题都保持紧凑导航尺寸', () {
      for (final style in AppStyle.values) {
        final theme = buildTheme(style);
        expect(theme.appBarTheme.toolbarHeight, 42);
        expect(theme.navigationBarTheme.height, 52);
        expect(theme.appBarTheme.titleTextStyle?.fontSize, 15);
      }
    });

    test('卡片与底部抽屉使用统一圆角', () {
      final theme = buildTheme(AppStyle.nature);
      final card = theme.cardTheme.shape as RoundedRectangleBorder;
      expect(card.borderRadius, BorderRadius.circular(16));
      expect(card.side, isNotNull);

      final sheet = theme.bottomSheetTheme.shape as RoundedRectangleBorder;
      expect(sheet.borderRadius,
          const BorderRadius.vertical(top: Radius.circular(24)));
    });

    test('主题文字颜色来自 colorScheme，便于深色模式阅读', () {
      final dark = buildTheme(AppStyle.tech).colorScheme;
      expect(dark.onSurface, isNot(Colors.black));
      expect(dark.onSurfaceVariant, isNot(Colors.black54));
    });
  });
}
