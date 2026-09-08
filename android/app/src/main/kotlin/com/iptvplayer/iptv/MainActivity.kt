package com.iptvplayer.iptv

import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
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
                    else -> result.notImplemented()
                }
            }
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
     * Hands the downloaded package to the system installer. The user still
     * confirms the install, and must have allowed this app to install unknown
     * apps; nothing is installed silently.
     */
    private fun installUpdate(path: String?): Boolean {
        val file = if (path.isNullOrEmpty()) updateFile() else File(path)
        if (!file.exists() || file.length() == 0L) return false
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        startActivity(
            Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_ACTIVITY_NEW_TASK
                )
            }
        )
        return true
    }

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }

    private companion object {
        const val CHANNEL = "iptv/system"
    }
}
