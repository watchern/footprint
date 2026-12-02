import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'db.dart';

/// 可视化风格：三套主题共享紧凑的导航节奏，只在色彩与材质层次上区分。
enum AppStyle { nature, tech, minimal }

/// 底图配色模式。
///
/// - [auto]：跟随主题——深色主题（深空科技）时底图自动转为深色。
/// - [light]：始终使用浅色底图。
/// - [dark]：始终使用深色底图。
enum MapTintMode { auto, light, dark }

extension MapTintModeMeta on MapTintMode {
  String get id => switch (this) {
        MapTintMode.auto => 'auto',
        MapTintMode.light => 'light',
        MapTintMode.dark => 'dark',
      };

  String get label => switch (this) {
        MapTintMode.auto => '跟随主题',
        MapTintMode.light => '始终浅色',
        MapTintMode.dark => '始终深色',
      };

  String get description => switch (this) {
        MapTintMode.auto => '深色主题时底图自动变深',
        MapTintMode.light => '底图始终保持浅色',
        MapTintMode.dark => '底图始终保持深色',
      };
}

/// 从字符串恢复底图配色模式，未知值回退到「跟随主题」。
MapTintMode mapTintModeFromId(String? raw) => MapTintMode.values.firstWhere(
      (e) => e.id == raw,
      orElse: () => MapTintMode.auto,
    );

/// 计算本次应使用的底图配色模式。
///
/// 纯函数，便于测试「深空科技主题 → 深色底图」这一联动规则。
MapTintMode resolveMapTint({
  required MapTintMode mode,
  required bool themeIsDark,
}) {
  switch (mode) {
    case MapTintMode.auto:
      return themeIsDark ? MapTintMode.dark : MapTintMode.light;
    case MapTintMode.light:
      return MapTintMode.light;
    case MapTintMode.dark:
      return MapTintMode.dark;
  }
}

extension AppStyleMeta on AppStyle {
  String get id => switch (this) {
        AppStyle.nature => 'nature',
        AppStyle.tech => 'tech',
        AppStyle.minimal => 'minimal',
      };

  String get label => switch (this) {
        AppStyle.nature => '自然清新',
        AppStyle.tech => '深空科技',
        AppStyle.minimal => '极简黑白',
      };

  String get description => switch (this) {
        AppStyle.nature => '柔和浅色 · 户外绿 · 克制阴影',
        AppStyle.tech => '深色底图 · 玻璃质感 · 高对比',
        AppStyle.minimal => '中性灰阶 · 单一强调色 · 大留白',
      };

  Color get swatch => switch (this) {
        AppStyle.nature => const Color(0xFF2D6A4F),
        AppStyle.tech => const Color(0xFF6C63FF),
        AppStyle.minimal => const Color(0xFF1A1A2E),
      };

  bool get isDark => this == AppStyle.tech;
}

/// 从字符串恢复风格，未知值回退到默认。
AppStyle appStyleFromId(String? raw) => AppStyle.values.firstWhere(
      (e) => e.id == raw,
      orElse: () => AppStyle.nature,
    );

/// 用户外观偏好：本地持久化，切换后即时重建 MaterialApp。
class ThemeSettings extends ChangeNotifier {
  static const _key = 'app_style';
  static const _tintKey = 'map_tint_mode';

  AppStyle _style = AppStyle.nature;
  AppStyle get style => _style;

  /// 底图配色模式：默认跟随主题。
  MapTintMode _mapTintMode = MapTintMode.auto;
  MapTintMode get mapTintMode => _mapTintMode;

  /// 本次实际生效的底图配色（已结合主题深浅判断）。
  MapTintMode get effectiveMapTint =>
      resolveMapTint(mode: _mapTintMode, themeIsDark: _style.isDark);

  ThemeData get themeData => buildTheme(_style);

  Future<void> load() async {
    final raw = await AppDb.getSetting(_key);
    _style = appStyleFromId(raw);
    _mapTintMode = mapTintModeFromId(await AppDb.getSetting(_tintKey));
    notifyListeners();
  }

  Future<void> setStyle(AppStyle value) async {
    if (_style == value) return;
    _style = value;
    notifyListeners();
    await AppDb.setSetting(_key, value.id);
  }

  Future<void> setMapTintMode(MapTintMode value) async {
    if (_mapTintMode == value) return;
    _mapTintMode = value;
    notifyListeners();
    await AppDb.setSetting(_tintKey, value.id);
  }
}

/// 生成指定风格的完整主题数据（纯函数，便于单元测试）。
ThemeData buildTheme(AppStyle style) {
  final ColorScheme scheme;
  switch (style) {
    case AppStyle.nature:
      scheme = ColorScheme.fromSeed(
        seedColor: const Color(0xFF2D6A4F),
        brightness: Brightness.light,
      );
      break;
    case AppStyle.tech:
      scheme = ColorScheme.fromSeed(
        seedColor: const Color(0xFF6C63FF),
        brightness: Brightness.dark,
      );
      break;
    case AppStyle.minimal:
      scheme = ColorScheme.fromSeed(
        seedColor: const Color(0xFF1A1A2E),
        brightness: Brightness.light,
      );
      break;
  }

  final onSurfaceVariant = scheme.onSurfaceVariant;
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    scaffoldBackgroundColor: scheme.surface,
    // 标题栏与底部导航保持用户要求的紧凑尺寸
    appBarTheme: AppBarTheme(
      toolbarHeight: 42,
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      titleTextStyle: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: scheme.onSurface,
      ),
      iconTheme: IconThemeData(size: 22, color: scheme.onSurface),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 52,
      backgroundColor: scheme.surfaceContainer,
      indicatorColor: scheme.secondaryContainer,
      labelTextStyle: WidgetStateProperty.all(
        const TextStyle(fontSize: 10, height: 1.1),
      ),
      iconTheme: WidgetStateProperty.all(
        const IconThemeData(size: 20),
      ),
    ),
    cardTheme: CardThemeData(
      color: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        minimumSize: const Size(88, 44),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        minimumSize: const Size(64, 44),
      ),
    ),
    chipTheme: ChipThemeData(
      showCheckmark: false,
      labelStyle: TextStyle(fontSize: 12, color: onSurfaceVariant),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.4)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: scheme.inverseSurface,
      contentTextStyle: TextStyle(
        fontSize: 13,
        color: scheme.onInverseSurface,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    dividerColor: scheme.outlineVariant.withValues(alpha: 0.5),
  );
}

/// 便捷读取当前风格（供非主题组件使用）。
AppStyle currentStyle(BuildContext context) =>
    context.watch<ThemeSettings>().style;
