/// 崩溃日志：捕获未捕获的 Dart 异常与平台异常，写入本地文件。
///
/// 「应用莫名退出」时，用户可以在「我的 → 崩溃日志」里看到出错原因与堆栈，
/// 不必再靠猜。日志只存在本机，不上传任何服务器。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class CrashLog {
  static const _fileName = 'crash_log.txt';
  static const _maxLines = 400;

  /// 安装全局异常捕获。必须在 runApp 之前调用。
  static void install() {
    final previousOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      previousOnError?.call(details);
      _write('FlutterError: ${details.exceptionAsString()}\n'
          '${details.stack ?? ''}');
    };

    PlatformDispatcher.instance.onError = (error, stack) {
      _write('PlatformError: $error\n$stack');
      // 返回 true 表示异常已被处理，不让系统杀掉进程
      return true;
    };

    // 异步错误（未被 await 的 Future 抛错）也要捕获
    runZonedGuarded(() {}, (error, stack) {
      _write('ZoneError: $error\n$stack');
    });
  }

  static Future<void> _write(String text) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File(p.join(dir.path, _fileName));
      final existing = file.existsSync() ? await file.readAsString() : '';
      final stamp = DateTime.now().toIso8601String();
      await file.writeAsString(
        '$existing\n===== $stamp =====\n$text\n',
        flush: true,
      );
      // 只保留最近若干条，避免文件无限增长
      final all = await file.readAsLines();
      if (all.length > _maxLines) {
        await file.writeAsString(
          all.sublist(all.length - _maxLines).join('\n'),
          flush: true,
        );
      }
    } catch (_) {
      // 日志写入失败不能影响主流程
    }
  }

  /// 读取崩溃日志内容；没有日志时返回空字符串。
  static Future<String> read() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File(p.join(dir.path, _fileName));
      if (!file.existsSync()) return '';
      return await file.readAsString();
    } catch (_) {
      return '';
    }
  }

  /// 清空崩溃日志。
  static Future<void> clear() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File(p.join(dir.path, _fileName));
      if (file.existsSync()) await file.delete();
    } catch (_) {}
  }
}
