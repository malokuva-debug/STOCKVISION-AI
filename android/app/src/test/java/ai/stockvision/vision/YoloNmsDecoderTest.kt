package ai.stockvision.vision

import org.junit.Assert.*
import org.junit.Test

class YoloNmsDecoderTest {
    private val transform = LetterboxTransform(100, 50, 100, 50, 0f, 25f)

    @Test fun decodesClassIndexUsingTrainingOrderAndRemovesPadding() {
        val rows = arrayOf(floatArrayOf(10f, 30f, 40f, 50f, .93f, 1f))
        val result = YoloNmsDecoder.decode(rows, listOf("water", "cola"), transform)
        assertEquals("cola", result.single().label)
        assertEquals(.1f, result.single().box.left, .001f)
        assertEquals(.1f, result.single().box.top, .001f)
        assertEquals(.4f, result.single().box.right, .001f)
        assertEquals(.5f, result.single().box.bottom, .001f)
    }

    @Test fun rejectsBadConfidenceClassIndexAndMalformedRows() {
        val rows = arrayOf(
            floatArrayOf(0f, 25f, 10f, 35f, 1.2f, 0f),
            floatArrayOf(0f, 25f, 10f, 35f, .9f, 9f),
            floatArrayOf(0f, 25f, 10f, 35f, .9f, .5f),
            floatArrayOf(0f, 25f, 10f)
        )
        assertTrue(YoloNmsDecoder.decode(rows, listOf("water"), transform).isEmpty())
    }
}
