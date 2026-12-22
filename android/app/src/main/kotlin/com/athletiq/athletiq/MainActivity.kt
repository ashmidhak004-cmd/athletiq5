package com.athletiq.athletiq

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Matrix
import android.media.ExifInterface
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.google.mediapipe.framework.image.BitmapImageBuilder
import com.google.mediapipe.tasks.core.BaseOptions
import com.google.mediapipe.tasks.core.Delegate
import com.google.mediapipe.tasks.vision.core.RunningMode
import com.google.mediapipe.tasks.vision.poselandmarker.PoseLandmarker
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.util.concurrent.Executors
import kotlin.math.max

class MainActivity : FlutterActivity() {
    companion object {
        private const val TAG = "AthletiQPose"
        private const val CHANNEL = "com.athletiq.athletiq/pose_landmarker"
        private const val MODEL_ASSET = "pose_landmarker_lite.task"

        private val BLAZEPOSE_LANDMARK_NAMES = arrayOf(
            "nose",
            "left_eye_inner",
            "left_eye",
            "left_eye_outer",
            "right_eye_inner",
            "right_eye",
            "right_eye_outer",
            "left_ear",
            "right_ear",
            "mouth_left",
            "mouth_right",
            "left_shoulder",
            "right_shoulder",
            "left_elbow",
            "right_elbow",
            "left_wrist",
            "right_wrist",
            "left_pinky",
            "right_pinky",
            "left_index",
            "right_index",
            "left_thumb",
            "right_thumb",
            "left_hip",
            "right_hip",
            "left_knee",
            "right_knee",
            "left_ankle",
            "right_ankle",
            "left_heel",
            "right_heel",
            "left_foot_index",
            "right_foot_index",
        )
    }

    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val landmarkerLock = Any()

    @Volatile
    private var poseLandmarker: PoseLandmarker? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "detectFrame" -> handleDetectFrame(call, result)
                    "detectJpeg" -> handleDetectJpeg(call, result)
                    "warmup" -> handleWarmup(result)
                    "close" -> {
                        closeLandmarkerAsync()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun getOrCreateLandmarker(): PoseLandmarker {
        synchronized(landmarkerLock) {
            poseLandmarker?.let { return it }
            val baseOptions = BaseOptions.builder()
                .setDelegate(Delegate.CPU)
                .setModelAssetPath(MODEL_ASSET)
                .build()
            val options = PoseLandmarker.PoseLandmarkerOptions.builder()
                .setBaseOptions(baseOptions)
                .setRunningMode(RunningMode.IMAGE)
                .setNumPoses(1)
                .setMinPoseDetectionConfidence(0.5f)
                .setMinPosePresenceConfidence(0.5f)
                .setMinTrackingConfidence(0.5f)
                .build()
            val created = PoseLandmarker.createFromOptions(applicationContext, options)
            poseLandmarker = created
            Log.i(TAG, "MediaPipe PoseLandmarker initialized with $MODEL_ASSET")
            return created
        }
    }

    private fun handleWarmup(result: MethodChannel.Result) {
        executor.execute {
            try {
                getOrCreateLandmarker()
                mainHandler.post { result.success(mapOf("ready" to true)) }
            } catch (exc: Throwable) {
                Log.e(TAG, "PoseLandmarker warmup failed", exc)
                mainHandler.post {
                    result.error(
                        "POSE_INIT_FAILED",
                        exc.message ?: "Unable to initialize MediaPipe PoseLandmarker.",
                        null,
                    )
                }
            }
        }
    }

    private fun handleDetectFrame(call: MethodCall, result: MethodChannel.Result) {
        val yBytes = call.argument<ByteArray>("y")
        val uBytes = call.argument<ByteArray>("u")
        val vBytes = call.argument<ByteArray>("v")
        val width = call.argument<Int>("width") ?: 0
        val height = call.argument<Int>("height") ?: 0
        val yRowStride = call.argument<Int>("yRowStride") ?: width
        val uvRowStride = call.argument<Int>("uvRowStride") ?: (width / 2)
        val uvPixelStride = call.argument<Int>("uvPixelStride") ?: 1
        val rotation = call.argument<Int>("rotationDegrees") ?: 0

        if (yBytes == null || uBytes == null || vBytes == null || width < 4 || height < 4) {
            result.error("INVALID_FRAME", "Camera YUV420 frame data is missing or invalid.", null)
            return
        }

        executor.execute {
            try {
                val (bmp, quality) = yuv420ToBitmapAndQuality(
                    yBytes = yBytes,
                    uBytes = uBytes,
                    vBytes = vBytes,
                    srcW = width,
                    srcH = height,
                    yRowStride = yRowStride,
                    uvRowStride = uvRowStride,
                    uvPixelStride = uvPixelStride,
                    rotationDegrees = rotation,
                )
                val payload = runDetection(bmp, quality)
                mainHandler.post { result.success(payload) }
            } catch (exc: Throwable) {
                Log.e(TAG, "Frame pose detection failed", exc)
                mainHandler.post {
                    result.error(
                        "POSE_DETECT_FAILED",
                        exc.message ?: "MediaPipe pose detection failed.",
                        null,
                    )
                }
            }
        }
    }

    private fun handleDetectJpeg(call: MethodCall, result: MethodChannel.Result) {
        val jpegBytes = call.argument<ByteArray>("bytes")
        if (jpegBytes == null || jpegBytes.isEmpty()) {
            result.error("INVALID_JPEG", "Captured JPEG bytes are empty.", null)
            return
        }
        executor.execute {
            try {
                val opts = BitmapFactory.Options().apply { inSampleSize = 2 }
                val decoded = BitmapFactory.decodeByteArray(jpegBytes, 0, jpegBytes.size, opts)
                    ?: throw IllegalArgumentException("Could not decode JPEG image.")
                val exifRotation = readExifRotationDegrees(jpegBytes)
                val upright = rotateBitmapIfNeeded(decoded, exifRotation)
                val quality = computeBitmapQuality(upright)
                val payload = runDetection(upright, quality)
                mainHandler.post { result.success(payload) }
            } catch (exc: Throwable) {
                Log.e(TAG, "JPEG pose detection failed", exc)
                mainHandler.post {
                    result.error(
                        "POSE_DETECT_FAILED",
                        exc.message ?: "MediaPipe JPEG pose detection failed.",
                        null,
                    )
                }
            }
        }
    }

    private fun runDetection(
        bitmap: Bitmap,
        frameQuality: Map<String, Any>,
    ): Map<String, Any> {
        val landmarker = getOrCreateLandmarker()
        val mpImage = BitmapImageBuilder(bitmap).build()
        val detection = try {
            landmarker.detect(mpImage)
        } finally {
            mpImage.close()
        }

        val poses = detection.landmarks()
        if (poses.isEmpty()) {
            return mapOf(
                "detector" to "mediapipe_android_blazepose",
                "message" to "No athlete detected.",
                "landmark_count" to 0,
                "landmarks" to emptyMap<String, Any>(),
                "frame_quality" to frameQuality,
                "image_width" to bitmap.width,
                "image_height" to bitmap.height,
            )
        }

        val firstPose = poses[0]
        val landmarksMap = LinkedHashMap<String, Map<String, Double>>(BLAZEPOSE_LANDMARK_NAMES.size)
        val count = minOf(firstPose.size, BLAZEPOSE_LANDMARK_NAMES.size)
        for (idx in 0 until count) {
            val lm = firstPose[idx]
            val vis = if (lm.visibility().isPresent) lm.visibility().get().toDouble() else 1.0
            landmarksMap[BLAZEPOSE_LANDMARK_NAMES[idx]] = mapOf(
                "x" to round4(lm.x().toDouble()),
                "y" to round4(lm.y().toDouble()),
                "z" to round4(lm.z().toDouble()),
                "visibility" to round4(vis),
            )
        }

        return mapOf(
            "detector" to "mediapipe_android_blazepose",
            "message" to "ok",
            "landmark_count" to landmarksMap.size,
            "landmarks" to landmarksMap,
            "frame_quality" to frameQuality,
            "image_width" to bitmap.width,
            "image_height" to bitmap.height,
        )
    }

    private fun yuv420ToBitmapAndQuality(
        yBytes: ByteArray,
        uBytes: ByteArray,
        vBytes: ByteArray,
        srcW: Int,
        srcH: Int,
        yRowStride: Int,
        uvRowStride: Int,
        uvPixelStride: Int,
        rotationDegrees: Int,
    ): Pair<Bitmap, Map<String, Any>> {
        // Downsample so the longest side is ~320px for responsive real-time CPU BlazePose.
        val step = max(1, (max(srcW, srcH) + 319) / 320)
        val dw = srcW / step
        val dh = srcH / step
        val normalizedRot = ((rotationDegrees % 360) + 360) % 360
        val swap = normalizedRot == 90 || normalizedRot == 270
        val outW = if (swap) dh else dw
        val outH = if (swap) dw else dh

        val pixels = IntArray(outW * outH)
        val luma = IntArray(outW * outH)
        var sumLuma = 0L

        for (sy in 0 until dh) {
            val iy = sy * step
            val yRow = iy * yRowStride
            val uvRow = (iy shr 1) * uvRowStride
            for (sx in 0 until dw) {
                val ix = sx * step
                val yIdx = yRow + ix
                val uvIdx = uvRow + (ix shr 1) * uvPixelStride
                if (yIdx >= yBytes.size || uvIdx >= uBytes.size || uvIdx >= vBytes.size) {
                    continue
                }
                val y = yBytes[yIdx].toInt() and 0xFF
                val u = (uBytes[uvIdx].toInt() and 0xFF) - 128
                val v = (vBytes[uvIdx].toInt() and 0xFF) - 128
                val r = (y + ((359 * v) shr 8)).coerceIn(0, 255)
                val g = (y - ((88 * u + 183 * v) shr 8)).coerceIn(0, 255)
                val b = (y + ((454 * u) shr 8)).coerceIn(0, 255)

                val ox: Int
                val oy: Int
                when (normalizedRot) {
                    90 -> {
                        ox = dh - 1 - sy
                        oy = sx
                    }
                    270 -> {
                        ox = sy
                        oy = dw - 1 - sx
                    }
                    180 -> {
                        ox = dw - 1 - sx
                        oy = dh - 1 - sy
                    }
                    else -> {
                        ox = sx
                        oy = sy
                    }
                }
                val dstIdx = oy * outW + ox
                pixels[dstIdx] = Color.rgb(r, g, b)
                luma[dstIdx] = y
                sumLuma += y.toLong()
            }
        }

        val bitmap = Bitmap.createBitmap(pixels, outW, outH, Bitmap.Config.ARGB_8888)
        val quality = computeQualityFromLuma(luma, outW, outH, sumLuma)
        return Pair(bitmap, quality)
    }

    private fun computeBitmapQuality(bitmap: Bitmap): Map<String, Any> {
        val w = bitmap.width
        val h = bitmap.height
        val step = max(1, max(w, h) / 160)
        val sw = w / step
        val sh = h / step
        val luma = IntArray(sw * sh)
        var sum = 0L
        for (y in 0 until sh) {
            for (x in 0 until sw) {
                val c = bitmap.getPixel(x * step, y * step)
                val l = (Color.red(c) * 299 + Color.green(c) * 587 + Color.blue(c) * 114) / 1000
                luma[y * sw + x] = l
                sum += l.toLong()
            }
        }
        return computeQualityFromLuma(luma, sw, sh, sum)
    }

    private fun computeQualityFromLuma(
        luma: IntArray,
        w: Int,
        h: Int,
        sumLuma: Long,
    ): Map<String, Any> {
        val total = max(1, w * h)
        val brightness = sumLuma.toDouble() / total.toDouble()
        var lapSum = 0.0
        var lapSqSum = 0.0
        var lapCount = 0
        for (y in 1 until h - 1) {
            val row = y * w
            for (x in 1 until w - 1) {
                val idx = row + x
                val lap = (
                    luma[idx - w] + luma[idx + w] + luma[idx - 1] + luma[idx + 1] -
                        4 * luma[idx]
                    ).toDouble()
                lapSum += lap
                lapSqSum += lap * lap
                lapCount++
            }
        }
        val sharpness = if (lapCount > 0) {
            val mean = lapSum / lapCount
            max(0.0, (lapSqSum / lapCount) - (mean * mean))
        } else {
            0.0
        }
        val issues = mutableListOf<String>()
        if (brightness < 45.0) {
            issues.add("Lighting is too dim. Move to a brighter area.")
        } else if (brightness > 225.0) {
            issues.add("Image is overexposed. Avoid pointing directly at a bright light.")
        }
        if (sharpness < 20.0) {
            issues.add("Image appears blurry. Hold the camera steady.")
        }
        return mapOf(
            "ok" to issues.isEmpty(),
            "brightness" to (Math.round(brightness * 10.0) / 10.0),
            "sharpness" to (Math.round(sharpness * 10.0) / 10.0),
            "issues" to issues,
        )
    }

    private fun readExifRotationDegrees(bytes: ByteArray): Int {
        return try {
            val exif = ExifInterface(ByteArrayInputStream(bytes))
            when (
                exif.getAttributeInt(
                    ExifInterface.TAG_ORIENTATION,
                    ExifInterface.ORIENTATION_NORMAL,
                )
            ) {
                ExifInterface.ORIENTATION_ROTATE_90 -> 90
                ExifInterface.ORIENTATION_ROTATE_180 -> 180
                ExifInterface.ORIENTATION_ROTATE_270 -> 270
                else -> 0
            }
        } catch (_: Throwable) {
            0
        }
    }

    private fun rotateBitmapIfNeeded(bitmap: Bitmap, rotationDegrees: Int): Bitmap {
        if (rotationDegrees == 0) return bitmap
        val matrix = Matrix().apply { postRotate(rotationDegrees.toFloat()) }
        return Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
    }

    private fun round4(value: Double): Double = Math.round(value * 10000.0) / 10000.0

    private fun closeLandmarkerAsync() {
        executor.execute {
            synchronized(landmarkerLock) {
                try {
                    poseLandmarker?.close()
                } catch (_: Throwable) {
                }
                poseLandmarker = null
            }
        }
    }

    override fun onDestroy() {
        synchronized(landmarkerLock) {
            try {
                poseLandmarker?.close()
            } catch (_: Throwable) {
            }
            poseLandmarker = null
        }
        executor.shutdown()
        super.onDestroy()
    }
}
