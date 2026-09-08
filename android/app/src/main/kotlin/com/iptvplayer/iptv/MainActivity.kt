package com.iptvplayer.iptv

import android.content.Intent
import android.os.Build
import android.view.Display
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.math.abs

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "matchFrameRate" ->
                        result.success(preferRefreshRate(call.argument<Double>("refreshRate")))
                    "clearFrameRate" -> {
                        preferDisplayMode(0)
                        result.success(true)
                    }
                    "updateFilePath" -> result.success(updateFile().absolutePath)
                    "installUpdate" -> result.success(
                        installUpdate(call.argument<String>("path"))
                    )
                    else -> result.notImplemented()
                }
            }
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

    private companion object {
        const val CHANNEL = "iptv/system"
    }
}
