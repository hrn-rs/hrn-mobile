package rs.hrn.mobile

import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

private const val APK_MIME = "application/vnd.android.package-archive"

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        preferHighestRefreshRate()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "rs.hrn.mobile/update").setMethodCallHandler { call, result ->
            when (call.method) {
                "updateDir" -> result.success(updateDir().absolutePath)
                "install" -> result.success(install(call.argument<String>("path")))
                else -> result.notImplemented()
            }
        }
    }

    // Android keeps 60 Hz on many 90/120 Hz panels unless the window asks for a faster mode.
    private fun preferHighestRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        val display = display ?: return
        val current = display.mode
        val best = display.supportedModes
            .filter { it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight }
            .maxByOrNull { it.refreshRate } ?: return
        window.attributes = window.attributes.also { it.preferredDisplayModeId = best.modeId }
    }

    // Must match res/xml/update_paths.xml.
    private fun updateDir(): File = File(cacheDir, "updates").apply { mkdirs() }

    private fun install(path: String?): String {
        if (path == null) return "failed"
        val dir = updateDir().canonicalFile
        val apk = File(path).canonicalFile
        if (apk.parentFile != dir || !apk.isFile || !apk.name.endsWith(".apk")) return "failed"

        val archive = archiveInfo(apk) ?: return "invalid_package"
        if (archive.packageName != packageName) return "invalid_package"
        val mine = signers(packageManager.getPackageInfo(packageName, signingFlag()))
        val theirs = signers(archive)
        if (mine.isEmpty() || theirs.isEmpty()) return "invalid_package"
        if (mine != theirs) return "signature_mismatch"

        if (!packageManager.canRequestPackageInstalls()) {
            startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
            return "needs_permission"
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, APK_MIME)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        // Only a system app may receive the read grant; a third-party APK handler could fake the install.
        intent.component = systemInstaller(intent) ?: return "failed"
        return try {
            startActivity(intent)
            "started"
        } catch (_: ActivityNotFoundException) {
            "failed"
        } catch (_: SecurityException) {
            "failed"
        }
    }

    private fun systemInstaller(intent: Intent): ComponentName? {
        val matches = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.queryIntentActivities(
                intent,
                PackageManager.ResolveInfoFlags.of(PackageManager.MATCH_SYSTEM_ONLY.toLong()),
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.queryIntentActivities(intent, PackageManager.MATCH_SYSTEM_ONLY)
        }
        val info = matches
            .map { it.activityInfo }
            .firstOrNull { it.applicationInfo.flags and ApplicationInfo.FLAG_SYSTEM != 0 }
            ?: return null
        return ComponentName(info.packageName, info.name)
    }

    @Suppress("DEPRECATION")
    private fun signingFlag(): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) PackageManager.GET_SIGNING_CERTIFICATES
        else PackageManager.GET_SIGNATURES

    private fun archiveInfo(apk: File): PackageInfo? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getPackageArchiveInfo(apk.path, PackageManager.PackageInfoFlags.of(signingFlag().toLong()))
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageArchiveInfo(apk.path, signingFlag())
        }

    @Suppress("DEPRECATION")
    private fun signers(info: PackageInfo?): Set<String> {
        val sigs = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info?.signingInfo?.apkContentsSigners
        } else {
            info?.signatures
        } ?: return emptySet()
        return sigs.map { s ->
            MessageDigest.getInstance("SHA-256").digest(s.toByteArray()).joinToString("") { "%02x".format(it) }
        }.toSet()
    }
}
