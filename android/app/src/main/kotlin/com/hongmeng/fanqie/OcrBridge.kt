package com.hongmeng.fanqie

import android.graphics.BitmapFactory
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * 离线 OCR 桥（juhe/ocr）：ML Kit 中文文本识别（模型随包打包，
 * 不依赖 Google Play 服务，鸿蒙容器可用）。供图形字幕转文字、
 * 验证码图片识别。模型与库体积约十余 MB，见报告。
 */
class OcrBridge {
    private val recognizer by lazy {
        TextRecognition.getClient(
            ChineseTextRecognizerOptions.Builder().build(),
        )
    }

    fun register(messenger: BinaryMessenger): MethodChannel {
        val channel = MethodChannel(messenger, "juhe/ocr")
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> result.success(mapOf("available" to true))
                "recognize" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    if (bytes == null || bytes.isEmpty()) {
                        result.error("invalid_argument", "缺少图片数据", null)
                        return@setMethodCallHandler
                    }
                    val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                    if (bitmap == null) {
                        result.error("decode_failed", "图片解码失败", null)
                        return@setMethodCallHandler
                    }
                    val image = InputImage.fromBitmap(bitmap, 0)
                    recognizer.process(image)
                        .addOnSuccessListener { text ->
                            val lines = text.textBlocks.flatMap { block ->
                                block.lines.map { line ->
                                    mapOf(
                                        "text" to line.text,
                                        "confidence" to
                                            (line.confidence?.toDouble() ?: -1.0),
                                    )
                                }
                            }
                            result.success(
                                mapOf("text" to text.text, "lines" to lines),
                            )
                        }
                        .addOnFailureListener { error ->
                            result.error(
                                "ocr_failed",
                                error.message ?: "OCR 识别失败",
                                null,
                            )
                        }
                }
                else -> result.notImplemented()
            }
        }
        return channel
    }
}
