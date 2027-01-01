package app.glaze.flutter

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import androidx.core.view.ViewCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var powerSaveReceiver: BroadcastReceiver? = null

    override fun onResume() {
        super.onResume()
        HighRefreshRate.apply(this, isPowerSaveMode())
        refreshWindowInsets()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            // Battery saver is often toggled from the notification shade,
            // which returns focus without a resume.
            HighRefreshRate.apply(this, isPowerSaveMode())
            refreshWindowInsets()
        }
    }

    /// Re-requests WindowInsets (including IME visibility) after returning from
    /// another app. When a WebView text field held focus across a background
    /// transition, Android can hide the soft keyboard without delivering the
    /// updated zero-height IME inset on resume, leaving Flutter's
    /// MediaQuery.viewInsets.bottom stuck at the old keyboard height.
    private fun refreshWindowInsets() {
        val decor = window?.decorView ?: return
        ViewCompat.requestApplyInsets(decor)
        decor.post {
            if (decor.isAttachedToWindow) {
                ViewCompat.requestApplyInsets(decor)
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.glaze.flutter/system_settings"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "openNotificationSettings" -> {
                    openNotificationSettings()
                    result.success(null)
                }
                "isPowerSaveMode" -> result.success(isPowerSaveMode())
                else -> result.notImplemented()
            }
        }

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.glaze.flutter/power_save_events"
        ).setStreamHandler(powerSaveStreamHandler())

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.glaze.flutter/media_store"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "scanFile" -> scanFile(call.argument<String>("path"), result)
                else -> result.notImplemented()
            }
        }

        CrashDiagnostics.installJavaCrashHandler(applicationContext)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.glaze.flutter/diagnostics"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "lastExit" -> result.success(CrashDiagnostics.lastExit(this))
                "takeJavaCrash" -> result.success(CrashDiagnostics.takeJavaCrash(this))
                "deviceInfo" -> result.success(CrashDiagnostics.deviceInfo(this))
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SecretStore.CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "dataKey" -> try {
                    result.success(SecretStore.dataKey(applicationContext))
                } catch (e: Exception) {
                    result.error("unavailable", e.javaClass.simpleName, null)
                }
                else -> result.notImplemented()
            }
        }

        SharedFiles.attach(applicationContext, flutterEngine.dartExecutor.binaryMessenger)

        ApkInstaller.clearLeftovers(applicationContext)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            ApkInstaller.CHANNEL
        ).setMethodCallHandler { call, result ->
            ApkInstaller.handle(this, call, result)
        }
    }

    private fun powerManager(): PowerManager? =
        getSystemService(Context.POWER_SERVICE) as? PowerManager

    private fun isPowerSaveMode(): Boolean = powerManager()?.isPowerSaveMode == true

    /// Pushes the power-save flag on every change. Polling cannot see the
    /// moment the phone flips, which is the only thing "follow the system" is
    /// about; ACTION_POWER_SAVE_MODE_CHANGED is the broadcast that can.
    private fun powerSaveStreamHandler() = object : EventChannel.StreamHandler {
        override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
            if (events == null) return
            val receiver = object : BroadcastReceiver() {
                override fun onReceive(context: Context?, intent: Intent?) {
                    events.success(isPowerSaveMode())
                }
            }
            powerSaveReceiver = receiver
            registerReceiver(
                receiver,
                IntentFilter(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED)
            )
            // Seed the stream so a listener that attached after a change still
            // starts from the truth rather than from its own default.
            events.success(isPowerSaveMode())
        }

        override fun onCancel(arguments: Any?) {
            powerSaveReceiver?.let {
                try {
                    unregisterReceiver(it)
                } catch (e: IllegalArgumentException) {
                    // Already gone with the activity.
                }
            }
            powerSaveReceiver = null
        }
    }

    /// Puts a file Glaze wrote into public Downloads in front of the media
    /// scanner, so it lands in MediaStore.
    ///
    /// The system file picker reaches the Glaze folder two ways: from the
    /// device root, through `ExternalStorageProvider`, which walks the real
    /// directory and sees every file; and through the "Downloads" shortcut,
    /// through `DownloadsProvider`, which lists MediaStore rows. A file created
    /// with plain file IO may have no such row, which is why a fresh backup was
    /// invisible under the shortcut and had to be reached from the root.
    ///
    /// Answers as soon as the scan is handed off, not when it finishes: the
    /// export is already written and complete, and the caller must never be
    /// left awaiting a scanner callback that may not come. A path the scanner
    /// will not take is not an error the export should hear about either, so
    /// every outcome is a success.
    private fun scanFile(path: String?, result: MethodChannel.Result) {
        if (!path.isNullOrEmpty()) {
            try {
                // Trailing no-op listener rather than a null one: the scan
                // is fire-and-forget, and a lambda leaves no doubt about which
                // overload this is.
                MediaScannerConnection.scanFile(
                    applicationContext,
                    arrayOf(path),
                    null
                ) { _, _ -> }
            } catch (e: Exception) {
                // No MediaProvider, or a path it refuses. The file is written.
            }
        }
        result.success(null)
    }

    private fun openNotificationSettings() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, packageName)
            }
        } else {
            Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.fromParts("package", packageName, null)
            }
        }

        startActivity(intent)
    }
}
