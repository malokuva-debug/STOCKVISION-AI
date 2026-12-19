package ai.stockvision.vision.runtime

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import ai.stockvision.vision.*
import org.tensorflow.lite.Interpreter
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.json.JSONObject
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * Runtime contract: float32 NHWC RGB input [1,H,W,3] normalized to [0,1].
 * Output: float32 NMS rows [1,N,6] = pixel-space xyxy, confidence, zero-based class index.
 * This is the explicit yolo_nms_xyxy_v1 contract; other exported tensor layouts are rejected.
 */
class TFLiteSkuDetector private constructor(
    private val interpreter: Interpreter,
    private val manifest: SkuModelManifest,
    private val activeVariantIds: Set<String>
) : AutoCloseable {
    private val labels = manifest.classOrder
    private val inputWidth = manifest.inputWidth
    private val inputHeight = manifest.inputHeight
    private val inferenceMutex = Mutex()

    init {
        require(manifest.format == ModelFormat.TFLITE) { "Manifest format must be TFLITE" }
        require(manifest.validate().isEmpty()) { manifest.validate().joinToString() }
        require(interpreter.getInputTensor(0).shape().contentEquals(intArrayOf(1, inputHeight, inputWidth, 3))) {
            "Model input tensor must be float32 NHWC [1,H,W,3] matching manifest dimensions"
        }
        require(interpreter.getInputTensor(0).dataType() == org.tensorflow.lite.DataType.FLOAT32) { "Only float32 model input is supported" }
        require(manifest.outputContract == "yolo_nms_xyxy_v1") { "Unsupported output contract" }
        require(interpreter.outputTensorCount == 1) { "Expected exactly one NMS output tensor" }
        val output = interpreter.getOutputTensor(0)
        require(output.dataType() == org.tensorflow.lite.DataType.FLOAT32) { "NMS output must be float32" }
        val shape = output.shape()
        require(shape.size == 3 && shape[0] == 1 && shape[2] == 6) {
            "Expected NMS output [1,N,6] = x1,y1,x2,y2,confidence,classIndex"
        }
    }

    suspend fun detect(imageBytes: ByteArray, references: List<CatalogReference>): List<SkuRecognition> = inferenceMutex.withLock { withContext(Dispatchers.Default) {
        // Reference records are catalog evidence/training provenance, not an embedding search.
        // Only active catalog IDs mapped by the verified model can be returned as SKU matches.
        require(references.all { it.variantId in activeVariantIds }) { "Reference photo belongs to an inactive or unknown catalog variant" }
        val source = BitmapFactory.decodeByteArray(imageBytes, 0, imageBytes.size)
            ?: throw IllegalArgumentException("Captured image could not be decoded")
        // Match YOLO letterbox preprocessing (preserve aspect ratio, pad with black).
        val sourceWidth = source.width
        val sourceHeight = source.height
        val scale = minOf(inputWidth.toFloat() / source.width, inputHeight.toFloat() / source.height)
        val scaledWidth = (source.width * scale).toInt().coerceAtLeast(1)
        val scaledHeight = (source.height * scale).toInt().coerceAtLeast(1)
        val padX = (inputWidth - scaledWidth) / 2f
        val padY = (inputHeight - scaledHeight) / 2f
        val resized = Bitmap.createBitmap(inputWidth, inputHeight, Bitmap.Config.ARGB_8888)
        Canvas(resized).apply {
            drawColor(android.graphics.Color.BLACK)
            drawBitmap(source, null, RectF(padX, padY, padX + scaledWidth, padY + scaledHeight), Paint(Paint.FILTER_BITMAP_FLAG))
        }
        source.recycle()
        try {
            val input = ByteBuffer.allocateDirect(4 * inputWidth * inputHeight * 3).order(ByteOrder.nativeOrder())
            val pixels = IntArray(inputWidth * inputHeight)
            resized.getPixels(pixels, 0, inputWidth, 0, 0, inputWidth, inputHeight)
            pixels.forEach { pixel ->
                input.putFloat(((pixel shr 16) and 0xff) / 255f)
                input.putFloat(((pixel shr 8) and 0xff) / 255f)
                input.putFloat((pixel and 0xff) / 255f)
            }
            input.rewind()
            val count = interpreter.getOutputTensor(0).shape()[1]
            val rows = Array(1) { Array(count) { FloatArray(6) } }
            interpreter.run(input, rows)
            val transform = LetterboxTransform(sourceWidth, sourceHeight, scaledWidth, scaledHeight, padX, padY)
            val candidates = YoloNmsDecoder.decode(rows[0], labels, transform)
            SkuMatchGate.classify(candidates, manifest, activeVariantIds).map { result ->
                when (result) {
                    is SkuRecognition.Matched -> result
                    is SkuRecognition.Unknown -> result.copy(detection = result.detection.copy(unknownReason = result.reason))
                }
            }
        } finally { resized.recycle() }
    } }

    override fun close() = interpreter.close()

    companion object {
        /** Loads a bundled manifest and model, copies the model to private app storage, and verifies SHA-256. */
        fun fromAssets(context: Context, manifestAsset: String = "models/sku-model-manifest.json", activeVariantIds: Set<String>): TFLiteSkuDetector {
            val manifestText = context.assets.open(manifestAsset).bufferedReader().use { it.readText() }
            val json = JSONObject(manifestText)
            val labelsJson = json.getJSONObject("labels")
            val labels = labelsJson.keys().asSequence().associateWith { labelsJson.getString(it) }
            val manifest = SkuModelManifest(
                modelId = json.getString("modelId"), version = json.getString("version"), format = when (json.getString("format").lowercase()) { "tflite" -> ModelFormat.TFLITE; "coreml" -> ModelFormat.CORE_ML; else -> throw IllegalArgumentException("Unsupported model format") },
                artifactFile = json.getString("artifactFile"), sha256 = json.getString("sha256"),
                inputWidth = json.getInt("inputWidth"), inputHeight = json.getInt("inputHeight"), labels = labels,
                classOrder = json.getJSONArray("classOrder").let { array -> (0 until array.length()).map { array.getString(it) } },
                outputContract = json.getString("outputContract"),
                minimumObjectConfidence = json.optDouble("minimumObjectConfidence", 0.55).toFloat(),
                minimumMatchConfidence = json.optDouble("minimumMatchConfidence", 0.80).toFloat(),
                minimumTopTwoMargin = json.optDouble("minimumTopTwoMargin", 0.12).toFloat()
            )
            require(manifest.validate().isEmpty()) { manifest.validate().joinToString() }
            require(manifest.format == ModelFormat.TFLITE)
            val assetPath = "models/${manifest.artifactFile}"
            val destinationDir = File(context.noBackupFilesDir, "verified-models").apply { mkdirs() }
            val destination = File(destinationDir, manifest.artifactFile)
            require(destination.canonicalFile.parentFile == destinationDir.canonicalFile) { "Unsafe model destination" }
            val temporary = File(destinationDir, destination.name + ".tmp")
            context.assets.open(assetPath).use { input -> FileOutputStream(temporary).use { output -> input.copyTo(output) } }
            val bytes = temporary.readBytes()
            require(ModelArtifactVerifier.verify(bytes, manifest.sha256)) { "Model SHA-256 does not match manifest" }
            check(temporary.renameTo(destination)) { "Could not atomically install verified model" }
            val options = Interpreter.Options().setNumThreads(2)
            return TFLiteSkuDetector(Interpreter(destination, options), manifest, activeVariantIds)
        }
    }
}
