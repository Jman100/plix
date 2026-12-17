package com.plix.plix

import androidx.core.content.ContextCompat

import android.os.PowerManager
import android.view.SoundEffectConstants
import androidx.media3.common.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.MediaFormat
import android.provider.Settings
import kotlin.math.roundToInt

import android.content.Intent
import android.content.pm.ActivityInfo
import android.graphics.PixelFormat
import android.graphics.Rect
import android.hardware.SensorManager
import android.media.MediaCodecList
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Display
import android.view.KeyEvent
import android.view.OrientationEventListener
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import androidx.lifecycle.Lifecycle
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.text.CueGroup
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.audio.AudioCapabilities
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.SubtitleView
import android.widget.FrameLayout
import android.view.Gravity
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.IntentFilter
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.util.Rational
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs
import io.flutter.embedding.android.FlutterSurfaceView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity: FlutterActivity() {
    private val MEDIA_KEYS_CHANNEL = "com.plix.plix/media_keys"
    private val NATIVE_PLAYER_CHANNEL = "com.plix.plix/native_player"
    private val UPDATER_CHANNEL = "com.plix.plix/updater"

    private var mediaKeysChannel: MethodChannel? = null
    private var nativePlayerChannel: MethodChannel? = null

    private val isTv: Boolean
        get() {
            return try {
                val uiModeManager = getSystemService(Context.UI_MODE_SERVICE) as? android.app.UiModeManager
                val isTvMode = uiModeManager?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION
                val isLeanback = packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_LEANBACK)
                isTvMode || isLeanback
            } catch (_: Exception) {
                false
            }
        }

    private var isScreenOff = false
    private val screenStateReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                Intent.ACTION_SCREEN_OFF -> isScreenOff = true
                Intent.ACTION_SCREEN_ON -> isScreenOff = false
            }
        }
    }

    private val isScreenReallyOff: Boolean
        get() {
            if (isScreenOff) return true
            val powerManager = getSystemService(Context.POWER_SERVICE) as? PowerManager
            return powerManager?.isInteractive == false
        }

    private var screenOffPlaybackEnabled: Boolean? = null
    private var matchContentFrameRateEnabled: Boolean? = null
    private var lastAppliedDisplayModeFps: Float? = null
    private var lastReportedStreamFps: Float? = null
    private var lastFramePtsUs: Long = -1L
    private val ptsFpsSamples = mutableListOf<Float>()
    private var startupStallRecoveryAttempted: Boolean = false
    private var startupStallCheckRunnable: Runnable? = null

    private fun isScreenOffPlaybackAllowed(): Boolean {
        if (screenOffPlaybackEnabled != null) {
            return screenOffPlaybackEnabled == true
        }
        return try {
            val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            prefs.getBoolean("flutter.continue_playback_screen_off", false)
        } catch (_: Exception) {
            false
        }
    }

    private fun isCurrentVideoHdr(): Boolean {
        val format = exoPlayer?.videoFormat ?: return false
        val colorTransfer = format.colorInfo?.colorTransfer ?: C.COLOR_TRANSFER_SDR
        if (colorTransfer == C.COLOR_TRANSFER_ST2084 || colorTransfer == C.COLOR_TRANSFER_HLG) {
            return true
        }
        val codecs = format.codecs?.lowercase() ?: ""
        return codecs.startsWith("dvhe") || codecs.startsWith("dvh1") || codecs.startsWith("dav1")
    }

    private fun isMatchContentFrameRateEnabled(): Boolean {
        if (matchContentFrameRateEnabled != null) {
            return matchContentFrameRateEnabled == true
        }
        return try {
            val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val mode = prefs.getString("flutter.match_content_frame_rate_mode", null)
            when (mode) {
                "all" -> true
                "sdr_only" -> !isCurrentVideoHdr()
                "off" -> false
                else -> prefs.getBoolean("flutter.match_content_frame_rate", false)
            }
        } catch (_: Exception) {
            false
        }
    }
    private var updaterChannel: MethodChannel? = null

    private var isPlayerActive: Boolean = false
    private var mediaSession: MediaSession? = null

    // Native HDR Video Surface & ExoPlayer
    private var videoSurfaceView: SurfaceView? = null
    private var subtitleView: SubtitleView? = null
    private var aspectRatioFrameLayout: AspectRatioFrameLayout? = null
    private var isVideoZoomed: Boolean = false
    private var exoPlayer: ExoPlayer? = null
    private var isSurfaceCreated: Boolean = false
    private val mainHandler = Handler(Looper.getMainLooper())
    private var pollRunnable: Runnable? = null
    private var selectedSubtitleLanguage: String? = null
    private var selectedSubtitleLabel: String? = null
    private var selectedSubtitleIndex: Int? = null
    private var isSubtitleDisabled: Boolean = false
    private var selectedAudioLanguage: String? = null
    private var selectedAudioLabel: String? = null
    private var selectedAudioIndex: Int? = null
    private var wasPlayingInPip: Boolean = false
    private var wasPlayingBeforePip: Boolean = false
    private var isExpandingFromPip: Boolean = false
    private var isActivityResumed: Boolean = false
    private var lastKnownVideoWidth: Int = 1920
    private var lastKnownVideoHeight: Int = 1080
    private val SPEECH_REQUEST_CODE = 9912
    private var speechResultCallback: io.flutter.plugin.common.MethodChannel.Result? = null

    private val PIP_PLAY_PAUSE_ACTION = "com.plix.plix.PIP_PLAY_PAUSE"
    private var pipReceiver: BroadcastReceiver? = null
    private var lastKnownVideoRatio: Float = 16f / 9f

    private var orientationListener: OrientationEventListener? = null
    private var lastPhysicalIsLandscape: Boolean? = null
    private var currentPlaybackSpeed: Float = 1.0f

    override fun getBackgroundMode(): FlutterActivityLaunchConfigs.BackgroundMode {
        return FlutterActivityLaunchConfigs.BackgroundMode.transparent
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                window.colorMode = ActivityInfo.COLOR_MODE_HDR
                window.setFormat(PixelFormat.RGBA_1010102)
                window.decorView.defaultFocusHighlightEnabled = false
            }
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

            val uiModeManager = getSystemService(Context.UI_MODE_SERVICE) as? android.app.UiModeManager
            val isTv = uiModeManager?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
                    packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_LEANBACK)
            if (isTv) {
                window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING)
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }

        setupNativeSurfaceView()
        setupMediaSession()
        registerPipReceiver()
        setupOrientationListener()
        try {
            val screenFilter = IntentFilter().apply {
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(Intent.ACTION_SCREEN_ON)
            }
            registerReceiver(screenStateReceiver, screenFilter)
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    override fun onFlutterSurfaceViewCreated(flutterSurfaceView: FlutterSurfaceView) {
        super.onFlutterSurfaceViewCreated(flutterSurfaceView)
        try {
            flutterSurfaceView.setZOrderMediaOverlay(true)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                flutterSurfaceView.defaultFocusHighlightEnabled = false
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    private fun setupNativeSurfaceView() {
        val root = findViewById<ViewGroup>(android.R.id.content) ?: return

        val aspectLayout = AspectRatioFrameLayout(this).apply {
            resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
            visibility = View.GONE
        }
        aspectRatioFrameLayout = aspectLayout

        val surface = SurfaceView(this).apply {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                holder.setFormat(PixelFormat.RGBA_1010102)
            }
            holder.addCallback(object : SurfaceHolder.Callback {
                override fun surfaceCreated(holder: SurfaceHolder) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        holder.setFormat(PixelFormat.RGBA_1010102)
                    }
                    isSurfaceCreated = true
                    exoPlayer?.setVideoSurfaceHolder(holder)
                }

                override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {}

                override fun surfaceDestroyed(holder: SurfaceHolder) {
                    isSurfaceCreated = false
                    // Do not eagerly detach the surface from ExoPlayer during resize or PiP transitions,
                    // as that forces MediaCodec to drop all non-keyframes until the next GOP IDR keyframe (4-5s freeze).
                    if (isFinishing) {
                        exoPlayer?.clearVideoSurfaceHolder(holder)
                    }
                }
            })
        }
        videoSurfaceView = surface

        aspectLayout.addView(surface, FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.MATCH_PARENT,
            Gravity.CENTER
        ))

        val subView = SubtitleView(this).apply {
            setUserDefaultStyle()
            setUserDefaultTextSize()
        }
        subtitleView = subView
        aspectLayout.addView(subView, FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.MATCH_PARENT,
            Gravity.CENTER
        ))

        // Add behind Flutter's view, centered in root FrameLayout
        root.addView(aspectLayout, 0, FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.MATCH_PARENT,
            Gravity.CENTER
        ))
    }

    private fun requestNotificationPermission() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 901)
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        requestNotificationPermission()

        // Native TV text field platform view
        flutterEngine
            .platformViewsController
            .registry
            .registerViewFactory("plix/tv_edit_text", TvEditTextFactory(flutterEngine.dartExecutor.binaryMessenger))

        // Downloads foreground service channel
        val downloadsChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.plix.plix/downloads")
        downloadsChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "requestPermission" -> {
                    requestNotificationPermission()
                    result.success(true)
                }
                "startForeground" -> {
                    try {
                        requestNotificationPermission()
                        val title = call.argument<String>("title") ?: "Plix Download"
                        val text = call.argument<String>("text") ?: "Downloading..."
                        val progress = call.argument<Int>("progress") ?: -1
                        val indeterminate = call.argument<Boolean>("indeterminate") ?: false
                        val intent = Intent(this, DownloadForegroundService::class.java).apply {
                            action = DownloadForegroundService.ACTION_START
                            putExtra(DownloadForegroundService.EXTRA_TITLE, title)
                            putExtra(DownloadForegroundService.EXTRA_TEXT, text)
                            putExtra(DownloadForegroundService.EXTRA_PROGRESS, progress)
                            putExtra(DownloadForegroundService.EXTRA_INDETERMINATE, indeterminate)
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("START_FAILED", e.message, null)
                    }
                }
                "updateNotification" -> {
                    try {
                        val title = call.argument<String>("title") ?: "Plix Download"
                        val text = call.argument<String>("text") ?: "Downloading..."
                        val progress = call.argument<Int>("progress") ?: -1
                        val indeterminate = call.argument<Boolean>("indeterminate") ?: false
                        val intent = Intent(this, DownloadForegroundService::class.java).apply {
                            action = DownloadForegroundService.ACTION_UPDATE
                            putExtra(DownloadForegroundService.EXTRA_TITLE, title)
                            putExtra(DownloadForegroundService.EXTRA_TEXT, text)
                            putExtra(DownloadForegroundService.EXTRA_PROGRESS, progress)
                            putExtra(DownloadForegroundService.EXTRA_INDETERMINATE, indeterminate)
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("UPDATE_FAILED", e.message, null)
                    }
                }
                "stopForeground" -> {
                    try {
                        val intent = Intent(this, DownloadForegroundService::class.java).apply {
                            action = DownloadForegroundService.ACTION_STOP
                        }
                        stopService(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("STOP_FAILED", e.message, null)
                    }
                }
                "notifyComplete" -> {
                    try {
                        val title = call.argument<String>("title") ?: "Download Complete"
                        val text = call.argument<String>("text") ?: "Download finished. Tap to dismiss."
                        val intent = Intent(this, DownloadForegroundService::class.java).apply {
                            action = DownloadForegroundService.ACTION_COMPLETE
                            putExtra(DownloadForegroundService.EXTRA_TITLE, title)
                            putExtra(DownloadForegroundService.EXTRA_TEXT, text)
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("COMPLETE_FAILED", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        // Updater channel
        updaterChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATER_CHANNEL)
        updaterChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "openUrl" -> {
                    val url = call.argument<String>("url")
                    if (!url.isNullOrBlank()) {
                        try {
                            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("OPEN_FAILED", e.message, null)
                        }
                    } else {
                        result.error("INVALID_URL", "URL was empty", null)
                    }
                }
                "getCacheDir" -> {
                    result.success(cacheDir.absolutePath)
                }
                "getDownloadsDir" -> {
                    try {
                        val publicDownloads = android.os.Environment.getExternalStoragePublicDirectory(android.os.Environment.DIRECTORY_DOWNLOADS)
                        if (!publicDownloads.exists()) {
                            publicDownloads.mkdirs()
                        }
                        val testFile = java.io.File(publicDownloads, ".plix_test")
                        if (testFile.createNewFile()) {
                            testFile.delete()
                            result.success(publicDownloads.absolutePath)
                            return@setMethodCallHandler
                        }
                    } catch (_: Exception) {}

                    try {
                        val extDir = getExternalFilesDir(android.os.Environment.DIRECTORY_DOWNLOADS) ?: externalCacheDir ?: cacheDir
                        if (!extDir.exists()) {
                            extDir.mkdirs()
                        }
                        result.success(extDir.absolutePath)
                    } catch (_: Exception) {
                        result.success(cacheDir.absolutePath)
                    }
                }
                "isTelevision" -> {
                    var isTv = false
                    try {
                        val uiModeManager = getSystemService(android.content.Context.UI_MODE_SERVICE) as? android.app.UiModeManager
                        val isTvMode = uiModeManager?.currentModeType == android.content.res.Configuration.UI_MODE_TYPE_TELEVISION
                        val isLeanback = packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_LEANBACK)
                        isTv = isTvMode || isLeanback
                    } catch (_: Exception) {}
                    result.success(isTv)
                }
                "getDeviceName" -> {
                    var name: String? = null
                    try {
                        name = android.provider.Settings.Global.getString(contentResolver, "device_name")
                    } catch (_: Exception) {}
                    if (name.isNullOrBlank()) {
                        try {
                            name = android.os.Build.MODEL
                        } catch (_: Exception) {}
                    }
                    if (name.isNullOrBlank()) {
                        val isLeanback = packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_LEANBACK)
                        name = if (isLeanback) "Android TV" else "Android Phone"
                    }
                    result.success(name)
                }
                "installApk" -> {
                    val filePath = call.argument<String>("filePath")
                    if (filePath != null) {
                        try {
                            if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O &&
                                !packageManager.canRequestPackageInstalls()) {
                                val permIntent = Intent(
                                    android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:$packageName")
                                )
                                startActivity(permIntent)
                                result.error(
                                    "INSTALL_PERMISSION_REQUIRED",
                                    "Please allow Plix to install unknown apps, then tap Retry.",
                                    null
                                )
                                return@setMethodCallHandler
                            }
                            val file = java.io.File(filePath)
                            if (!file.exists()) {
                                result.error("FILE_NOT_FOUND", "APK file does not exist", null)
                                return@setMethodCallHandler
                            }
                            val contentUri = androidx.core.content.FileProvider.getUriForFile(
                                this,
                                "${applicationContext.packageName}.fileprovider",
                                file
                            )
                            val intent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(contentUri, "application/vnd.android.package-archive")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("INSTALL_ERROR", e.message, null)
                        }
                    } else {
                        result.error("INVALID_ARGUMENT", "filePath is required", null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        // Media keys channel
        mediaKeysChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MEDIA_KEYS_CHANNEL)
        mediaKeysChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "setPlayerActive" -> {
                    isPlayerActive = call.argument<Boolean>("active") ?: false
                    updateMediaSessionActive(isPlayerActive)
                    result.success(true)
                }
                "playSystemSound" -> {
                    if (isTv) {
                        val soundType = call.argument<String>("type") ?: "navigation"
                        val sound = if (soundType == "click") SoundEffectConstants.CLICK else SoundEffectConstants.NAVIGATION_RIGHT
                        window?.decorView?.playSoundEffect(sound)
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        // Native Player channel for true HDR & hardware audio checking
        nativePlayerChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NATIVE_PLAYER_CHANNEL)
        nativePlayerChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "checkAudioSupported" -> {
                    val codec = call.argument<String>("codec") ?: ""
                    kotlin.concurrent.thread {
                        val supported = isAudioCodecSupported(codec)
                        runOnUiThread {
                            result.success(supported)
                        }
                    }
                }
                "getSupportedAudioFormats" -> {
                    kotlin.concurrent.thread {
                        val formats = getSupportedAudioFormats()
                        runOnUiThread {
                            result.success(formats)
                        }
                    }
                }
                "play" -> {
                    val url = call.argument<String>("url") ?: ""
                    val headers = call.argument<Map<String, String>>("headers")
                    val positionMs = (call.argument<Number>("positionMs"))?.toLong() ?: 0L
                    playMedia(url, headers, positionMs)
                    result.success(true)
                }
                "pause" -> {
                    exoPlayer?.pause()
                    result.success(true)
                }
                "resume" -> {
                    exoPlayer?.play()
                    result.success(true)
                }
                "seekTo" -> {
                    val positionMs = (call.argument<Number>("positionMs"))?.toLong() ?: 0L
                    exoPlayer?.seekTo(positionMs)
                    result.success(true)
                }
                "stop" -> {
                    stopPlayback()
                    result.success(true)
                }
                "setScreenOffPlayback" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    screenOffPlaybackEnabled = enabled
                    if (!isTv) {
                        exoPlayer?.setWakeMode(if (enabled) C.WAKE_MODE_NETWORK else C.WAKE_MODE_NONE)
                    }
                    result.success(true)
                }
                "setMatchContentFrameRate" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    matchContentFrameRateEnabled = enabled
                    mainHandler.post {
                        val player = exoPlayer
                        if (player != null) {
                            if (enabled) {
                                val fps = player.videoFormat?.frameRate ?: 0f
                                if (fps > 0f) {
                                    applyMatchContentFrameRate(fps)
                                }
                            } else {
                                resetDisplayMode()
                            }
                        }
                    }
                    result.success(true)
                }
                "setVideoZoom" -> {
                    val zoomed = call.argument<Boolean>("zoomed") ?: false
                    isVideoZoomed = zoomed
                    mainHandler.post {
                        aspectRatioFrameLayout?.let { layout ->
                            layout.resizeMode = if (zoomed) {
                                AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                            } else {
                                AspectRatioFrameLayout.RESIZE_MODE_FIT
                            }
                            layout.requestLayout()
                        }
                    }
                    result.success(true)
                }
                "setPlaybackSpeed" -> {
                    val speed = (call.argument<Number>("speed"))?.toFloat() ?: 1.0f
                    currentPlaybackSpeed = speed
                    mainHandler.post {
                        exoPlayer?.let { p ->
                            p.playbackParameters = androidx.media3.common.PlaybackParameters(speed)
                        }
                    }
                    result.success(true)
                }
                "setVideoBounds" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode) {
                        result.success(true)
                        return@setMethodCallHandler
                    }
                    val x = (call.argument<Number>("x"))?.toInt() ?: 0
                    val y = (call.argument<Number>("y"))?.toInt() ?: 0
                    val width = (call.argument<Number>("width"))?.toInt() ?: ViewGroup.LayoutParams.MATCH_PARENT
                    val height = (call.argument<Number>("height"))?.toInt() ?: ViewGroup.LayoutParams.MATCH_PARENT
                    val gravity = if (y > 0 || (height != ViewGroup.LayoutParams.MATCH_PARENT && height > 0)) (Gravity.TOP or Gravity.CENTER_HORIZONTAL) else Gravity.CENTER
                    val updateRunnable = Runnable {
                        aspectRatioFrameLayout?.let { layout ->
                            val lp = FrameLayout.LayoutParams(width, height, gravity).apply {
                                topMargin = y
                                leftMargin = x
                            }
                            layout.layoutParams = lp
                            layout.requestLayout()
                        }
                        updatePipParams(exoPlayer?.isPlaying == true)
                    }
                    if (Looper.myLooper() == Looper.getMainLooper()) {
                        updateRunnable.run()
                    } else {
                        mainHandler.post(updateRunnable)
                    }
                    result.success(true)
                }
                "openUrl" -> {
                    val url = call.argument<String>("url")
                    if (!url.isNullOrEmpty()) {
                        try {
                            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("ERROR", e.message, null)
                        }
                    } else {
                        result.error("INVALID_URL", "URL is empty", null)
                    }
                }
                "openYoutubeTrailer" -> {
                    val videoKey = call.argument<String>("videoKey")
                    val title = call.argument<String>("title")
                    if (!videoKey.isNullOrBlank()) {
                        try {
                            val intent = Intent(this, TrailerPlayerActivity::class.java).apply {
                                putExtra("videoKey", videoKey)
                                if (!title.isNullOrBlank()) putExtra("title", title)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("TRAILER_ERROR", e.message, null)
                        }
                    } else {
                        result.error("INVALID_KEY", "videoKey is empty", null)
                    }
                }
                "enterPipMode" -> {
                    val entered = enterPictureInPictureIfSupported()
                    result.success(entered)
                }
                "getState" -> {
                    val pos = exoPlayer?.currentPosition ?: 0L
                    val dur = exoPlayer?.duration ?: 0L
                    val isPlaying = exoPlayer?.isPlaying ?: false
                    val buffered = exoPlayer?.bufferedPosition ?: 0L
                    result.success(mapOf(
                        "position" to pos,
                        "duration" to (if (dur < 0) 0L else dur),
                        "isPlaying" to isPlaying,
                        "buffered" to buffered
                    ))
                }
                "setSubtitleTrack" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    val language = call.argument<String>("language")
                    val label = call.argument<String>("label")
                    val trackIndex = (call.argument<Number>("trackIndex"))?.toInt()
                    isSubtitleDisabled = !enabled
                    selectedSubtitleLanguage = language
                    selectedSubtitleLabel = label
                    selectedSubtitleIndex = trackIndex
                    applySubtitleSelection()
                    result.success(true)
                }
                "setAudioTrack" -> {
                    val trackIndex = (call.argument<Number>("trackIndex"))?.toInt()
                    val language = call.argument<String>("language")
                    val label = call.argument<String>("label")
                    selectedAudioIndex = trackIndex
                    selectedAudioLanguage = language
                    selectedAudioLabel = label
                    applyAudioSelection()
                    result.success(true)
                }
                "startVoiceRecognition" -> {
                    speechResultCallback = result
                    val intent = Intent(android.speech.RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                        putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE_MODEL, android.speech.RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                        putExtra(android.speech.RecognizerIntent.EXTRA_PROMPT, "Speak to search Plix...")
                    }
                    try {
                        startActivityForResult(intent, SPEECH_REQUEST_CODE)
                    } catch (e: Exception) {
                        speechResultCallback?.success("")
                        speechResultCallback = null
                    }
                }
                "getVolume" -> {
                    try {
                        val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        val current = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
                        val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                        val percent = if (max > 0) current.toFloat() / max.toFloat() else 0f
                        result.success(percent.toDouble())
                    } catch (e: Exception) {
                        result.success(0.5)
                    }
                }
                "setVolume" -> {
                    try {
                        val percent = (call.argument<Number>("percent"))?.toFloat() ?: 0.5f
                        val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                        val target = (percent.coerceIn(0f, 1f) * max).roundToInt()
                        audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, target, 0)
                        val newPercent = if (max > 0) target.toFloat() / max.toFloat() else 0f
                        result.success(newPercent.toDouble())
                    } catch (e: Exception) {
                        result.success(0.5)
                    }
                }
                "getBrightness" -> {
                    try {
                        val lp = window.attributes
                        var brightness = lp.screenBrightness
                        if (brightness < 0f) {
                            val sysBrightness = Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS)
                            brightness = sysBrightness / 255f
                        }
                        result.success(brightness.coerceIn(0.01f, 1f).toDouble())
                    } catch (e: Exception) {
                        result.success(0.5)
                    }
                }
                "setBrightness" -> {
                    try {
                        val percent = (call.argument<Number>("percent"))?.toFloat() ?: 0.5f
                        val clamped = percent.coerceIn(0.01f, 1f)
                        mainHandler.post {
                            val lp = window.attributes
                            lp.screenBrightness = clamped
                            window.attributes = lp
                        }
                        result.success(clamped.toDouble())
                    } catch (e: Exception) {
                        result.success(0.5)
                    }
                }
                "resetBrightness" -> {
                    try {
                        mainHandler.post {
                            val lp = window.attributes
                            lp.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                            window.attributes = lp
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == SPEECH_REQUEST_CODE) {
            if (resultCode == RESULT_OK && data != null) {
                val results = data.getStringArrayListExtra(android.speech.RecognizerIntent.EXTRA_RESULTS)
                val spokenText = results?.firstOrNull() ?: ""
                speechResultCallback?.success(spokenText)
            } else {
                speechResultCallback?.success("")
            }
            speechResultCallback = null
        }
    }

    private fun applySubtitleSelection() {
        val player = exoPlayer ?: return
        try {
            val builder = player.trackSelectionParameters.buildUpon()
            builder.clearOverridesOfType(C.TRACK_TYPE_TEXT)
            if (isSubtitleDisabled) {
                builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                player.trackSelectionParameters = builder.build()
                return
            }

            builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
            val targetTrackIndex = selectedSubtitleIndex
            val lang = selectedSubtitleLanguage
            val label = selectedSubtitleLabel

            var overrideSet = false
            var selectedMediaGroup: androidx.media3.common.TrackGroup? = null
            val currentTracks = player.currentTracks

            // 0. If targetTrackIndex is -1 (external/downloaded subtitle handled by Flutter overlay),
            // disable internal text track overrides so ExoPlayer does not default to an embedded track (e.g. Arabic).
            if (targetTrackIndex != null && targetTrackIndex == -1) {
                builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                player.trackSelectionParameters = builder.build()
                return
            }

            // 1. If targetTrackIndex is provided, select the exact text track by 0-based index
            if (targetTrackIndex != null && targetTrackIndex >= 0) {
                var textTrackCounter = 0
                for (group in currentTracks.groups) {
                    if (group.type == C.TRACK_TYPE_TEXT) {
                        val mediaGroup = group.mediaTrackGroup
                        for (i in 0 until mediaGroup.length) {
                            val format = mediaGroup.getFormat(i)
                            val mime = format.sampleMimeType?.lowercase() ?: ""
                            val isBitmapSub = mime.contains("vobsub") || mime.contains("pgs") || mime.contains("dvd") || (mime.contains("image") && !mime.contains("subrip"))
                            if (textTrackCounter == targetTrackIndex) {
                                if (!isBitmapSub) {
                                    builder.setOverrideForType(
                                        TrackSelectionOverride(mediaGroup, listOf(i))
                                    )
                                    selectedMediaGroup = mediaGroup
                                    overrideSet = true
                                }
                                break
                            }
                            textTrackCounter++
                        }
                        if (overrideSet) break
                    }
                }
            }

            // 2. Fallback to matching by label / language if index match was not applied
            if (!overrideSet) {
                for (group in currentTracks.groups) {
                    if (group.type == C.TRACK_TYPE_TEXT) {
                        val mediaGroup = group.mediaTrackGroup
                        for (i in 0 until mediaGroup.length) {
                            val format = mediaGroup.getFormat(i)
                            val mime = format.sampleMimeType?.lowercase() ?: ""
                            val isBitmapSub = mime.contains("vobsub") || mime.contains("pgs") || mime.contains("dvd") || (mime.contains("image") && !mime.contains("subrip"))
                            if (isBitmapSub) continue

                            val langMatches = !lang.isNullOrEmpty() && (
                                format.language?.equals(lang, ignoreCase = true) == true ||
                                (lang.length >= 2 && format.language?.startsWith(lang.substring(0, 2), ignoreCase = true) == true)
                            )
                            val labelMatches = !label.isNullOrEmpty() && (
                                format.label?.contains(label, ignoreCase = true) == true ||
                                label.contains(format.label ?: "", ignoreCase = true)
                            )

                            if (langMatches || labelMatches) {
                                builder.setOverrideForType(
                                    TrackSelectionOverride(mediaGroup, listOf(i))
                                )
                                selectedMediaGroup = mediaGroup
                                overrideSet = true
                                break
                            }
                        }
                        if (overrideSet) break
                    }
                }
            }

            if (!lang.isNullOrEmpty()) {
                builder.setPreferredTextLanguage(lang)
            }
            player.trackSelectionParameters = builder.build()
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    private fun applyAudioSelection() {
        val player = exoPlayer ?: return
        try {
            val builder = player.trackSelectionParameters.buildUpon()
            val targetTrackIndex = selectedAudioIndex
            val lang = selectedAudioLanguage
            val label = selectedAudioLabel

            var overrideSet = false
            val currentTracks = player.currentTracks

            // 1. If targetTrackIndex is provided, select the exact audio track by 0-based index
            if (targetTrackIndex != null && targetTrackIndex >= 0) {
                var audioTrackCounter = 0
                for (group in currentTracks.groups) {
                    if (group.type == C.TRACK_TYPE_AUDIO) {
                        val mediaGroup = group.mediaTrackGroup
                        for (i in 0 until mediaGroup.length) {
                            if (audioTrackCounter == targetTrackIndex) {
                                builder.setOverrideForType(
                                    TrackSelectionOverride(mediaGroup, listOf(i))
                                )
                                overrideSet = true
                                break
                            }
                            audioTrackCounter++
                        }
                        if (overrideSet) break
                    }
                }
            }

            // 2. Fallback to matching by label / language
            if (!overrideSet) {
                for (group in currentTracks.groups) {
                    if (group.type == C.TRACK_TYPE_AUDIO) {
                        val mediaGroup = group.mediaTrackGroup
                        for (i in 0 until mediaGroup.length) {
                            val format = mediaGroup.getFormat(i)
                            val langMatches = !lang.isNullOrEmpty() && (
                                format.language?.equals(lang, ignoreCase = true) == true ||
                                (lang.length >= 2 && format.language?.startsWith(lang.substring(0, 2), ignoreCase = true) == true)
                            )
                            val labelMatches = !label.isNullOrEmpty() && (
                                format.label?.contains(label, ignoreCase = true) == true ||
                                label.contains(format.label ?: "", ignoreCase = true)
                            )

                            if (langMatches || labelMatches) {
                                builder.setOverrideForType(
                                    TrackSelectionOverride(mediaGroup, listOf(i))
                                )
                                overrideSet = true
                                break
                            }
                        }
                        if (overrideSet) break
                    }
                }
            }

            if (!overrideSet && !lang.isNullOrEmpty()) {
                builder.setPreferredAudioLanguage(lang)
            }
            player.trackSelectionParameters = builder.build()
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    private fun isAudioCodecSupported(codec: String): Boolean {
        val lower = codec.lowercase().trim()
        if (lower.isEmpty()) return true

        // Universal standard codecs natively supported across all Android platforms without passthrough
        if (lower == "aac" || lower == "mp4a" || lower == "mp3" || lower == "flac" ||
            lower == "opus" || lower == "vorbis" || lower == "pcm" || lower == "wav" ||
            lower == "alac" || lower.startsWith("pcm_")) {
            return true
        }

        val encodingsToCheck = when {
            lower == "ac3" || lower == "ac-3" || lower == "dolby digital" -> {
                listOf(AudioFormat.ENCODING_AC3)
            }
            lower == "eac3" || lower == "e-ac3" || lower == "ec-3" || lower == "eac-3" ||
            lower == "dolby digital plus" || lower == "dd+" || lower == "eac3-joc" || lower == "atmos" -> {
                val list = mutableListOf(AudioFormat.ENCODING_E_AC3)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    list.add(AudioFormat.ENCODING_E_AC3_JOC)
                }
                list
            }
            lower == "ac4" || lower == "ac-4" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    listOf(AudioFormat.ENCODING_AC4)
                } else emptyList()
            }
            lower == "dca" || lower == "dts" || lower.contains("dts") -> {
                val list = mutableListOf<Int>()
                list.add(AudioFormat.ENCODING_DTS)
                list.add(AudioFormat.ENCODING_DTS_HD)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    list.add(AudioFormat.ENCODING_DTS_UHD)
                }
                list
            }
            lower == "truehd" || lower == "true-hd" || lower == "mlp" -> {
                listOf(AudioFormat.ENCODING_DOLBY_TRUEHD)
            }
            else -> return true
        }

        try {
            // 1. Check AudioCapabilities (HDMI passthrough / receiver capabilities)
            val capabilities = AudioCapabilities.getCapabilities(this)
            for (encoding in encodingsToCheck) {
                if (capabilities.supportsEncoding(encoding)) {
                    android.util.Log.i("PlixAudio", "Codec $lower supported via AudioCapabilities (encoding $encoding)")
                    return true
                }
            }

            // 2. Check connected output devices (HDMI, soundbar, eARC, etc. on API 23+)
            val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            if (audioManager != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val devices = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
                for (device in devices) {
                    val supportedEncodings = device.encodings
                    for (encoding in encodingsToCheck) {
                        if (supportedEncodings.contains(encoding)) {
                            android.util.Log.i("PlixAudio", "Codec $lower supported via Device ${device.productName} (encoding $encoding)")
                            return true
                        }
                    }
                }
            }

            // 3. Check direct playback support via AudioTrack (Android 10+)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                for (encoding in encodingsToCheck) {
                    try {
                        val format = AudioFormat.Builder()
                            .setEncoding(encoding)
                            .setSampleRate(48000)
                            .setChannelMask(AudioFormat.CHANNEL_OUT_5POINT1)
                            .build()
                        val attributes = android.media.AudioAttributes.Builder()
                            .setUsage(android.media.AudioAttributes.USAGE_MEDIA)
                            .setContentType(android.media.AudioAttributes.CONTENT_TYPE_MOVIE)
                            .build()
                        if (android.media.AudioTrack.isDirectPlaybackSupported(format, attributes)) {
                            android.util.Log.i("PlixAudio", "Codec $lower supported via AudioTrack direct playback (encoding $encoding)")
                            return true
                        }
                    } catch (_: Exception) {}
                }
            }

            // 4. Check MediaCodecList for hardware or software decoders
            val mimeList = when {
                lower == "ac3" || lower == "ac-3" || lower == "dolby digital" -> listOf("audio/ac3")
                lower == "eac3" || lower == "e-ac3" || lower == "ec-3" || lower == "eac-3" ||
                lower == "dolby digital plus" || lower == "dd+" || lower == "eac3-joc" || lower == "atmos" -> listOf("audio/eac3", "audio/eac3-joc")
                lower == "ac4" || lower == "ac-4" -> listOf("audio/ac4")
                lower == "dca" || lower == "dts" || lower.contains("dts") -> listOf("audio/vnd.dts", "audio/vnd.dts.hd", "audio/vnd.dts.uhd", "audio/dts")
                lower == "truehd" || lower == "true-hd" || lower == "mlp" -> listOf("audio/true-hd", "audio/mlp")
                else -> emptyList()
            }
            val codecList = MediaCodecList(MediaCodecList.ALL_CODECS)
            for (info in codecList.codecInfos) {
                if (info.isEncoder) continue
                for (type in info.supportedTypes) {
                    for (mime in mimeList) {
                        if (type.equals(mime, ignoreCase = true)) {
                            android.util.Log.i("PlixAudio", "Codec $lower supported via MediaCodec ${info.name}")
                            return true
                        }
                    }
                }
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }
        android.util.Log.i("PlixAudio", "Codec $lower is NOT supported on this device")
        return false
    }

    private fun getSupportedAudioFormats(): List<String> {
        val supported = mutableListOf("aac", "mp3", "flac", "opus", "vorbis", "pcm", "wav", "alac")
        if (isAudioCodecSupported("ac3")) {
            supported.add("ac3")
        }
        if (isAudioCodecSupported("eac3")) {
            supported.add("eac3")
        }
        if (isAudioCodecSupported("dts")) {
            supported.add("dts")
            supported.add("dca")
            supported.add("dts-hd")
        }
        if (isAudioCodecSupported("truehd")) {
            supported.add("truehd")
        }
        if (isAudioCodecSupported("ac4")) {
            supported.add("ac4")
        }
        return supported
    }

    private fun playMedia(url: String, headers: Map<String, String>?, positionMs: Long) {
        android.util.Log.i("MainActivity", "playMedia URL: $url")
        stopPlayback()
        startupStallRecoveryAttempted = false

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                window.colorMode = ActivityInfo.COLOR_MODE_HDR
                videoSurfaceView?.holder?.setFormat(PixelFormat.RGBA_1010102)
            } catch (e: Exception) {
                e.printStackTrace()
            }
        }
        videoSurfaceView?.visibility = View.VISIBLE
        aspectRatioFrameLayout?.visibility = View.VISIBLE

        val renderersFactory = object : DefaultRenderersFactory(this) {
            override fun buildAudioSink(
                context: Context,
                enableFloatOutput: Boolean,
                enableAudioTrackPlaybackParams: Boolean
            ): AudioSink {
                return DefaultAudioSink.Builder(context)
                    .setAudioCapabilities(AudioCapabilities.getCapabilities(context))
                    .setEnableFloatOutput(enableFloatOutput)
                    .setEnableAudioTrackPlaybackParams(false)
                    .build()
            }
        }.apply {
            setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_PREFER)
        }

        val player = ExoPlayer.Builder(this, renderersFactory)
            .setVideoChangeFrameRateStrategy(
                if (isMatchContentFrameRateEnabled()) {
                    C.VIDEO_CHANGE_FRAME_RATE_STRATEGY_ONLY_IF_SEAMLESS
                } else {
                    C.VIDEO_CHANGE_FRAME_RATE_STRATEGY_OFF
                }
            )
            .build().apply {
            val audioAttributes = AudioAttributes.Builder()
                .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                .setUsage(C.USAGE_MEDIA)
                .build()
            setAudioAttributes(audioAttributes, true)
            if (!isTv && isScreenOffPlaybackAllowed()) {
                setWakeMode(C.WAKE_MODE_NETWORK)
            } else {
                setWakeMode(C.WAKE_MODE_NONE)
            }
            videoSurfaceView?.let { setVideoSurfaceView(it) }

            val httpDataSourceFactory = DefaultHttpDataSource.Factory()
            headers?.let {
                httpDataSourceFactory.setDefaultRequestProperties(it)
            }
            val dataSourceFactory = androidx.media3.datasource.DefaultDataSource.Factory(this@MainActivity, httpDataSourceFactory)

            val isLocalFile = url.startsWith("file://") ||
                (url.startsWith("/") && !url.contains("?") && java.io.File(url).exists())

            val parsedUri = if (isLocalFile) {
                if (url.startsWith("file://")) Uri.parse(url) else Uri.fromFile(java.io.File(url))
            } else {
                Uri.parse(url)
            }
            val mediaItem = MediaItem.fromUri(parsedUri)
            val mediaSource = if (url.contains(".m3u8")) {
                HlsMediaSource.Factory(dataSourceFactory).createMediaSource(mediaItem)
            } else {
                ProgressiveMediaSource.Factory(dataSourceFactory).createMediaSource(mediaItem)
            }

            addListener(object : Player.Listener {
                override fun onVideoSizeChanged(videoSize: VideoSize) {
                    if (videoSize.width > 0 && videoSize.height > 0) {
                        lastKnownVideoWidth = videoSize.width
                        lastKnownVideoHeight = videoSize.height
                        val ratio = (videoSize.width.toFloat() * videoSize.pixelWidthHeightRatio) / videoSize.height.toFloat()
                        lastKnownVideoRatio = ratio
                        mainHandler.post {
                            aspectRatioFrameLayout?.setAspectRatio(ratio)
                        }
                        updatePipParams(exoPlayer?.isPlaying == true)
                    }
                }

                override fun onPlaybackStateChanged(playbackState: Int) {
                    if (playbackState == Player.STATE_BUFFERING) {
                        mainHandler.post {
                            nativePlayerChannel?.invokeMethod("onBufferingChanged", mapOf("isBuffering" to true))
                        }
                    } else if (playbackState == Player.STATE_READY) {
                        val fps = exoPlayer?.videoFormat?.frameRate ?: 0f
                        if (fps > 0f) {
                            if (isMatchContentFrameRateEnabled()) {
                                applyMatchContentFrameRate(fps)
                            }
                            mainHandler.post {
                                nativePlayerChannel?.invokeMethod("onVideoFrameRateChanged", mapOf("fps" to fps.toDouble()))
                            }
                        }
                        mainHandler.post {
                            nativePlayerChannel?.invokeMethod("onBufferingChanged", mapOf("isBuffering" to false))
                            nativePlayerChannel?.invokeMethod("onPlayerReady", mapOf(
                                "duration" to (if (duration < 0) 0L else duration)
                            ))
                        }
                        if (isPlaying) {
                            scheduleStartupStallCheck()
                        }
                    } else if (playbackState == Player.STATE_ENDED) {
                        mainHandler.post {
                            nativePlayerChannel?.invokeMethod("onBufferingChanged", mapOf("isBuffering" to false))
                            nativePlayerChannel?.invokeMethod("onPlayerEnded", null)
                        }
                    }
                }

                override fun onPlayerError(error: PlaybackException) {
                    val rootCause = generateSequence<Throwable>(error.cause) { it.cause }.lastOrNull()
                    val detail = if (rootCause != null) {
                        val msg = rootCause.message?.takeIf { it.isNotBlank() } ?: rootCause.javaClass.simpleName
                        "${error.message ?: error.errorCodeName} (${error.errorCodeName}: $msg)"
                    } else {
                        "${error.message ?: "Playback error"} (${error.errorCodeName})"
                    }
                    mainHandler.post {
                        nativePlayerChannel?.invokeMethod("onBufferingChanged", mapOf("isBuffering" to false))
                        nativePlayerChannel?.invokeMethod("onPlayerError", mapOf("error" to detail))
                    }
                }

                override fun onIsPlayingChanged(isPlaying: Boolean) {
                    mainHandler.post {
                        nativePlayerChannel?.invokeMethod("onIsPlayingChanged", mapOf("isPlaying" to isPlaying))
                    }
                    updateMediaSessionActive(isPlaying)
                    updatePipParams(isPlaying)
                    if (isPlaying && playbackState == Player.STATE_READY) {
                        scheduleStartupStallCheck()
                    } else if (!isPlaying) {
                        cancelStartupStallCheck()
                    }
                }

                override fun onTracksChanged(tracks: Tracks) {
                    if (!isSubtitleDisabled) {
                        applySubtitleSelection()
                    }
                    applyAudioSelection()
                    val fps = exoPlayer?.videoFormat?.frameRate ?: 0f
                    if (fps > 0f) {
                        if (isMatchContentFrameRateEnabled()) {
                            applyMatchContentFrameRate(fps)
                        }
                        mainHandler.post {
                            nativePlayerChannel?.invokeMethod("onVideoFrameRateChanged", mapOf("fps" to fps.toDouble()))
                        }
                    }
                }

                override fun onCues(cueGroup: CueGroup) {
                    mainHandler.post {
                        if (isSubtitleDisabled) {
                            subtitleView?.setCues(emptyList())
                            nativePlayerChannel?.invokeMethod("onSubtitleCue", mapOf("text" to ""))
                            nativePlayerChannel?.invokeMethod("onSubtitleBitmapCue", null)
                            return@post
                        }
                        val bitmapCue = cueGroup.cues.firstOrNull { it.bitmap != null }
                        if (bitmapCue != null && bitmapCue.bitmap != null) {
                            try {
                                val stream = java.io.ByteArrayOutputStream()
                                bitmapCue.bitmap!!.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, stream)
                                val bytes = stream.toByteArray()
                                nativePlayerChannel?.invokeMethod("onSubtitleBitmapCue", mapOf("bytes" to bytes))
                            } catch (e: Exception) {
                                e.printStackTrace()
                            }
                            nativePlayerChannel?.invokeMethod("onSubtitleCue", mapOf("text" to ""))
                        } else {
                            subtitleView?.setCues(emptyList())
                            nativePlayerChannel?.invokeMethod("onSubtitleBitmapCue", null)
                            val text = if (cueGroup.cues.isEmpty()) {
                                ""
                            } else {
                                cueGroup.cues.mapNotNull { it.text?.toString()?.trim() }.filter { it.isNotEmpty() }.joinToString("\n")
                            }
                            nativePlayerChannel?.invokeMethod("onSubtitleCue", mapOf("text" to text))
                        }
                    }
                }
            })

            setMediaSource(mediaSource)
            setVideoFrameMetadataListener { presentationTimeUs, _, format, mediaFormat ->
                var detectedFps = format.frameRate
                if (detectedFps <= 0f) {
                    val prevPts = lastFramePtsUs
                    lastFramePtsUs = presentationTimeUs
                    if (prevPts >= 0L && presentationTimeUs > prevPts) {
                        val deltaUs = presentationTimeUs - prevPts
                        val instantFps = 1_000_000.0f / deltaUs.toFloat()
                        if (instantFps in 10f..144f) {
                            ptsFpsSamples.add(instantFps)
                            if (ptsFpsSamples.size >= 5) {
                                val median = ptsFpsSamples.sorted()[ptsFpsSamples.size / 2]
                                val standardRates = floatArrayOf(
                                    23.976f, 24.0f, 25.0f, 29.97f, 30.0f,
                                    48.0f, 50.0f, 59.94f, 60.0f, 119.88f, 120.0f
                                )
                                detectedFps = standardRates.firstOrNull {
                                    kotlin.math.abs(it - median) < 0.15f
                                } ?: median
                                // Keep rolling window bounded if stream rate changes mid-playback
                                if (ptsFpsSamples.size > 15) {
                                    ptsFpsSamples.removeAt(0)
                                }
                            }
                        }
                    }
                    if (detectedFps <= 0f && ptsFpsSamples.isEmpty() && mediaFormat != null && mediaFormat.containsKey(MediaFormat.KEY_FRAME_RATE)) {
                        // Only use MediaFormat if we haven't started collecting PTS samples yet?
                        // Wait until 5 PTS samples are collected so Amlogic's default 30Hz doesn't trigger a false switch.
                    }
                }
                if (detectedFps > 0f) {
                    val prevReported = lastReportedStreamFps
                    if (prevReported == null || kotlin.math.abs(prevReported - detectedFps) >= 0.05f) {
                        lastReportedStreamFps = detectedFps
                        if (isMatchContentFrameRateEnabled()) {
                            applyMatchContentFrameRate(detectedFps)
                        }
                        mainHandler.post {
                            nativePlayerChannel?.invokeMethod("onVideoFrameRateChanged", mapOf("fps" to detectedFps.toDouble()))
                        }
                    }
                }
            }
            prepare()
            playbackParameters = androidx.media3.common.PlaybackParameters(currentPlaybackSpeed)
            applySubtitleSelection()
            applyAudioSelection()
            if (positionMs > 0) {
                seekTo(positionMs)
            }
            play()
            updatePipParams(true)
        }
        exoPlayer = player
        startPeriodicUpdates()
    }

    private fun startPeriodicUpdates() {
        stopPeriodicUpdates()
        pollRunnable = object : Runnable {
            override fun run() {
                exoPlayer?.let { player ->
                    val pos = player.currentPosition
                    val dur = player.duration
                    val isPlaying = player.isPlaying
                    mainHandler.post {
                        nativePlayerChannel?.invokeMethod("onPositionUpdate", mapOf(
                            "position" to pos,
                            "duration" to (if (dur < 0) 0L else dur),
                            "isPlaying" to isPlaying
                        ))
                    }
                }
                mainHandler.postDelayed(this, 500)
            }
        }
        mainHandler.post(pollRunnable!!)
    }

    private fun stopPeriodicUpdates() {
        pollRunnable?.let { mainHandler.removeCallbacks(it) }
        pollRunnable = null
    }

    private fun applyMatchContentFrameRate(fps: Float) {
        if (!isMatchContentFrameRateEnabled() || fps <= 0f) return
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        val prev = lastAppliedDisplayModeFps
        if (prev != null && kotlin.math.abs(prev - fps) < 0.01f) return
        mainHandler.post {
            try {
                val display = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    this.display
                } else {
                    @Suppress("DEPRECATION")
                    windowManager.defaultDisplay
                } ?: return@post
                val currentMode = display.mode ?: return@post
                val sameResModes = display.supportedModes.filter {
                    it.physicalWidth == currentMode.physicalWidth &&
                        it.physicalHeight == currentMode.physicalHeight
                }
                if (sameResModes.isEmpty()) return@post

                val preferDoubleRefresh = fps in 24.5f..31.0f
                val doubleMatch = if (preferDoubleRefresh) {
                    val target = fps * 2f
                    sameResModes
                        .filter { kotlin.math.abs(it.refreshRate - target) < 0.25f }
                        .minByOrNull { kotlin.math.abs(it.refreshRate - target) }
                } else null

                val exactMatch = sameResModes
                    .filter { kotlin.math.abs(it.refreshRate - fps) < 0.15f }
                    .minByOrNull { kotlin.math.abs(it.refreshRate - fps) }
                val nearMatch = sameResModes
                    .filter { kotlin.math.abs(it.refreshRate - fps) < 0.5f }
                    .minByOrNull { kotlin.math.abs(it.refreshRate - fps) }
                val multipleMatch = (2..5).firstNotNullOfOrNull { mult ->
                    val target = fps * mult
                    sameResModes
                        .filter { kotlin.math.abs(it.refreshRate - target) < 0.15f }
                        .minByOrNull { kotlin.math.abs(it.refreshRate - target) }
                }

                val bestMode = doubleMatch ?: exactMatch ?: nearMatch ?: multipleMatch ?: return@post
                lastAppliedDisplayModeFps = fps
                if (bestMode.modeId != currentMode.modeId) {
                    val attrs = window.attributes
                    attrs.preferredDisplayModeId = bestMode.modeId
                    window.attributes = attrs
                    android.util.Log.d(
                        "PlixFrameRate",
                        "Switched display mode to ${bestMode.physicalWidth}x${bestMode.physicalHeight}@${bestMode.refreshRate}Hz for ${fps}fps video"
                    )
                }
            } catch (e: Exception) {
                android.util.Log.w("PlixFrameRate", "Failed to apply display mode for ${fps}fps", e)
            }
        }
    }

    private fun resetDisplayMode() {
        lastAppliedDisplayModeFps = null
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        mainHandler.post {
            try {
                val attrs = window.attributes
                if (attrs.preferredDisplayModeId != 0) {
                    attrs.preferredDisplayModeId = 0
                    window.attributes = attrs
                    android.util.Log.d("PlixFrameRate", "Reset display mode to system default")
                }
            } catch (_: Exception) {}
        }
    }

    private fun scheduleStartupStallCheck() {
        if (startupStallRecoveryAttempted || startupStallCheckRunnable != null) return
        val player = exoPlayer ?: return
        if (player.currentPosition > 50L) return
        val check = Runnable {
            startupStallCheckRunnable = null
            val p = exoPlayer ?: return@Runnable
            if (startupStallRecoveryAttempted) return@Runnable
            if (p.playbackState == Player.STATE_READY && p.isPlaying && p.currentPosition <= 50L) {
                startupStallRecoveryAttempted = true
                android.util.Log.w(
                    "PlixPlayback",
                    "Startup stall detected at ${p.currentPosition}ms; nudging seek to 500ms"
                )
                p.seekTo(500L)
            }
        }
        startupStallCheckRunnable = check
        mainHandler.postDelayed(check, 3000L)
    }

    private fun cancelStartupStallCheck() {
        startupStallCheckRunnable?.let { mainHandler.removeCallbacks(it) }
        startupStallCheckRunnable = null
    }

    private fun stopPlayback() {
        cancelStartupStallCheck()
        stopPeriodicUpdates()
        lastReportedStreamFps = null
        lastFramePtsUs = -1L
        ptsFpsSamples.clear()
        resetDisplayMode()
        updatePipParams(false)
        selectedAudioIndex = null
        selectedAudioLanguage = null
        selectedAudioLabel = null
        exoPlayer?.let {
            it.stop()
            it.clearMediaItems()
            it.release()
        }
        exoPlayer = null
        subtitleView?.setCues(emptyList())
        isVideoZoomed = false
        aspectRatioFrameLayout?.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
        videoSurfaceView?.visibility = View.GONE
        aspectRatioFrameLayout?.visibility = View.GONE
    }

    private fun registerPipReceiver() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val receiver = object : BroadcastReceiver() {
                override fun onReceive(context: Context?, intent: Intent?) {
                    if (intent?.action == PIP_PLAY_PAUSE_ACTION) {
                        val player = exoPlayer ?: return
                        if (player.isPlaying) {
                            player.pause()
                        } else {
                            player.play()
                        }
                        updatePipParams(player.isPlaying)
                    }
                }
            }
            pipReceiver = receiver
            val filter = IntentFilter(PIP_PLAY_PAUSE_ACTION)
            ContextCompat.registerReceiver(this, receiver, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
        }
    }

    private fun unregisterPipReceiver() {
        pipReceiver?.let {
            try {
                unregisterReceiver(it)
            } catch (_: Exception) {}
            pipReceiver = null
        }
    }

    private fun calculateExactVideoRect(): Rect? {
        val targetView = aspectRatioFrameLayout ?: videoSurfaceView ?: return null
        if (targetView.visibility != View.VISIBLE) return null
        val viewRect = Rect()
        if (!targetView.getGlobalVisibleRect(viewRect) || viewRect.width() <= 0 || viewRect.height() <= 0) return null

        val ratio = lastKnownVideoRatio
        if (ratio <= 0f || ratio.isNaN()) return viewRect

        val viewWidth = viewRect.width().toFloat()
        val viewHeight = viewRect.height().toFloat()
        val viewRatio = viewWidth / viewHeight

        // If the view already closely matches the video ratio (within 1.5%), use its bounds directly
        if (Math.abs(viewRatio - ratio) / ratio < 0.015f) {
            return viewRect
        }

        return if (ratio > viewRatio) {
            // Video is wider than view: letterbox top/bottom
            val actualVideoHeight = (viewWidth / ratio).toInt()
            val verticalOffset = (viewRect.height() - actualVideoHeight) / 2
            Rect(viewRect.left, viewRect.top + verticalOffset, viewRect.right, viewRect.top + verticalOffset + actualVideoHeight)
        } else {
            // Video is taller than view: pillarbox left/right
            val actualVideoWidth = (viewHeight * ratio).toInt()
            val horizontalOffset = (viewRect.width() - actualVideoWidth) / 2
            Rect(viewRect.left + horizontalOffset, viewRect.top, viewRect.left + horizontalOffset + actualVideoWidth, viewRect.bottom)
        }
    }

    private fun calculatePipRational(): Rational {
        var ratio = lastKnownVideoRatio
        if (lastKnownVideoWidth > 0 && lastKnownVideoHeight > 0) {
            val calcRatio = (lastKnownVideoWidth.toFloat() / lastKnownVideoHeight.toFloat()).coerceIn(0.42f, 2.38f)
            val num = (calcRatio * 10000).toInt()
            val den = 10000
            return Rational(num, den)
        }
        if (ratio <= 0f || ratio.isNaN()) ratio = 16f / 9f
        val clampedRatio = ratio.coerceIn(0.42f, 2.38f)
        val num = (clampedRatio * 10000).toInt()
        val den = 10000
        return Rational(num, den)
    }

    private fun setupOrientationListener() {
        val isTv = packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_LEANBACK)
        if (isTv) return

        orientationListener = object : OrientationEventListener(this, SensorManager.SENSOR_DELAY_NORMAL) {
            override fun onOrientationChanged(degrees: Int) {
                if (degrees == ORIENTATION_UNKNOWN) return
                val isLandscape = (degrees in 60..120) || (degrees in 240..300)
                val isPortrait = (degrees in 0..30) || (degrees in 330..360) || (degrees in 150..210)

                if (isLandscape && lastPhysicalIsLandscape != true) {
                    lastPhysicalIsLandscape = true
                    mainHandler.post {
                        nativePlayerChannel?.invokeMethod("onDevicePhysicalOrientationChanged", mapOf("orientation" to "landscape"))
                    }
                } else if (isPortrait && lastPhysicalIsLandscape != false) {
                    lastPhysicalIsLandscape = false
                    mainHandler.post {
                        nativePlayerChannel?.invokeMethod("onDevicePhysicalOrientationChanged", mapOf("orientation" to "portrait"))
                    }
                }
            }
        }
        if (orientationListener?.canDetectOrientation() == true) {
            orientationListener?.enable()
        }
    }

    private fun updatePipParams(isPlaying: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                val isTv = packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_LEANBACK)
                if (isTv) return

                val intent = Intent(PIP_PLAY_PAUSE_ACTION).setPackage(packageName)
                val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                } else {
                    PendingIntent.FLAG_UPDATE_CURRENT
                }
                val pendingIntent = PendingIntent.getBroadcast(this, 101, intent, flags)

                val iconRes = if (isPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play
                val title = if (isPlaying) "Pause" else "Play"
                val action = RemoteAction(
                    Icon.createWithResource(this, iconRes),
                    title,
                    title,
                    pendingIntent
                )

                val builder = PictureInPictureParams.Builder()
                    .setAspectRatio(calculatePipRational())
                    .setActions(listOf(action))

                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    builder.setAutoEnterEnabled(isPlaying)
                }

                val inPip = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode
                if (!inPip) {
                    val rect = calculateExactVideoRect()
                    if (rect != null) {
                        builder.setSourceRectHint(rect)
                    }
                }

                setPictureInPictureParams(builder.build())
            } catch (e: Exception) {
                e.printStackTrace()
            }
        }
    }

    private fun enterPictureInPictureIfSupported(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                val isTv = packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_LEANBACK)
                if (isTv) return false

                val isPlaying = exoPlayer?.isPlaying == true
                val intent = Intent(PIP_PLAY_PAUSE_ACTION).setPackage(packageName)
                val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                } else {
                    PendingIntent.FLAG_UPDATE_CURRENT
                }
                val pendingIntent = PendingIntent.getBroadcast(this, 101, intent, flags)
                val iconRes = if (isPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play
                val title = if (isPlaying) "Pause" else "Play"
                val action = RemoteAction(
                    Icon.createWithResource(this, iconRes),
                    title,
                    title,
                    pendingIntent
                )

                val builder = PictureInPictureParams.Builder()
                    .setAspectRatio(calculatePipRational())
                    .setActions(listOf(action))

                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    builder.setAutoEnterEnabled(isPlaying)
                }

                val rect = calculateExactVideoRect()
                if (rect != null) {
                    builder.setSourceRectHint(rect)
                }

                return enterPictureInPictureMode(builder.build())
            } catch (e: Exception) {
                e.printStackTrace()
            }
        }
        return false
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val isTv = packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_LEANBACK)
            if (!isTv && isPlayerActive && exoPlayer?.isPlaying == true) {
                wasPlayingBeforePip = true
                enterPictureInPictureIfSupported()
            }
        }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        if (isInPictureInPictureMode) {
            val shouldResume = wasPlayingBeforePip || wasPlayingInPip || exoPlayer?.isPlaying == true
            wasPlayingInPip = shouldResume
            wasPlayingBeforePip = false
            isExpandingFromPip = false
            if (shouldResume && exoPlayer?.isPlaying == false && isPlayerActive) {
                exoPlayer?.play()
                nativePlayerChannel?.invokeMethod("onIsPlayingChanged", mapOf("isPlaying" to true))
            }
            aspectRatioFrameLayout?.let { layout ->
                isVideoZoomed = false
                layout.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
                val lp = FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    Gravity.CENTER
                )
                lp.topMargin = 0
                lp.leftMargin = 0
                layout.layoutParams = lp
                if (lastKnownVideoRatio > 0f) {
                    layout.setAspectRatio(lastKnownVideoRatio)
                }
                layout.requestLayout()
            }
            subtitleView?.setFractionalTextSize(0.035f)
        } else {
            subtitleView?.setUserDefaultTextSize()
            // When user taps 'X' (close) on the floating PiP window, activity is dismissed or not resumed
            if (isFinishing) {
                wasPlayingInPip = false
                wasPlayingBeforePip = false
                isExpandingFromPip = false
                exoPlayer?.pause()
                stopPlayback()
                nativePlayerChannel?.invokeMethod("onIsPlayingChanged", mapOf("isPlaying" to false))
            } else {
                isExpandingFromPip = true
                wasPlayingInPip = wasPlayingInPip || (exoPlayer?.isPlaying == true)
                mainHandler.postDelayed({
                    if (isExpandingFromPip && !isActivityResumed) {
                        isExpandingFromPip = false
                        wasPlayingInPip = false
                        exoPlayer?.pause()
                        nativePlayerChannel?.invokeMethod("onIsPlayingChanged", mapOf("isPlaying" to false))
                    }
                    isExpandingFromPip = false
                }, 400)
            }
        }
        mainHandler.post {
            nativePlayerChannel?.invokeMethod("onPipModeChanged", mapOf("isInPip" to isInPictureInPictureMode))
        }
    }

    override fun onResume() {
        super.onResume()
        isActivityResumed = true
        isScreenOff = false
        if (isExpandingFromPip || wasPlayingInPip) {
            isExpandingFromPip = false
            if (isPlayerActive && exoPlayer?.isPlaying == false) {
                exoPlayer?.play()
                nativePlayerChannel?.invokeMethod("onIsPlayingChanged", mapOf("isPlaying" to true))
            }
            wasPlayingInPip = false
            wasPlayingBeforePip = false
        }
    }

    override fun onPause() {
        super.onPause()
        isActivityResumed = false
        if (isExpandingFromPip) {
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode) {
            // Keep playback active while floating in PiP
            return
        }
        if (!isTv && isScreenOffPlaybackAllowed() && isPlayerActive && exoPlayer?.isPlaying == true && isScreenReallyOff) {
            // Keep playing audio in the background on mobile when screen is turned off
            return
        }
        if (exoPlayer?.isPlaying == true) {
            wasPlayingBeforePip = true
        }
        // In Android 12+ (API 31+), auto-enter PiP may briefly transition through onPause while playing
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && exoPlayer?.isPlaying == true) {
            mainHandler.postDelayed({
                val nowInPip = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode
                if (!nowInPip && !isExpandingFromPip && !isActivityResumed && isPlayerActive) {
                    exoPlayer?.pause()
                    nativePlayerChannel?.invokeMethod("onIsPlayingChanged", mapOf("isPlaying" to false))
                }
            }, 600)
            return
        }
        exoPlayer?.pause()
        nativePlayerChannel?.invokeMethod("onIsPlayingChanged", mapOf("isPlaying" to false))
    }

    override fun onStop() {
        super.onStop()
        isActivityResumed = false
        val inPip = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode
        if (inPip) {
            return
        }
        if (!isTv && isScreenOffPlaybackAllowed() && isPlayerActive && exoPlayer?.isPlaying == true && isScreenReallyOff) {
            // Keep playing audio in the background on mobile when screen is turned off
            return
        }
        if (exoPlayer?.isPlaying == true) {
            wasPlayingBeforePip = true
        }
        exoPlayer?.pause()
        wasPlayingInPip = false
        isExpandingFromPip = false
        nativePlayerChannel?.invokeMethod("onIsPlayingChanged", mapOf("isPlaying" to false))
        if (isFinishing) {
            wasPlayingBeforePip = false
            stopPlayback()
        }
    }

    private fun setupMediaSession() {
        try {
            mediaSession = MediaSession(this, "PlixMediaSession").apply {
                setFlags(MediaSession.FLAG_HANDLES_MEDIA_BUTTONS or MediaSession.FLAG_HANDLES_TRANSPORT_CONTROLS)

                val state = PlaybackState.Builder()
                    .setActions(
                        PlaybackState.ACTION_PLAY or
                        PlaybackState.ACTION_PAUSE or
                        PlaybackState.ACTION_PLAY_PAUSE or
                        PlaybackState.ACTION_FAST_FORWARD or
                        PlaybackState.ACTION_REWIND or
                        PlaybackState.ACTION_STOP
                    )
                    .setState(PlaybackState.STATE_PLAYING, PlaybackState.PLAYBACK_POSITION_UNKNOWN, 1.0f)
                    .build()
                setPlaybackState(state)

                setCallback(object : MediaSession.Callback() {
                    override fun onMediaButtonEvent(mediaButtonIntent: Intent): Boolean {
                        val keyEvent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            mediaButtonIntent.getParcelableExtra(Intent.EXTRA_KEY_EVENT, KeyEvent::class.java)
                        } else {
                            @Suppress("DEPRECATION")
                            mediaButtonIntent.getParcelableExtra(Intent.EXTRA_KEY_EVENT)
                        }
                        if (keyEvent != null && keyEvent.action == KeyEvent.ACTION_DOWN) {
                            return handleKeyCode(keyEvent.keyCode)
                        }
                        return super.onMediaButtonEvent(mediaButtonIntent)
                    }

                    override fun onPlay() {
                        sendAction("play")
                    }

                    override fun onPause() {
                        sendAction("pause")
                    }

                    override fun onFastForward() {
                        sendAction("fast_forward")
                    }

                    override fun onRewind() {
                        sendAction("rewind")
                    }

                    override fun onStop() {
                        sendAction("pause")
                    }
                })
                isActive = false
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    private fun updateMediaSessionActive(active: Boolean) {
        try {
            mediaSession?.let { session ->
                session.isActive = active
                val stateVal = if (active) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED
                val state = PlaybackState.Builder()
                    .setActions(
                        PlaybackState.ACTION_PLAY or
                        PlaybackState.ACTION_PAUSE or
                        PlaybackState.ACTION_PLAY_PAUSE or
                        PlaybackState.ACTION_FAST_FORWARD or
                        PlaybackState.ACTION_REWIND or
                        PlaybackState.ACTION_STOP
                    )
                    .setState(stateVal, PlaybackState.PLAYBACK_POSITION_UNKNOWN, 1.0f)
                    .build()
                session.setPlaybackState(state)
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    private fun handleKeyCode(keyCode: Int): Boolean {
        return when (keyCode) {
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
            KeyEvent.KEYCODE_HEADSETHOOK,
            KeyEvent.KEYCODE_BUTTON_START -> {
                sendAction("play_pause", keyCode)
                true
            }
            KeyEvent.KEYCODE_MEDIA_PLAY -> {
                sendAction("play", keyCode)
                true
            }
            KeyEvent.KEYCODE_MEDIA_PAUSE -> {
                sendAction("pause", keyCode)
                true
            }
            KeyEvent.KEYCODE_MEDIA_FAST_FORWARD,
            KeyEvent.KEYCODE_MEDIA_NEXT -> {
                sendAction("fast_forward", keyCode)
                true
            }
            KeyEvent.KEYCODE_MEDIA_REWIND,
            KeyEvent.KEYCODE_MEDIA_PREVIOUS -> {
                sendAction("rewind", keyCode)
                true
            }
            else -> false
        }
    }

    private fun sendAction(action: String, keyCode: Int = 0) {
        runOnUiThread {
            mediaKeysChannel?.invokeMethod("onMediaKey", mapOf("action" to action, "keyCode" to keyCode))
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.action == KeyEvent.ACTION_DOWN) {
            if (handleKeyCode(event.keyCode)) {
                if (isPlayerActive) return true
            }
        }
        return super.dispatchKeyEvent(event)
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (handleKeyCode(keyCode)) {
            if (isPlayerActive) return true
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onDestroy() {
        orientationListener?.disable()
        orientationListener = null
        unregisterPipReceiver()
        try {
            unregisterReceiver(screenStateReceiver)
        } catch (_: Exception) {}
        stopPlayback()
        mediaSession?.release()
        mediaSession = null
        super.onDestroy()
    }
}
