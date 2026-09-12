package com.iptvplayer.iptv

import android.app.UiModeManager
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.Display
import android.view.WindowManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors
import java.util.zip.ZipInputStream
import kotlin.math.abs

class MainActivity : FlutterActivity() {
    /** Unpacking a release is far too slow for the UI thread. */
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "matchFrameRate" ->
                        result.success(preferRefreshRate(call.argument<Double>("refreshRate")))
                    "displayRefreshRates" -> result.success(displayRefreshRates())
                    "isTelevision" -> result.success(isTelevision())
                    "keepScreenOn" -> {
                        keepScreenOn(call.argument<Boolean>("on") ?: false)
                        result.success(true)
                    }
                    "clearFrameRate" -> {
                        preferDisplayMode(0)
                        result.success(true)
                    }
                    "updateFilePath" -> result.success(updateFile().absolutePath)
                    "updateArchivePath" -> result.success(archiveFile().absolutePath)
                    "unpackUpdate" -> unpackUpdate(call.argument<String>("path"), result)
                    "installUpdate" -> result.success(
                        installUpdate(call.argument<String>("path"))
                    )
                    "canInstallUpdates" -> result.success(canInstallPackages())
                    "requestInstallPermission" -> {
                        openInstallPermission()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * Whether this is a television rather than something held in the hand.
     * Leanback and the television UI mode are what a TV box reports; a device
     * with no touchscreen at all is driven by a remote either way.
     */
    private fun isTelevision(): Boolean {
        val uiMode = getSystemService(UiModeManager::class.java)
        if (uiMode?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION) return true
        return packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
            !packageManager.hasSystemFeature(PackageManager.FEATURE_TOUCHSCREEN)
    }

    /**
     * The refresh rates the display offers at the resolution it is already in,
     * which is what the viewer gets to choose from. Rounded to two places, so
     * a mode reporting 59.94006 is offered as the 59.94 it means.
     */
    private fun displayRefreshRates(): List<Double> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return emptyList()
        val display: Display =
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) display
            else @Suppress("DEPRECATION") windowManager.defaultDisplay) ?: return emptyList()
        val current = display.mode ?: return emptyList()
        return display.supportedModes
            .filter {
                it.physicalWidth == current.physicalWidth &&
                    it.physicalHeight == current.physicalHeight
            }
            .map { Math.round(it.refreshRate * 100.0) / 100.0 }
            .distinct()
            .sorted()
    }

    /**
     * Selects the requested 50Hz or 60Hz mode at the current resolution. Dart
     * maps source frame rates onto those two families before calling us.
     */
    private fun preferRefreshRate(refreshRate: Double?): Boolean {
        if (refreshRate == null) return false
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return false
        val display: Display =
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) display
            else @Suppress("DEPRECATION") windowManager.defaultDisplay) ?: return false
        val current = display.mode ?: return false

        var best: Display.Mode? = null
        var bestError = Double.MAX_VALUE
        for (mode in display.supportedModes) {
            if (mode.physicalWidth != current.physicalWidth ||
                mode.physicalHeight != current.physicalHeight
            ) {
                continue
            }
            val error = abs(mode.refreshRate.toDouble() - refreshRate)
            // A reported 59.94Hz mode is the television's 60Hz family.
            if (error > 0.15) continue
            if (best == null || error < bestError) {
                best = mode
                bestError = error
            }
        }

        val chosen = best ?: return false
        if (chosen.modeId != current.modeId) preferDisplayMode(chosen.modeId)
        return true
    }

    /**
     * Holds the screen awake while something is playing. A television's own
     * sleep timer counts button presses, not playback, so without this it cuts
     * in part-way through a film.
     */
    private fun keepScreenOn(on: Boolean) {
        runOnUiThread {
            if (on) {
                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            } else {
                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
        }
    }

    /** Mode id 0 hands the choice back to the system. */
    private fun preferDisplayMode(modeId: Int) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        runOnUiThread {
            window.attributes = window.attributes.apply {
                preferredDisplayModeId = modeId
            }
        }
    }

    private fun updateFile(): File =
        File(File(cacheDir, "update").apply { mkdirs() }, "app-release.apk")

    private fun archiveFile(): File =
        File(File(cacheDir, "update").apply { mkdirs() }, "app-release.zip")

    /**
     * Extracts the package out of a downloaded release archive. Releases are
     * published zipped because an APK stores its native libraries
     * uncompressed, so the archive is a good deal smaller to download.
     */
    private fun unpackUpdate(path: String?, result: MethodChannel.Result) {
        val archive = if (path.isNullOrEmpty()) archiveFile() else File(path)
        if (!archive.exists() || archive.length() == 0L) {
            result.success(null)
            return
        }
        worker.execute {
            val target = updateFile()
            var unpacked = false
            try {
                ZipInputStream(archive.inputStream().buffered()).use { zip ->
                    var entry = zip.nextEntry
                    while (entry != null) {
                        if (!entry.isDirectory &&
                            entry.name.endsWith(".apk", ignoreCase = true)
                        ) {
                            FileOutputStream(target).use { zip.copyTo(it) }
                            unpacked = true
                            break
                        }
                        entry = zip.nextEntry
                    }
                }
            } catch (_: Throwable) {
                unpacked = false
            }
            // The archive has served its purpose either way, and a release is
            // large enough to be worth clearing out of the cache.
            try {
                archive.delete()
            } catch (_: Throwable) {
            }
            if (!unpacked || target.length() == 0L) {
                try {
                    target.delete()
                } catch (_: Throwable) {
                }
            }
            val unpackedPath = if (unpacked && target.length() > 0L) {
                target.absolutePath
            } else {
                null
            }
            main.post { result.success(unpackedPath) }
        }
    }

    /**
     * Whether this app is allowed to install packages. Android blocks the
     * installer outright until it is, and on a television it does so without
     * showing the viewer anything, which is what made the first attempt at
     * updating look like a button that does nothing.
     */
    private fun canInstallPackages(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            packageManager.canRequestPackageInstalls()

    /**
     * Hands the downloaded package to the system installer. The user still
     * confirms the install, and must have allowed this app to install unknown
     * apps; nothing is installed silently.
     *
     * Answers with what happened rather than a bare success flag:
     *
     *  - `started`    the installer is on screen.
     *  - `permission` this app may not install packages yet, so the setting
     *                 that grants it was opened instead. The caller retries
     *                 when the viewer comes back, which is what used to cost
     *                 them a second press of Update.
     *  - `missing`    there is no package to install.
     *  - `failed`     nothing on this device would open it.
     */
    private fun installUpdate(path: String?): String {
        val file = if (path.isNullOrEmpty()) updateFile() else File(path)
        if (!file.exists() || file.length() == 0L) return "missing"
        if (!canInstallPackages()) {
            openInstallPermission()
            return "permission"
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        val install = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_ACTIVITY_NEW_TASK
            )
        }
        return try {
            startActivity(install)
            "started"
        } catch (_: ActivityNotFoundException) {
            // Some television builds ship no viewer for a package, but still
            // answer the installer's own action.
            try {
                startActivity(
                    @Suppress("DEPRECATION")
                    Intent(Intent.ACTION_INSTALL_PACKAGE).apply {
                        data = uri
                        addFlags(
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                Intent.FLAG_ACTIVITY_NEW_TASK
                        )
                    }
                )
                "started"
            } catch (_: Throwable) {
                "failed"
            }
        } catch (_: Throwable) {
            "failed"
        }
    }

    /** Opens the per-app "install unknown apps" setting for this app. */
    private fun openInstallPermission() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        try {
            startActivity(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName")
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
        } catch (_: Throwable) {
            // A television without that screen leaves the viewer the app's
            // own settings entry, which is beyond what we can open for them.
        }
    }

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }

    private companion object {
        const val CHANNEL = "iptv/system"
    }
}
