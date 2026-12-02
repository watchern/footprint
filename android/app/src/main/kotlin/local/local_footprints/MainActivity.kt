package local.local_footprints

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    companion object {
        private const val CHANNEL = "local.local_footprints/recording"
        private const val NOTIFICATION_PERMISSION_REQUEST = 0x1054
    }

    private var pendingPermissionResult: MethodChannel.Result? = null

    /**
     * 引擎创建完成后注册通道：前台服务的启动 / 更新 / 停止，
     * 以及 Android 13+ 的通知权限申请。
     */
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        registerChannel(flutterEngine)
    }

    private fun registerChannel(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        startRecording(
                            call.argument<String>("title") ?: "正在记录轨迹",
                            call.argument<String>("text") ?: "正在采集定位"
                        )
                        result.success(true)
                    }
                    "update" -> {
                        RecordingService.updateNotification(
                            call.argument<String>("title") ?: "正在记录轨迹",
                            call.argument<String>("text") ?: "正在采集定位"
                        )
                        result.success(true)
                    }
                    "stop" -> {
                        stopRecording()
                        result.success(true)
                    }
                    "requestNotificationPermission" -> {
                        requestNotificationPermission(result)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun startRecording(title: String, text: String) {
        val intent = Intent(this, RecordingService::class.java).apply {
            action = RecordingService.ACTION_START
            putExtra(RecordingService.EXTRA_TITLE, title)
            putExtra(RecordingService.EXTRA_TEXT, text)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
    }

    private fun stopRecording() {
        // 停止走 stopService：Android 12+ 不允许从后台启动前台服务，
        // 用 stopService 既能立刻结束服务，也不会触发后台启动限制。
        stopService(Intent(this, RecordingService::class.java))
    }

    /**
     * Activity 被销毁时结束前台服务。
     *
     * 前台服务与 Activity 同进程：用户从最近任务划掉应用时，Activity 会被销毁，
     * 此时若不结束服务，会留下一条撤不掉的常驻通知（僵尸通知）。
     * 已在实时缓冲中的轨迹点不受影响，下次启动会自动恢复。
     */
    override fun onDestroy() {
        stopRecording()
        super.onDestroy()
    }

    /**
     * Android 13+ 需要 POST_NOTIFICATIONS 权限才能展示常驻通知。
     * 用户拒绝也不影响记录本身，只是看不到通知。
     */
    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(true)
            return
        }
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        pendingPermissionResult = result
        requestPermissions(
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            NOTIFICATION_PERMISSION_REQUEST
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == NOTIFICATION_PERMISSION_REQUEST) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
        }
    }
}
