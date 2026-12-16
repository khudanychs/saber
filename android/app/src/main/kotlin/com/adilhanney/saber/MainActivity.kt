package com.adilhanney.saber

import android.content.Intent.FLAG_ACTIVITY_NEW_TASK
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.os.Build
import android.os.Bundle
import android.view.InputDevice
import android.view.KeyEvent
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToInt

class MainActivity: FlutterActivity() {
    companion object {
        private const val STYLUS_CHANNEL = "com.adilhanney.saber/stylus_buttons"
        private const val IMAGE_CHANNEL = "com.adilhanney.saber/image_processing"
        // Xiaomi Focus Pen BT HID keyboard interface (measured via adb dumpsys input)
        private const val XIAOMI_FOCUS_PEN_VENDOR_ID = 0x0022
        private const val XIAOMI_FOCUS_PEN_PRODUCT_ID = 0x4d80
    }

    private var stylusChannel: MethodChannel? = null
    private var stylusButtonsEnabled: Boolean = true
    private var editorActive: Boolean = false
    private val imageExecutor = Executors.newFixedThreadPool(2)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        stylusChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            STYLUS_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "setConfig" -> {
                        stylusButtonsEnabled = call.argument<Boolean>("enabled") ?: true
                        editorActive = call.argument<Boolean>("editorActive") ?: false
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            IMAGE_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "processImage" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    val maxDimension = call.argument<Int>("maxDimension")
                    val jpegQuality = call.argument<Int>("jpegQuality")
                    if (bytes == null) {
                        result.error("INVALID_ARGS", "Missing bytes", null)
                        return@setMethodCallHandler
                    }
                    imageExecutor.execute {
                        try {
                            val processed = processImageNative(bytes, maxDimension, jpegQuality)
                            runOnUiThread {
                                result.success(processed)
                            }
                        } catch (e: Throwable) {
                            runOnUiThread {
                                result.error("IMAGE_ERROR", e.message, null)
                            }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        imageExecutor.shutdown()
        super.onDestroy()
    }

    /**
     * Hardware/native-accelerated decode, downscale (with automatic EXIF orientation
     * on API 28+), and JPEG/PNG re-encoding. Orders of magnitude faster than
     * pure-Dart image decoding on large camera photos.
     */
    private fun processImageNative(
        bytes: ByteArray,
        maxDimension: Int?,
        jpegQuality: Int?,
    ): Map<String, Any>? {
        var bitmap: Bitmap? = null
        try {
            bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val source = ImageDecoder.createSource(ByteBuffer.wrap(bytes))
                ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                    // Software allocator is required for Bitmap.compress().
                    decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                    val origW = info.size.width
                    val origH = info.size.height
                    if (maxDimension != null && maxDimension > 0) {
                        val longest = max(origW, origH)
                        if (longest > maxDimension) {
                            val scale = maxDimension.toDouble() / longest.toDouble()
                            decoder.setTargetSize(
                                max(1, (origW * scale).roundToInt()),
                                max(1, (origH * scale).roundToInt()),
                            )
                        }
                    }
                }
            } else {
                decodeLegacyBitmap(bytes, maxDimension)
            }

            if (bitmap == null) return null

            val outW = bitmap.width
            val outH = bitmap.height
            val out = ByteArrayOutputStream()
            val format = if (jpegQuality != null) {
                Bitmap.CompressFormat.JPEG
            } else {
                Bitmap.CompressFormat.PNG
            }
            val quality = jpegQuality?.coerceIn(1, 100) ?: 100
            if (!bitmap.compress(format, quality, out)) return null

            return mapOf(
                "bytes" to out.toByteArray(),
                "width" to outW,
                "height" to outH,
            )
        } finally {
            bitmap?.recycle()
        }
    }

    private fun decodeLegacyBitmap(bytes: ByteArray, maxDimension: Int?): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        val origW = bounds.outWidth
        val origH = bounds.outHeight
        if (origW <= 0 || origH <= 0) return null

        var sampleSize = 1
        if (maxDimension != null && maxDimension > 0) {
            val longest = max(origW, origH)
            while ((longest / (sampleSize * 2)) >= maxDimension) {
                sampleSize *= 2
            }
        }

        val decodeOpts = BitmapFactory.Options().apply { inSampleSize = sampleSize }
        val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, decodeOpts)
            ?: return null

        if (maxDimension != null && maxDimension > 0) {
            val longest = max(decoded.width, decoded.height)
            if (longest > maxDimension) {
                val scale = maxDimension.toDouble() / longest.toDouble()
                val targetW = max(1, (decoded.width * scale).roundToInt())
                val targetH = max(1, (decoded.height * scale).roundToInt())
                val scaled = Bitmap.createScaledBitmap(decoded, targetW, targetH, true)
                if (scaled !== decoded) decoded.recycle()
                return scaled
            }
        }
        return decoded
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        if (intent.getIntExtra("org.chromium.chrome.extra.TASK_ID", -1) == this.taskId) {
            this.finish()
            intent.addFlags(FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
        }
        super.onCreate(savedInstanceState)

        WindowCompat.setDecorFitsSystemWindows(window, false)

        val windowInsetsController = WindowCompat.getInsetsController(window, window.decorView)
        windowInsetsController.isAppearanceLightNavigationBars = true
    }

    /**
     * Intercepts Xiaomi Focus/Smart Pen side buttons at Activity level, ahead of
     * FlutterView focus handling. This guarantees:
     * 1. Physical keyboards (e.g. Xiaomi Keyboard 0x15d9:0x00a3) remain unaffected.
     * 2. No Flutter HardwareKeyboard focus loss after split-screen / app switching.
     */
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (stylusButtonsEnabled && editorActive && isXiaomiStylusDevice(event.device)) {
            val button = when (event.keyCode) {
                KeyEvent.KEYCODE_PAGE_DOWN -> "lower"
                KeyEvent.KEYCODE_PAGE_UP -> "upper"
                else -> null
            }
            if (button != null) {
                if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
                    stylusChannel?.invokeMethod("onStylusKey", mapOf("button" to button))
                }
                // Consume both DOWN and UP so the key never scrolls the page or triggers text input.
                return true
            }
        }
        return super.dispatchKeyEvent(event)
    }

    private fun isXiaomiStylusDevice(device: InputDevice?): Boolean {
        if (device == null) return false
        if (device.vendorId == XIAOMI_FOCUS_PEN_VENDOR_ID &&
            device.productId == XIAOMI_FOCUS_PEN_PRODUCT_ID
        ) {
            return true
        }
        val name = device.name?.lowercase() ?: ""
        return name.contains("focus pen") ||
            name.contains("smart pen") ||
            name.contains("xiaomi pen")
    }
}
