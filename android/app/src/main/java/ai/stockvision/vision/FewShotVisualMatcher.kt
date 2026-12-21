package ai.stockvision.vision

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import java.io.File
import kotlin.math.sqrt

/**
 * Offline, per-product visual-example matcher. This is a lightweight colour/texture descriptor,
 * not a neural embedding or a detector. Use it only to rank already-cropped product regions;
 * require operator confirmation until calibrated on the shop's own held-out images.
 */
object FewShotVisualMatcher {
    data class Example(val variantId: String, val imageFile: File)
    data class Match(val variantId: String, val similarity: Float, val examplesCompared: Int)

    private const val BINS = 8
    private const val GRID = 2
    private const val DIM = BINS * 3 * GRID * GRID

    fun rank(region: Bitmap, examples: List<Example>, limit: Int = 5): List<Match> {
        require(limit > 0)
        val query = descriptor(region)
        val grouped = examples.filter { it.imageFile.isFile }.mapNotNull { e ->
            val bitmap = BitmapFactory.decodeFile(e.imageFile.absolutePath) ?: return@mapNotNull null
            try { e.variantId to cosine(query, descriptor(bitmap)) } finally { bitmap.recycle() }
        }.groupBy({ it.first }, { it.second })
        return grouped.map { (id, scores) -> Match(id, scores.maxOrNull() ?: 0f, scores.size) }
            .sortedByDescending { it.similarity }.take(limit)
    }

    /** Deterministic spatial HSV histogram; descriptors are computed on demand, no image leaves device. */
    internal fun descriptor(source: Bitmap): FloatArray {
        val bitmap = Bitmap.createScaledBitmap(source, 64, 64, true)
        val out = FloatArray(DIM)
        val hsv = FloatArray(3)
        for (y in 0 until 64) for (x in 0 until 64) {
            val c = bitmap.getPixel(x, y)
            android.graphics.Color.colorToHSV(c, hsv)
            val cell = (y / 32) * GRID + (x / 32)
            val base = cell * BINS * 3
            val hb = (hsv[0] / 360f * BINS).toInt().coerceIn(0, BINS - 1)
            val sb = (hsv[1] * BINS).toInt().coerceIn(0, BINS - 1)
            val vb = (hsv[2] * BINS).toInt().coerceIn(0, BINS - 1)
            out[base + hb] += 1f; out[base + BINS + sb] += 1f; out[base + 2 * BINS + vb] += 1f
        }
        bitmap.recycle()
        var norm = 0f; for (v in out) norm += v * v
        val scale = sqrt(norm).coerceAtLeast(1e-8f)
        for (i in out.indices) out[i] /= scale
        return out
    }

    private fun cosine(a: FloatArray, b: FloatArray): Float {
        var dot = 0f; for (i in a.indices) dot += a[i] * b[i]
        return dot.coerceIn(0f, 1f)
    }
}
