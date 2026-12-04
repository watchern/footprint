import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import 'core/app_nav.dart';
import 'core/app_theme.dart';
import 'core/crash_log.dart';
import 'core/db.dart';
import 'core/download_manager.dart';
import 'core/location_provider.dart';
import 'core/map_settings.dart';
import 'core/tracker.dart';
import 'pages/history_page.dart';
import 'pages/map_page.dart';
import 'pages/profile_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 全局异常捕获：把崩溃原因写到本地日志，便于排查「应用莫名退出」
  CrashLog.install();
  // 初始化 intl 中文日期数据（DateFormat 使用 zh_CN 等非默认 locale 时必须先初始化）
  try {
    await initializeDateFormatting('zh_CN');
  } catch (_) {
    // 忽略：应用内的日期格式化已改为不依赖 locale 的实现
  }
  await AppDb.localId(); // 首次启动自动生成本地账号
  // 上次记录可能因进程被系统杀死而中断：从实时缓冲中恢复已采集的轨迹点
  final tracker = Tracker();
  await tracker.recoverIfNeeded();
  runApp(LocalFootprintsApp(tracker: tracker));
}

class LocalFootprintsApp extends StatelessWidget {
  final Tracker tracker;

  const LocalFootprintsApp({super.key, required this.tracker});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<Tracker>.value(value: tracker),
        ChangeNotifierProvider(create: (_) => LocationProvider()),
        ChangeNotifierProvider(create: (_) => MapSettings()..load()),
        ChangeNotifierProvider(
            create: (ctx) =>
                DownloadManager(ctx.read<MapSettings>())..load()),
        ChangeNotifierProvider(create: (_) => AppNav()),
        ChangeNotifierProvider(create: (_) => ThemeSettings()..load()),
      ],
      // 外观切换后重建 MaterialApp，使整个页面树统一换肤
      child: Consumer<ThemeSettings>(
        builder: (context, themeSettings, _) => MaterialApp(
          title: '本地足迹',
          debugShowCheckedModeBanner: false,
          theme: themeSettings.themeData,
          home: const HomeShell(),
        ),
      ),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.paused &&
        state != AppLifecycleState.detached &&
        state != AppLifecycleState.resumed) {
      return;
    }
    final loc = context.read<LocationProvider>();
    final recording = context.read<Tracker>().state == TrackState.recording;
    if (state == AppLifecycleState.resumed) {
      final onMapTab = context.read<AppNav>().index == 0;
      unawaited(loc.resumeFromBackground(
        restoreLocation: onMapTab || recording,
        showCompass: onMapTab,
      ));
      return;
    }
    // 后台看不到方向箭头，罗盘一律停止；非记录状态连 GPS 一起停掉。
    // 记录中保留定位流，由前台服务继续保活，轨迹不会中断。
    unawaited(loc.pauseForBackground(keepLocation: recording));
  }

  @override
  Widget build(BuildContext context) {
    final nav = context.watch<AppNav>();
    return Scaffold(
      body: IndexedStack(
        index: nav.index,
        children: const [MapPage(), HistoryPage(), ProfilePage()],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: nav.index,
        onDestinationSelected: nav.goTo,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.map_outlined), selectedIcon: Icon(Icons.map), label: '轨迹'),
          NavigationDestination(icon: Icon(Icons.timeline_outlined), selectedIcon: Icon(Icons.timeline), label: '时间轴'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: '我的'),
        ],
      ),
    );
  }
}
