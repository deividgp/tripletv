package com.tripletv.tripletv

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.speech.RecognizerIntent
import androidx.core.content.FileProvider
import java.io.File
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.graphics.Color
import android.widget.FrameLayout
import android.view.View
import android.view.ViewGroup
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

class MainActivity : FlutterActivity() {
    private var links: MethodChannel? = null

    companion object {
        private const val VOICE_REQUEST = 4711
    }
    private var pendingLink: String? = null

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        pendingLink = intent?.data?.takeIf { it.scheme == "tripletv" }?.toString()
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val link = intent.data?.takeIf { it.scheme == "tripletv" }?.toString() ?: return
        links?.invokeMethod("open", link)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tripletv/video_surface")
        flutterEngine.platformViewsController.registry
            .registerViewFactory("tripletv/video_surface", VideoSurfaceFactory(channel))
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tripletv/display")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "matchFrameRate" -> result.success(matchFrameRate((call.arguments as Number).toDouble()))
                    "refreshRate" -> result.success(currentRefreshRate())
                    // While a video plays the screen must not dim or sleep.
                    "keepScreenOn" -> {
                        val flag = android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                        if (call.arguments == true) window.addFlags(flag) else window.clearFlags(flag)
                        result.success(null)
                    }
                    // A TV (remote, leanback launcher) or a phone/tablet (touch).
                    "isTv" -> result.success(
                        (getSystemService(Context.UI_MODE_SERVICE) as android.app.UiModeManager).currentModeType ==
                            android.content.res.Configuration.UI_MODE_TYPE_TELEVISION ||
                            packageManager.hasSystemFeature("android.software.leanback") ||
                            !packageManager.hasSystemFeature("android.hardware.touchscreen")
                    )
                    // Where Android extracted libtvtunnel.so (the VPN tunnel binary).
                    "nativeLibraryDir" -> result.success(applicationInfo.nativeLibraryDir)
                    else -> result.notImplemented()
                }
            }
        // Voice search: the system's speech recognizer (Google's on the Shield).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tripletv/voice")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "available" -> result.success(
                        packageManager.queryIntentActivities(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH), 0).isNotEmpty(),
                    )
                    "listen" -> listen(call.arguments as? String, result)
                    else -> result.notImplemented()
                }
            }
        // Home screen row and the links it opens (tripletv://resume?id=...).
        val tvHome = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tripletv/tv_home")
        links = tvHome
        tvHome.setMethodCallHandler { call, result ->
            when (call.method) {
                "sync" -> {
                    @Suppress("UNCHECKED_CAST")
                    WatchNext.sync(applicationContext, call.arguments as List<Map<String, Any?>>)
                    result.success(null)
                }
                // The link the app was opened with, once.
                "initialLink" -> {
                    val link = pendingLink
                    pendingLink = null
                    result.success(link)
                }
                else -> result.notImplemented()
            }
        }
        // Error reports: the last crash and the app's log (read off the main thread).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tripletv/crash")
            .setMethodCallHandler { call, result ->
                val main = Handler(Looper.getMainLooper())
                val ctx = applicationContext
                when (call.method) {
                    "device" -> result.success(CrashLog.device(ctx))
                    "lastCrash" -> Thread {
                        val crash = try { CrashLog.lastCrash(ctx) } catch (e: Exception) { null }
                        main.post { result.success(crash) }
                    }.start()
                    "recentLog" -> Thread {
                        val log = CrashLog.recentLog()
                        main.post { result.success(log) }
                    }.start()
                    "markSeen" -> {
                        CrashLog.markSeen(ctx, (call.arguments as Number).toLong())
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tripletv/update")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "installApk" -> result.success(installApk(call.arguments as String))
                    else -> result.notImplemented()
                }
            }
    }

    private var voiceResult: MethodChannel.Result? = null

    /** Asks the speech recognizer for one phrase; the text (or null) goes back. */
    private fun listen(prompt: String?, result: MethodChannel.Result) {
        voiceResult?.success(null)
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_WEB_SEARCH)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, java.util.Locale.getDefault().toLanguageTag())
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            if (prompt != null) putExtra(RecognizerIntent.EXTRA_PROMPT, prompt)
        }
        try {
            voiceResult = result
            @Suppress("DEPRECATION")
            startActivityForResult(intent, VOICE_REQUEST)
        } catch (e: ActivityNotFoundException) {
            voiceResult = null
            result.success(null)
        }
    }

    @Deprecated("Activity result API is not available in FlutterActivity")
    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != VOICE_REQUEST) return
        val text = if (resultCode == Activity.RESULT_OK) {
            data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()
        } else null
        voiceResult?.success(text)
        voiceResult = null
    }

    /**
     * Opens the system installer for a downloaded update. Returns "started",
     * or "permission" when the user must first allow this app to install apps
     * (the settings screen is opened for that).
     */
    private fun installApk(path: String): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
            val ask = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
            try {
                startActivity(ask)
            } catch (e: ActivityNotFoundException) {
                // Some TV builds have no per-app screen: the general security settings.
                startActivity(Intent(Settings.ACTION_SECURITY_SETTINGS))
            }
            return "permission"
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", File(path))
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
        return "started"
    }

    @Suppress("DEPRECATION")
    private fun currentRefreshRate(): Double = windowManager.defaultDisplay.refreshRate.toDouble()

    /**
     * Switches the TV to the display mode (same resolution) whose refresh rate
     * fits the video: 23.976 fps at 23.976/47.95 Hz, 25 fps at 50 Hz, etc. A
     * 25 fps episode on a 59.94 Hz screen repeats frames unevenly (judder).
     * fps <= 0 restores the default mode. Returns the chosen refresh rate.
     */
    @Suppress("DEPRECATION")
    private fun matchFrameRate(fps: Double): Double {
        val display = windowManager.defaultDisplay
        val params = window.attributes
        if (fps <= 0) {
            params.preferredDisplayModeId = 0
            window.attributes = params
            return 0.0
        }
        val current = display.mode
        val candidates = display.supportedModes.filter {
            it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight
        }
        fun error(rate: Float): Double {
            val ratio = rate / fps
            val n = Math.round(ratio).toDouble()
            return if (n < 1) 1.0 else Math.abs(ratio - n) / n
        }
        // Exact multiples win (23.976 over 24 Hz for 23.976 fps); among them the
        // highest rate, so the interface stays smooth (59.94 over 29.97 Hz).
        val best = candidates.filter { error(it.refreshRate) < 0.004 }
            .maxByOrNull { it.refreshRate - 1000 * error(it.refreshRate) } ?: return 0.0
        Log.i("TripleTVDisplay", "video ${fps}fps -> mode ${best.modeId} ${best.refreshRate}Hz")
        if (best.modeId != current.modeId) {
            params.preferredDisplayModeId = best.modeId
            window.attributes = params
        }
        return best.refreshRate.toDouble()
    }
}

/**
 * Video output for Android: a plain SurfaceView that mpv renders into, composed
 * by the system like in Kodi or mpv-android. media_kit's texture-based output
 * shows nothing on some devices (NVIDIA Shield) with current Flutter renderers.
 */
private class VideoSurfaceFactory(private val channel: MethodChannel) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        VideoSurface(context, viewId, channel)
}

private class VideoSurface(context: Context, private val viewId: Int, private val channel: MethodChannel) :
    PlatformView, SurfaceHolder.Callback {

    private val surfaceView = SurfaceView(context).apply {
        // Flutter itself draws into a SurfaceView: put the video layer above it (and
        // below Flutter's overlay layers, where the player controls go).
        setZOrderMediaOverlay(true)
        // Never take key focus: the remote must keep talking to Flutter.
        isFocusable = false
        isFocusableInTouchMode = false
        holder.addCallback(this@VideoSurface)
    }
    private val activity = context as? Activity
    private val handler = Handler(Looper.getMainLooper())
    private var ref = 0L

    // Until mpv draws its first frame the surface is transparent and showed
    // whatever Flutter had on screen before (the list, the resume dialog)
    // under the player's controls: a black layer behind it.
    private val container = FrameLayout(context).apply {
        setBackgroundColor(Color.BLACK)
        isFocusable = false
        isFocusableInTouchMode = false
        addView(surfaceView, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
    }

    override fun getView(): View = container

    override fun surfaceCreated(holder: SurfaceHolder) {}

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
        release(delayed = true)
        ref = Helper.newGlobalRef(holder.surface)
        Log.i(TAG, "surface $viewId ready: ${width}x$height ref=$ref")
        channel.invokeMethod("surface", mapOf("view" to viewId, "wid" to ref, "width" to width, "height" to height))
    }

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        Log.i(TAG, "surface $viewId destroyed")
        channel.invokeMethod("surface", mapOf("view" to viewId, "wid" to 0L, "width" to 0, "height" to 0))
        release(delayed = true)
    }

    /** mpv may still touch the old surface for a moment: free its reference later. */
    private fun release(delayed: Boolean) {
        val old = ref
        ref = 0L
        if (old == 0L) return
        if (delayed) handler.postDelayed({ Helper.deleteGlobalRef(old) }, 5000) else Helper.deleteGlobalRef(old)
    }

    override fun dispose() {
        surfaceView.holder.removeCallback(this)
        release(delayed = true)
        // Hand key focus back to the Flutter view (embedded native views can
        // keep it, leaving the remote unresponsive after leaving the player).
        activity?.findViewById<ViewGroup>(android.R.id.content)?.let { root ->
            handler.post { (root.getChildAt(0) ?: root).requestFocus() }
        }
    }

    private object Helper {
        // JNI helper shipped with media_kit (same one its own video output uses).
        private val cls = Class.forName("com.alexmercerind.mediakitandroidhelper.MediaKitAndroidHelper")
        private val newRef = cls.getDeclaredMethod("newGlobalObjectRef", Any::class.java).apply { isAccessible = true }
        private val delRef = cls.getDeclaredMethod("deleteGlobalObjectRef", Long::class.javaPrimitiveType).apply { isAccessible = true }

        fun newGlobalRef(o: Any): Long = newRef.invoke(null, o) as Long
        fun deleteGlobalRef(ref: Long) {
            try {
                delRef.invoke(null, ref)
            } catch (e: Exception) {
                Log.e(TAG, "deleteGlobalRef", e)
            }
        }
    }

    companion object {
        private const val TAG = "TripleTVSurface"
    }
}
