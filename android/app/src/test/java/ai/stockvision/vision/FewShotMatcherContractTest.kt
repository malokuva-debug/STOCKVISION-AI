package ai.stockvision.vision

import org.junit.Assert.*
import org.junit.Test

class FewShotMatcherContractTest {
    @Test fun descriptorHasExpectedDimensionAndFiniteValues() {
        val bitmap = android.graphics.Bitmap.createBitmap(20, 20, android.graphics.Bitmap.Config.ARGB_8888)
        bitmap.eraseColor(android.graphics.Color.RED)
        val descriptor = FewShotVisualMatcher.descriptor(bitmap)
        assertEquals(96, descriptor.size)
        assertTrue(descriptor.all { it.isFinite() })
        bitmap.recycle()
    }
}
