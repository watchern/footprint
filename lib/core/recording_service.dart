/// 与 Android 前台服务 [RecordingService] 通信。
///
/// 记录期间由前台服务承载一条常驻通知：
/// 一方面给用户「还在记录」的明确信号，另一方面让进程拿到前台优先级，
/// 避免切后台或锁屏后被系统回收导致记录中断。
library;

import 'package:flutter/services.dart';

class RecordingService {
  static const MethodChannel _channel =
      MethodChannel('local.local_footprints/recording');

  /// 启动前台服务并展示常驻通知。
  static Future<void> start({
    required String title,
    required String text,
  }) async {
    try {
      await _channel.invokeMethod<void>('start', {
        'title': title,
        'text': text,
      });
    } catch (_) {
      // 非 Android 平台或通道不可用时忽略：保活只是增强手段，不能影响记录本身
    }
  }

  /// 刷新常驻通知内容（时长 / 里程）。
  static Future<void> update({
    required String title,
    required String text,
  }) async {
    try {
      await _channel.invokeMethod<void>('update', {
        'title': title,
        'text': text,
      });
    } catch (_) {}
  }

  /// 停止前台服务，撤下常驻通知。
  static Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (_) {}
  }

  /// 申请通知权限（Android 13+ 需要）。返回是否已授权。
  static Future<bool> requestNotificationPermission() async {
    try {
      final granted = await _channel
          .invokeMethod<bool>('requestNotificationPermission');
      return granted ?? false;
    } catch (_) {
      return false;
    }
  }
}
