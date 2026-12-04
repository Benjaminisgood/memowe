package app.memowe.memowe

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.MediaDataSource
import android.media.MediaPlayer
import android.media.MediaMetadataRetriever
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException

class PlaceVoiceAudio(private val activity: Activity, messenger: BinaryMessenger) {
    companion object {
        const val PERMISSION_REQUEST = 4362
    }

    private val channel = MethodChannel(messenger, "memowe/place-voice")
    private val directory = File(activity.cacheDir, "memowe-place-voice")
    private val timer = Handler(Looper.getMainLooper())
    private val limit = Runnable { finishCapture() }
    private var owner: String? = null
    private var requestingPermission = false
    private var pendingStart: MethodChannel.Result? = null
    private var recorder: MediaRecorder? = null
    private var file: File? = null
    private var player: MediaPlayer? = null
    private var playback: MethodChannel.Result? = null

    init {
        directory.listFiles()?.forEach { it.delete() }
        channel.setMethodCallHandler(::handle)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        val caller = call.argument<String>("owner")
        if (caller.isNullOrEmpty()) {
            result.error("place_voice", "无法识别这段留声", null)
            return
        }
        if (call.method == "record" || call.method == "play") {
            reset()
            owner = caller
        } else if (owner != caller) {
            if (call.method == "finish") result.error("place_voice", "录音已结束，请重新录制", null)
            else result.success(null)
            return
        }
        when (call.method) {
            "record" -> {
                if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                    beginCapture(result)
                } else {
                    pendingStart = result
                    if (!requestingPermission) {
                        requestingPermission = true
                        activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), PERMISSION_REQUEST)
                    }
                }
            }
            "finish" -> {
                finishCapture()
                try {
                    val audio = file?.takeIf { it.length() in 1L..2_000_000L }?.readBytes()
                    if (audio == null) result.error("place_voice", "没有录到声音，请再试一次", null)
                    else result.success(audio)
                } catch (_: IOException) {
                    result.error("place_voice", "无法读取录音", null)
                } finally {
                    discardCapture()
                }
            }
            "cancel" -> { discardCapture(); result.success(null) }
            "play" -> play(call.argument<ByteArray>("audio"), result)
            "stop" -> { stopPlayer(); result.success(null) }
            "dispose" -> { reset(); result.success(null) }
            else -> result.notImplemented()
        }
    }

    fun onPermissionResult(granted: Boolean) {
        requestingPermission = false
        val result = pendingStart ?: return
        pendingStart = null
        if (granted) beginCapture(result)
        else result.error("place_voice", "需要麦克风权限，可以在系统设置中开启", null)
    }

    @Suppress("DEPRECATION")
    private fun beginCapture(result: MethodChannel.Result) {
        try {
            directory.mkdirs()
            val output = File.createTempFile("voice-", ".m4a", directory)
            file = output
            val item = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(activity) else MediaRecorder()
            recorder = item
            item.setOnErrorListener { failed, _, _ -> if (failed === recorder) discardCapture() }
            item.setAudioSource(MediaRecorder.AudioSource.MIC)
            item.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            item.setMaxDuration(60_000)
            item.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            item.setAudioChannels(1)
            item.setAudioSamplingRate(44100)
            item.setAudioEncodingBitRate(64000)
            item.setOutputFile(output.absolutePath)
            item.prepare()
            item.start()
            timer.postDelayed(limit, 60_000)
            result.success(null)
        } catch (_: Exception) {
            discardCapture()
            result.error("place_voice", "麦克风暂时无法录音，请重试", null)
        }
    }

    private fun finishCapture() {
        timer.removeCallbacks(limit)
        val item = recorder ?: return
        recorder = null
        item.setOnErrorListener(null)
        try {
            item.stop()
        } catch (_: RuntimeException) {
            // The native duration limit can finalize a valid file before stop().
            val metadata = MediaMetadataRetriever()
            val valid = try {
                metadata.setDataSource(file?.absolutePath)
                (metadata.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0) > 0
            } catch (_: Exception) {
                false
            } finally {
                metadata.release()
            }
            if (!valid) {
                file?.delete()
                file = null
            }
        } finally {
            item.release()
        }
    }

    private fun discardCapture() {
        val pending = pendingStart
        pendingStart = null
        pending?.error("place_voice", "录音已取消", null)
        finishCapture()
        file?.delete()
        file = null
    }

    private fun play(bytes: ByteArray?, result: MethodChannel.Result) {
        if (bytes == null || bytes.isEmpty() || bytes.size > 4 * 1024 * 1024) {
            result.error("place_voice", "语音文件无效", null)
            return
        }
        playback = result
        try {
            val item = MediaPlayer()
            player = item
            item.setAudioAttributes(AudioAttributes.Builder()
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .setUsage(AudioAttributes.USAGE_MEDIA).build())
            item.setDataSource(object : MediaDataSource() {
                override fun getSize() = bytes.size.toLong()
                override fun close() = Unit
                override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
                    if (size == 0) return 0
                    if (position < 0 || position >= bytes.size) return -1
                    val start = position.toInt()
                    val count = minOf(size, bytes.size - start)
                    bytes.copyInto(buffer, offset, start, start + count)
                    return count
                }
            })
            item.setOnPreparedListener { ready ->
                if (ready === player) {
                    try { ready.start() }
                    catch (_: IllegalStateException) { stopPlayer("无法播放这段留声") }
                }
            }
            item.setOnCompletionListener { finished -> if (finished === player) stopPlayer() }
            item.setOnErrorListener { failed, _, _ ->
                if (failed === player) stopPlayer("无法播放这段留声")
                true
            }
            item.prepareAsync()
        } catch (_: Exception) {
            stopPlayer("无法播放这段留声")
        }
    }

    private fun stopPlayer(failure: String? = null) {
        val item = player
        player = null
        item?.setOnPreparedListener(null)
        item?.setOnCompletionListener(null)
        item?.setOnErrorListener(null)
        item?.release()
        val pending = playback
        playback = null
        if (failure == null) pending?.success(null)
        else pending?.error("place_voice", failure, null)
    }

    fun reset() {
        discardCapture()
        stopPlayer()
        owner = null
    }

    fun close() {
        reset()
        channel.setMethodCallHandler(null)
    }
}
