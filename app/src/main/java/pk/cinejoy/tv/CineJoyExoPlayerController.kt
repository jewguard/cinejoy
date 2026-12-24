package pk.cinejoy.tv

import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.KeyEvent
import android.view.View
import android.widget.Button
import androidx.annotation.OptIn
import androidx.appcompat.app.AppCompatActivity
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionParameters
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.exoplayer.upstream.DefaultBandwidthMeter
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerControlView
import androidx.media3.ui.PlayerView
import androidx.media3.ui.SubtitleView
import okhttp3.Dns
import okhttp3.HttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.IOException
import java.net.URI
import java.net.UnknownHostException
import kotlin.math.min

class BlockedMediaException(message: String) : IOException(message)

class BlockedMediaHostException(message: String) : UnknownHostException(message)

@OptIn(UnstableApi::class)
class CineJoyExoPlayerController(
    private val activity: AppCompatActivity,
    private val playerView: PlayerView,
    private val fitToggleButton: Button?,
    private val derivedUserAgent: String,
    private val isInPipProvider: () -> Boolean,
    private val onStateChanged: (Boolean) -> Unit,
    private val on4kPlaybackChanged: (Boolean) -> Unit = {},
    private val onPlaybackClosed: (Long) -> Unit = {},
    private val onIsPlayingChangedCallback: (Boolean) -> Unit = {}
) : DefaultLifecycleObserver {

    companion object {
        private const val CONTROLLER_TIMEOUT_MS = 3000
        private const val SEEK_INCREMENT_MS = 10_000L
        private const val SLOW_BUFFER_NOTICE_MS = 4_000L
        private const val RECONNECTING_TEXT = "Reconnecting..."
        private const val PIP_TEXT_SIZE_FRACTION = 0.075f
        const val MAX_MEDIA_REDIRECTS = 5

        fun isNetworkError(errorCode: Int): Boolean = when (errorCode) {
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED,
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT,
            PlaybackException.ERROR_CODE_IO_UNSPECIFIED,
            PlaybackException.ERROR_CODE_TIMEOUT -> true
            else -> false
        }

        fun httpStatusOf(error: Throwable?): Int {
            var cause = error
            var depth = 0
            while (cause != null && depth < 8) {
                if (cause is HttpDataSource.InvalidResponseCodeException) return cause.responseCode
                cause = cause.cause
                depth++
            }
            return 0
        }

        fun isBlockedAddress(error: Throwable?): Boolean {
            var cause = error
            var depth = 0
            while (cause != null && depth < 8) {
                if (cause is BlockedMediaException || cause is BlockedMediaHostException) return true
                cause = cause.cause
                depth++
            }
            return false
        }

        fun isTemporaryFailure(errorCode: Int, cause: Throwable?): Boolean = when {
            isBlockedAddress(cause) -> false
            errorCode == PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS ->
                PlaybackRetryPolicy.isTemporaryHttpStatus(httpStatusOf(cause))
            else -> isNetworkError(errorCode)
        }

        fun createValidatingDns(baseDns: Dns = Dns.SYSTEM): Dns {
            return object : Dns {
                override fun lookup(hostname: String): List<java.net.InetAddress> {
                    val addresses = baseDns.lookup(hostname)
                    if (!AdBlockerFilter.isAllowedResolvedAddresses(addresses)) {
                        throw BlockedMediaHostException("Blocked disallowed media address for $hostname")
                    }
                    return addresses
                }
            }
        }

        fun buildMediaOkHttpClient(
            initialUrl: String,
            customHeaderKeys: Set<String> = emptySet(),
            baseClient: OkHttpClient = ResilientNetworkClient.okHttpClient,
            dns: Dns = createValidatingDns()
        ): OkHttpClient {
            val initialUri = try {
                URI(initialUrl)
            } catch (_: Throwable) {
                null
            }
            val initialPort = if (initialUri != null && initialUri.port > 0) initialUri.port else 443
            val lowerStripHeaders = (customHeaderKeys.map { it.lowercase() } + listOf("authorization", "cookie"))
                .filter { it != "range" && it != "accept" && it != "accept-language" }
                .toSet()

            fun isSameOrigin(target: HttpUrl): Boolean {
                return initialUri != null &&
                    target.scheme.equals(initialUri.scheme, ignoreCase = true) &&
                    target.host.equals(initialUri.host, ignoreCase = true) &&
                    target.port == initialPort
            }

            fun stripCrossOriginHeaders(req: Request, target: HttpUrl): Request {
                if (isSameOrigin(target)) {
                    return req
                }
                val builder = req.newBuilder()
                for (name in req.headers.names()) {
                    if (lowerStripHeaders.contains(name.lowercase())) {
                        builder.removeHeader(name)
                    }
                }
                return builder.build()
            }

            return baseClient.newBuilder()
                .dns(dns)
                .followRedirects(false)
                .followSslRedirects(false)
                .addInterceptor { chain ->
                    var currentReq = chain.request()
                    if (!AdBlockerFilter.isAllowedMediaUrl(currentReq.url.toString())) {
                        throw BlockedMediaException("Blocked media URL")
                    }
                    currentReq = stripCrossOriginHeaders(currentReq, currentReq.url)
                    var response = chain.proceed(currentReq)
                    var redirectCount = 0
                    while (response.code in listOf(301, 302, 303, 307, 308)) {
                        val location = response.header("Location")?.trim()
                        if (location.isNullOrEmpty()) {
                            return@addInterceptor response
                        }
                        redirectCount += 1
                        if (redirectCount > MAX_MEDIA_REDIRECTS) {
                            response.close()
                            throw BlockedMediaException("Too many media redirects")
                        }
                        val nextHttpUrl = currentReq.url.resolve(location)
                        if (nextHttpUrl == null || !AdBlockerFilter.isAllowedMediaUrl(nextHttpUrl.toString())) {
                            response.close()
                            throw BlockedMediaException("Blocked media redirect target")
                        }
                        val prevOriginSame = currentReq.url.scheme.equals(nextHttpUrl.scheme, ignoreCase = true) &&
                            currentReq.url.host.equals(nextHttpUrl.host, ignoreCase = true) &&
                            currentReq.url.port == nextHttpUrl.port
                        val shouldDropBody = response.code == 303 ||
                            ((response.code == 301 || response.code == 302) && currentReq.method == "POST")
                        response.close()
                        val nextBuilder = currentReq.newBuilder().url(nextHttpUrl)
                        if (shouldDropBody) {
                            nextBuilder.method("GET", null)
                        }
                        var rebuilt = nextBuilder.build()
                        if (!prevOriginSame) {
                            val crossBuilder = rebuilt.newBuilder()
                            for (name in rebuilt.headers.names()) {
                                if (lowerStripHeaders.contains(name.lowercase())) {
                                    crossBuilder.removeHeader(name)
                                }
                            }
                            rebuilt = crossBuilder.build()
                        }
                        currentReq = stripCrossOriginHeaders(rebuilt, nextHttpUrl)
                        response = chain.proceed(currentReq)
                    }
                    response
                }
                .addNetworkInterceptor { chain ->
                    val req = chain.request()
                    if (!AdBlockerFilter.isAllowedMediaUrl(req.url.toString())) {
                        throw BlockedMediaException("Blocked media URL")
                    }
                    chain.proceed(stripCrossOriginHeaders(req, req.url))
                }
                .build()
        }
    }

    private var exoPlayer: ExoPlayer? = null
    private var activeUrl: String? = null
    private var activeHeaders: Map<String, String> = emptyMap()
    private var savedPositionMs: Long = 0L
    private var resumeAfterForeground = false
    private var resumePlayWhenReady = true
    private var retryCount = 0
    private var lastFailurePositionMs = 0L
    private var currentFitMode: String = "contain"
    private var forceDisableTunneling = false
    private var hasReachedReady = false
    private var isPlaying4k = false
    private val bandwidthMeter: DefaultBandwidthMeter by lazy {
        DefaultBandwidthMeter.Builder(activity).build()
    }
    private val mainHandler = Handler(Looper.getMainLooper())
    private var pendingRetryRunnable: Runnable? = null
    private var savedTrackParameters: TrackSelectionParameters? = null
    private var waitingForNetwork = false
    private var reconnectNoteWanted = false
    private var inPip = false
    private val slowBufferNotice = Runnable {
        if (exoPlayer?.playbackState == Player.STATE_BUFFERING && hasReachedReady) {
            showReconnecting()
        }
    }

    init {
        playerView.controllerShowTimeoutMs = CONTROLLER_TIMEOUT_MS
        playerView.controllerAutoShow = true
        playerView.controllerHideOnTouch = true
        hideExoFullscreenButton()
        playerView.setControllerVisibilityListener(
            PlayerView.ControllerVisibilityListener { visibility ->
                if (isVisible() && !inPip) {
                    fitToggleButton?.visibility = visibility
                } else {
                    fitToggleButton?.visibility = View.GONE
                }
            }
        )
        fitToggleButton?.setOnClickListener {
            cycleFitMode()
            playerView.showController()
        }
        applyFitMode(currentFitMode)
    }

    private fun hideExoFullscreenButton() {
        try {
            playerView.setFullscreenButtonClickListener(null)
            playerView.findViewById<View?>(androidx.media3.ui.R.id.exo_fullscreen)?.visibility = View.GONE
        } catch (_: Throwable) {
        }
    }

    fun applyFitMode(mode: String?) {
        val normalized = when (mode?.lowercase()) {
            "cover" -> "cover"
            "fill" -> "fill"
            else -> "contain"
        }
        currentFitMode = normalized
        playerView.resizeMode = when {
            inPip -> AspectRatioFrameLayout.RESIZE_MODE_FIT
            normalized == "cover" -> AspectRatioFrameLayout.RESIZE_MODE_ZOOM
            normalized == "fill" -> AspectRatioFrameLayout.RESIZE_MODE_FILL
            else -> AspectRatioFrameLayout.RESIZE_MODE_FIT
        }
        fitToggleButton?.text = when (normalized) {
            "cover" -> "Fill"
            "fill" -> "Stretch"
            else -> "Fit"
        }
    }

    private fun cycleFitMode() {
        val next = when (currentFitMode) {
            "contain" -> "cover"
            "cover" -> "fill"
            else -> "contain"
        }
        applyFitMode(next)
    }

    private val playerListener = object : Player.Listener {
        override fun onPlaybackStateChanged(playbackState: Int) {
            if (playbackState == Player.STATE_READY) {
                hasReachedReady = true
                clearReconnecting()
            } else if (playbackState == Player.STATE_BUFFERING) {
                mainHandler.removeCallbacks(slowBufferNotice)
                mainHandler.postDelayed(slowBufferNotice, SLOW_BUFFER_NOTICE_MS)
            } else if (playbackState == Player.STATE_ENDED) {
                closePlayer()
            }
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            onIsPlayingChangedCallback(isPlaying)
        }

        override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
            onIsPlayingChangedCallback(isPlaying())
        }

        override fun onVideoSizeChanged(videoSize: VideoSize) {
            onIsPlayingChangedCallback(isPlaying())
            val now4k = videoSize.width >= 3840 || videoSize.height >= 2160
            if (now4k != isPlaying4k) {
                isPlaying4k = now4k
                on4kPlaybackChanged(now4k)
            }
        }

        override fun onPlayerError(error: PlaybackException) {
            if ((error.errorCode == PlaybackException.ERROR_CODE_DECODER_INIT_FAILED ||
                    error.errorCode == PlaybackException.ERROR_CODE_AUDIO_TRACK_INIT_FAILED) &&
                !forceDisableTunneling &&
                BuildConfig.IS_TV_PLATFORM
            ) {
                val url = activeUrl
                if (!url.isNullOrBlank()) {
                    forceDisableTunneling = true
                    if (hasReachedReady) {
                        savedPositionMs = exoPlayer?.currentPosition?.coerceAtLeast(0L) ?: savedPositionMs
                    }
                    resumePlayWhenReady = PlaybackRetryPolicy.playWhenReadyForRetry(exoPlayer?.playWhenReady, resumePlayWhenReady)
                    prepareAndPlay(url, activeHeaders, savedPositionMs)
                    return
                }
            }
            if (error.errorCode == PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW && exoPlayer != null) {
                exoPlayer?.seekToDefaultPosition()
                exoPlayer?.prepare()
                return
            }
            val temporary = isTemporaryFailure(error.errorCode, error.cause)
            if (!temporary && (isBlockedAddress(error.cause) || error.errorCode == PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS)) {
                notifyFatalPlaybackError()
                closePlayer()
                return
            }
            when (error.errorCode) {
                PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND,
                PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED,
                PlaybackException.ERROR_CODE_PARSING_MANIFEST_UNSUPPORTED,
                PlaybackException.ERROR_CODE_DECODER_INIT_FAILED,
                PlaybackException.ERROR_CODE_AUDIO_TRACK_INIT_FAILED -> {
                    notifyFatalPlaybackError()
                    closePlayer()
                    return
                }
            }
            val url = activeUrl ?: run {
                notifyFatalPlaybackError()
                closePlayer()
                return
            }
            if (hasReachedReady) {
                savedPositionMs = exoPlayer?.currentPosition?.coerceAtLeast(0L) ?: savedPositionMs
            }
            retryCount = PlaybackRetryPolicy.retryCountAfterFailure(retryCount, savedPositionMs, lastFailurePositionMs)
            lastFailurePositionMs = savedPositionMs
            val delayMs = PlaybackRetryPolicy.delayMs(temporary, retryCount)
            if (delayMs < 0L) {
                notifyFatalPlaybackError()
                closePlayer()
                return
            }
            retryCount++
            cancelPendingRetry()
            if (temporary) {
                waitingForNetwork = true
                showReconnecting()
            }
            val retryTask = Runnable {
                pendingRetryRunnable = null
                val current = exoPlayer
                if (activeUrl != url || activity.isDestroyed || activity.isFinishing) {
                    return@Runnable
                }
                if (temporary && current != null) {
                    current.prepare()
                } else {
                    if (hasReachedReady && current != null) {
                        savedPositionMs = current.currentPosition.coerceAtLeast(0L)
                    }
                    resumePlayWhenReady = PlaybackRetryPolicy.playWhenReadyForRetry(exoPlayer?.playWhenReady, resumePlayWhenReady)
                    prepareAndPlay(url, activeHeaders, savedPositionMs)
                }
            }
            pendingRetryRunnable = retryTask
            mainHandler.postDelayed(retryTask, delayMs)
        }
    }

    fun isVisible(): Boolean = playerView.visibility == View.VISIBLE

    fun isControllerVisible(): Boolean = playerView.isControllerFullyVisible

    fun isPlaying(): Boolean {
        val player = exoPlayer ?: return false
        return player.isPlaying ||
            (hasReachedReady && player.playWhenReady && player.playbackState == Player.STATE_BUFFERING)
    }

    fun videoSize(): IntArray {
        val size = exoPlayer?.videoSize ?: return intArrayOf(0, 0)
        return intArrayOf((size.width * size.pixelWidthHeightRatio).toInt(), size.height)
    }

    fun togglePlayPause() {
        val player = exoPlayer ?: return
        if (PlaybackRetryPolicy.shouldPause(player.playWhenReady, player.playbackState == Player.STATE_ENDED)) {
            player.pause()
        } else {
            player.play()
            retryNow()
        }
    }

    fun onNetworkReturned() {
        if (waitingForNetwork) {
            retryNow()
        }
    }

    private fun retryNow() {
        val task = pendingRetryRunnable ?: return
        mainHandler.removeCallbacks(task)
        task.run()
    }

    private fun showReconnecting() {
        reconnectNoteWanted = true
        if (isVisible()) {
            playerView.setKeepContentOnPlayerReset(true)
            playerView.setCustomErrorMessage(if (inPip) null else RECONNECTING_TEXT)
        }
    }

    private fun clearReconnecting() {
        waitingForNetwork = false
        reconnectNoteWanted = false
        mainHandler.removeCallbacks(slowBufferNotice)
        playerView.setCustomErrorMessage(null)
        playerView.setKeepContentOnPlayerReset(false)
    }

    fun seekByMs(deltaMs: Long) {
        val player = exoPlayer ?: return
        val duration = player.duration
        val rawTarget = (player.currentPosition + deltaMs).coerceAtLeast(0L)
        val target = if (duration > 0L) min(rawTarget, duration) else rawTarget
        player.seekTo(target)
    }

    fun setPictureInPicture(active: Boolean) {
        if (inPip == active) {
            return
        }
        inPip = active
        if (active) {
            playerView.findViewById<PlayerControlView?>(androidx.media3.ui.R.id.exo_controller)?.hideImmediately()
        }
        playerView.useController = !active
        fitToggleButton?.visibility = View.GONE
        applyFitMode(currentFitMode)
        playerView.subtitleView?.setFractionalTextSize(
            if (active) PIP_TEXT_SIZE_FRACTION else SubtitleView.DEFAULT_TEXT_SIZE_FRACTION
        )
        if (reconnectNoteWanted) {
            showReconnecting()
        }
        if (!active && isVisible()) {
            playerView.showController()
        }
    }

    fun openStream(url: String, headers: Map<String, String>, startPositionMs: Long = 0L) {
        if (!AdBlockerFilter.isAllowedMediaUrl(url)) {
            return
        }
        val safeHeaders = AdBlockerFilter.sanitizeMediaHeaders(headers)
        cancelPendingRetry()
        clearReconnecting()
        releasePlayerInstance()
        savedTrackParameters = null
        activeUrl = url
        activeHeaders = safeHeaders
        savedPositionMs = startPositionMs.coerceAtLeast(0L)
        retryCount = 0
        forceDisableTunneling = false
        hasReachedReady = false
        resumeAfterForeground = true
        resumePlayWhenReady = true
        applyFitMode(currentFitMode)
        hideExoFullscreenButton()
        playerView.visibility = View.VISIBLE
        fitToggleButton?.visibility = if (inPip) View.GONE else View.VISIBLE
        playerView.requestFocus()
        playerView.showController()
        prepareAndPlay(url, safeHeaders, savedPositionMs)
        onStateChanged(true)
    }

    fun closePlayer() {
        cancelPendingRetry()
        clearReconnecting()
        val finalPosMs = (if (hasReachedReady) exoPlayer?.currentPosition else savedPositionMs)
            ?.coerceAtLeast(0L) ?: savedPositionMs
        val wasActive = activeUrl != null || isVisible()
        activeUrl = null
        activeHeaders = emptyMap()
        savedPositionMs = 0L
        retryCount = 0
        forceDisableTunneling = false
        hasReachedReady = false
        resumeAfterForeground = false
        resumePlayWhenReady = true
        releasePlayerInstance()
        savedTrackParameters = null
        playerView.visibility = View.GONE
        fitToggleButton?.visibility = View.GONE
        if (isPlaying4k) {
            isPlaying4k = false
            on4kPlaybackChanged(false)
        }
        onStateChanged(false)
        if (wasActive && finalPosMs > 0L) {
            onPlaybackClosed(finalPosMs)
        }
    }

    private fun notifyFatalPlaybackError() {
        if (!activity.isDestroyed && !activity.isFinishing) {
            android.widget.Toast.makeText(
                activity,
                "Playback error. Returning to web player.",
                android.widget.Toast.LENGTH_LONG
            ).show()
        }
    }

    fun releaseForBackground(evenInPip: Boolean = false) {
        if (!evenInPip && isInPipProvider()) {
            return
        }
        cancelPendingRetry()
        clearReconnecting()
        val player = exoPlayer
        if (player != null) {
            if (hasReachedReady) {
                savedPositionMs = player.currentPosition.coerceAtLeast(0L)
            }
            resumeAfterForeground = activeUrl != null
            resumePlayWhenReady = player.playWhenReady
            releasePlayerInstance()
        }
    }

    override fun onStart(owner: LifecycleOwner) {
        val url = activeUrl
        if (resumeAfterForeground && !url.isNullOrBlank() && exoPlayer == null) {
            playerView.visibility = View.VISIBLE
            prepareAndPlay(url, activeHeaders, savedPositionMs)
            onStateChanged(true)
        }
    }

    override fun onStop(owner: LifecycleOwner) {
        releaseForBackground()
    }

    override fun onDestroy(owner: LifecycleOwner) {
        closePlayer()
    }

    fun handleKeyEvent(keyCode: Int): Boolean {
        if (!isVisible()) {
            return false
        }
        val player = exoPlayer
        when (keyCode) {
            KeyEvent.KEYCODE_BACK -> {
                if (playerView.isControllerFullyVisible) {
                    playerView.hideController()
                } else {
                    closePlayer()
                }
                return true
            }
            KeyEvent.KEYCODE_DPAD_CENTER,
            KeyEvent.KEYCODE_ENTER,
            KeyEvent.KEYCODE_NUMPAD_ENTER,
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE -> {
                togglePlayPause()
                playerView.showController()
                return true
            }
            KeyEvent.KEYCODE_MEDIA_PLAY -> {
                player?.play()
                retryNow()
                playerView.showController()
                return true
            }
            KeyEvent.KEYCODE_MEDIA_PAUSE -> {
                player?.pause()
                playerView.showController()
                return true
            }
            KeyEvent.KEYCODE_DPAD_LEFT,
            KeyEvent.KEYCODE_MEDIA_REWIND -> {
                if (player != null) {
                    val target = (player.currentPosition - SEEK_INCREMENT_MS).coerceAtLeast(0L)
                    player.seekTo(target)
                }
                playerView.showController()
                return true
            }
            KeyEvent.KEYCODE_DPAD_RIGHT,
            KeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> {
                if (player != null) {
                    val duration = player.duration
                    val rawTarget = player.currentPosition + SEEK_INCREMENT_MS
                    val target = if (duration > 0L) min(rawTarget, duration) else rawTarget
                    player.seekTo(target)
                }
                playerView.showController()
                return true
            }
            KeyEvent.KEYCODE_DPAD_UP -> {
                cycleFitMode()
                playerView.showController()
                return true
            }
            KeyEvent.KEYCODE_DPAD_DOWN -> {
                playerView.showController()
                return true
            }
            else -> return false
        }
    }

    private fun prepareAndPlay(url: String, headers: Map<String, String>, positionMs: Long) {
        releasePlayerInstance()
        hasReachedReady = false

        val isTv = BuildConfig.IS_TV_PLATFORM
        val renderersFactory = DefaultRenderersFactory(activity)
            .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_OFF)
            .setEnableDecoderFallback(true)

        val trackSelector = DefaultTrackSelector(activity).apply {
            if (isTv && !forceDisableTunneling && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                setParameters(buildUponParameters().setTunnelingEnabled(true))
            }
        }
        val loadControl = DefaultLoadControl.Builder()
            .setBufferDurationsMs(
                15_000,
                if (isTv) 50_000 else 60_000,
                500,
                1_000
            )
            .setTargetBufferBytes(if (isTv) 48 * 1024 * 1024 else 64 * 1024 * 1024)
            .setBackBuffer(15_000, false)
            .setPrioritizeTimeOverSizeThresholds(true)
            .build()

        val safeHeaders = AdBlockerFilter.sanitizeMediaHeaders(headers)
        val mediaClient = buildMediaOkHttpClient(
            initialUrl = url,
            customHeaderKeys = safeHeaders.keys
        )
        val httpFactory = OkHttpDataSource.Factory(mediaClient)
            .setUserAgent(derivedUserAgent)
        if (safeHeaders.isNotEmpty()) {
            httpFactory.setDefaultRequestProperties(safeHeaders)
        }

        val mediaSourceFactory = DefaultMediaSourceFactory(httpFactory)
            .setLoadErrorHandlingPolicy(ResilientNetworkClient.ResilientLoadErrorPolicy())

        val audioAttributes = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
            .build()

        val player = ExoPlayer.Builder(activity, renderersFactory)
            .setTrackSelector(trackSelector)
            .setBandwidthMeter(bandwidthMeter)
            .setLoadControl(loadControl)
            .setMediaSourceFactory(mediaSourceFactory)
            .setAudioAttributes(audioAttributes, true)
            .setHandleAudioBecomingNoisy(true)
            .build()

        val savedTracks = savedTrackParameters
        if (savedTracks is DefaultTrackSelector.Parameters) {
            trackSelector.setParameters(
                savedTracks.buildUpon().setTunnelingEnabled(isTv && !forceDisableTunneling && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M)
            )
        } else if (savedTracks != null) {
            player.trackSelectionParameters = savedTracks
        }

        exoPlayer = player
        player.addListener(playerListener)
        playerView.player = player
        playerView.controllerShowTimeoutMs = CONTROLLER_TIMEOUT_MS
        hideExoFullscreenButton()
        applyFitMode(currentFitMode)
        playerView.showController()

        val mediaItem = MediaItem.fromUri(url)
        player.setMediaItem(mediaItem, positionMs.coerceAtLeast(0L))
        player.prepare()
        player.playWhenReady = resumePlayWhenReady
        resumePlayWhenReady = true
    }

    private fun releasePlayerInstance() {
        val player = exoPlayer ?: return
        exoPlayer = null
        if (activeUrl != null) {
            savedTrackParameters = try {
                player.trackSelectionParameters
            } catch (_: Throwable) {
                savedTrackParameters
            }
        }
        player.removeListener(playerListener)
        try {
            player.playWhenReady = false
            player.stop()
            player.clearMediaItems()
        } catch (_: Throwable) {
        }
        playerView.player = null
        try {
            player.release()
        } catch (_: Throwable) {
        }
    }

    private fun cancelPendingRetry() {
        pendingRetryRunnable?.let { mainHandler.removeCallbacks(it) }
        pendingRetryRunnable = null
    }
}
