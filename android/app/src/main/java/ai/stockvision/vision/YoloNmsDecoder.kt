package ai.stockvision.vision

/** Geometry from aspect-preserving resize + centered padding. */
data class LetterboxTransform(
    val originalWidth: Int,
    val originalHeight: Int,
    val scaledWidth: Int,
    val scaledHeight: Int,
    val padX: Float,
    val padY: Float
) {
    init {
        require(originalWidth > 0 && originalHeight > 0 && scaledWidth > 0 && scaledHeight > 0)
        require(padX.isFinite() && padY.isFinite() && padX >= 0f && padY >= 0f)
    }
}

/** Decoder for the explicit float32 NMS row contract: x1,y1,x2,y2,score,classIndex. */
object YoloNmsDecoder {
    fun decode(
        rows: Array<FloatArray>,
        classOrder: List<String>,
        transform: LetterboxTransform
    ): List<ModelCandidate> {
        require(classOrder.isNotEmpty() && classOrder.none { it.isBlank() })
        val result = mutableListOf<ModelCandidate>()
        for (row in rows) {
            if (row.size != 6 || row.any { !it.isFinite() }) continue
            val x1=row[0]; val y1=row[1]; val x2=row[2]; val y2=row[3]
            val confidence=row[4]; val classValue=row[5]
            if (confidence !in 0f..1f || classValue < 0f || classValue % 1f != 0f) continue
            val classIndex = classValue.toInt()
            if (classIndex !in classOrder.indices || x2 <= x1 || y2 <= y1) continue
            val left = ((x1 - transform.padX) / transform.scaledWidth).coerceIn(0f, 1f)
            val top = ((y1 - transform.padY) / transform.scaledHeight).coerceIn(0f, 1f)
            val right = ((x2 - transform.padX) / transform.scaledWidth).coerceIn(0f, 1f)
            val bottom = ((y2 - transform.padY) / transform.scaledHeight).coerceIn(0f, 1f)
            if (right <= left || bottom <= top) continue
            result += ModelCandidate(classOrder[classIndex], confidence, NormalizedBox(left, top, right, bottom), 0f)
        }
        return result
    }
}
