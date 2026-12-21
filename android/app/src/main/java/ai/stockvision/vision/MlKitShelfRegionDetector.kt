package ai.stockvision.vision

import android.graphics.BitmapFactory
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.objects.ObjectDetection
import com.google.mlkit.vision.objects.defaults.ObjectDetectorOptions
import kotlinx.coroutines.tasks.await

/**
 * Bundled, fully on-device ML Kit object detector. It finds generic object regions;
 * its default model does NOT identify a StockVision SKU or product variant.
 * SKU matching remains deliberately unset until a validated catalog model exists.
 */
class MlKitShelfRegionDetector {
    private val client by lazy {
        val options = ObjectDetectorOptions.Builder()
            .setDetectorMode(ObjectDetectorOptions.SINGLE_IMAGE_MODE)
            .enableMultipleObjects()
            .enableClassification()
            .build()
        ObjectDetection.getClient(options)
    }

    suspend fun detect(imageBytes: ByteArray): List<Detection> {
        require(imageBytes.isNotEmpty()) { "Image is empty" }
        val bitmap = BitmapFactory.decodeByteArray(imageBytes, 0, imageBytes.size)
            ?: throw IllegalArgumentException("Image could not be decoded")
        val image = InputImage.fromBitmap(bitmap, 0)
        val width = bitmap.width.toFloat()
        val height = bitmap.height.toFloat()
        require(width > 0f && height > 0f)
        return try {
            client.process(image).await().mapNotNull { item ->
                val rect = item.boundingBox
                val left = (rect.left / width).coerceIn(0f, 1f)
                val top = (rect.top / height).coerceIn(0f, 1f)
                val right = (rect.right / width).coerceIn(0f, 1f)
                val bottom = (rect.bottom / height).coerceIn(0f, 1f)
                if (right <= left || bottom <= top) return@mapNotNull null
                val label = item.labels.maxByOrNull { it.confidence }?.text ?: "Unclassified object"
                val confidence = item.labels.maxOfOrNull { it.confidence } ?: 0.5f
                Detection(
                    label = label,
                    confidence = confidence.coerceIn(0f, 1f),
                    box = NormalizedBox(left, top, right, bottom),
                    matchedVariantId = null,
                    matchConfidence = null
                )
            }
        } finally {
            bitmap.recycle()
        }
    }
}
