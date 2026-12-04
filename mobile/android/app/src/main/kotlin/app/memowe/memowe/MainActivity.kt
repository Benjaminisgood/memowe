package app.memowe.memowe

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Rect
import android.graphics.pdf.PdfDocument
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {
    private var placeVoice: PlaceVoiceAudio? = null
    private val pdfThread = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        placeVoice = PlaceVoiceAudio(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "memowe/private-preview")
            .setMethodCallHandler { call, result ->
                if (call.method != "pdfPage" && call.method != "buildPdf") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                pdfThread.execute {
                    try {
                        val payload: Any = if (call.method == "pdfPage") {
                            val file = File(requireNotNull(call.argument<String>("path")))
                            ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { descriptor ->
                                PdfRenderer(descriptor).use { pdf ->
                                    pdf.openPage(call.argument<Int>("index") ?: 0).use { page ->
                                        val factor = 1600.0 / max(page.width, page.height)
                                        val bmp = Bitmap.createBitmap(max(1, (page.width * factor).roundToInt()),
                                            max(1, (page.height * factor).roundToInt()), Bitmap.Config.ARGB_8888)
                                        try {
                                            bmp.eraseColor(Color.WHITE)
                                            page.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                                            val bytes = ByteArrayOutputStream()
                                            bmp.compress(Bitmap.CompressFormat.PNG, 100, bytes)
                                            mapOf("pages" to pdf.pageCount, "bytes" to bytes.toByteArray())
                                        } finally { bmp.recycle() }
                                    }
                                }
                            }
                        } else {
                            val frames = requireNotNull(call.argument<List<ByteArray>>("frames"))
                            require(frames.size in 1..8)
                            val pdf = PdfDocument()
                            try {
                                frames.forEachIndexed { index, bytes ->
                                    val image = requireNotNull(BitmapFactory.decodeByteArray(bytes, 0, bytes.size))
                                    try {
                                        val w = max(1, image.width / 2)
                                        val h = max(1, image.height / 2)
                                        val page = pdf.startPage(PdfDocument.PageInfo.Builder(w, h, index + 1).create())
                                        page.canvas.drawBitmap(image, null, Rect(0, 0, w, h), null)
                                        pdf.finishPage(page)
                                    } finally { image.recycle() }
                                }
                                ByteArrayOutputStream().use { bytes -> pdf.writeTo(bytes); bytes.toByteArray() }
                            } finally { pdf.close() }
                        }
                        runOnUiThread { result.success(payload) }
                    } catch (error: Exception) {
                        runOnUiThread { result.error("pdf_error", "无法处理此 PDF", null) }
                    }
                }
            }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == PlaceVoiceAudio.PERMISSION_REQUEST) {
            placeVoice?.onPermissionResult(grantResults.firstOrNull() == android.content.pm.PackageManager.PERMISSION_GRANTED)
        }
    }

    override fun onStop() {
        placeVoice?.reset()
        super.onStop()
    }

    override fun onDestroy() {
        placeVoice?.close()
        pdfThread.shutdown()
        super.onDestroy()
    }
}
