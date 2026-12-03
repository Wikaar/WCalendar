package app.wcalendar.wcalendar

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var widgets: MethodChannel? = null
    private var launchDate: String? = null

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        launchDate = widgetDate(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        widgetDate(intent)?.let { widgets?.invokeMethod("openDate", it) }
    }

    private fun widgetDate(intent: Intent?): String? =
        if (intent?.action == HomeWidgets.ACTION_OPEN_DATE) intent.getStringExtra(HomeWidgets.EXTRA_DATE) else null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        widgets = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "wcalendar/widgets").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "update" -> {
                        val json = call.argument<String>("json")
                        if (json == null) {
                            result.error("ARG", "json is required", null)
                        } else {
                            HomeWidgets.save(applicationContext, json)
                            result.success(null)
                        }
                    }
                    "launchDate" -> {
                        result.success(launchDate)
                        launchDate = null
                    }
                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "wcalendar/updater")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "updatesDirectory" -> result.success(File(cacheDir, "updates").apply { mkdirs() }.path)
                    "canInstallPackages" -> result.success(canInstallPackages())
                    "openInstallPermissionSettings" -> {
                        openInstallPermissionSettings()
                        result.success(null)
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.error("ARG", "path is required", null)
                        } else {
                            installApk(File(path), result)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun canInstallPackages(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls()

    private fun openInstallPermissionSettings() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
            )
        }
    }

    private fun installApk(file: File, result: MethodChannel.Result) {
        // Only APKs inside our own updates cache directory may be installed.
        val updatesDir = File(cacheDir, "updates").canonicalFile
        val apk = file.canonicalFile
        if (apk.parentFile != updatesDir || !apk.name.endsWith(".apk") || !apk.isFile) {
            result.error("PATH", "APK must be in the updates directory", null)
            return
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        try {
            startActivity(intent)
            result.success(null)
        } catch (e: ActivityNotFoundException) {
            result.error("INSTALLER", e.message, null)
        }
    }
}
