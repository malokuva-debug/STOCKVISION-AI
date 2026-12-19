package ai.stockvision.vision

import org.junit.Assert.*
import org.junit.Test

class SkuModelManifestTest {
    private val manifest = SkuModelManifest(
        modelId = "coffee-shop-sku", version = "1.0", format = ModelFormat.TFLITE,
        artifactFile = "model.tflite", sha256 = "a".repeat(64), inputWidth = 640, inputHeight = 640,
        labels = mapOf("cola_can" to "variant-cola")
    )

    @Test fun validManifestPasses() { assertTrue(manifest.validate().isEmpty()) }
    @Test fun traversalPathFails() { assertTrue(manifest.copy(artifactFile = "../model.tflite").validate().isNotEmpty()) }
    @Test fun classOrderMustMatchLabels() { assertTrue(manifest.copy(classOrder = listOf("wrong_label")).validate().isNotEmpty()) }
    @Test fun unsupportedOutputContractFails() { assertTrue(manifest.copy(outputContract = "raw_yolo").validate().isNotEmpty()) }
    @Test fun nmsContractRejectsUnverifiableRunnerUpThreshold() { assertTrue(manifest.copy(minimumTopTwoMargin = .1f).validate().isNotEmpty()) }
    @Test fun badHashFails() { assertTrue(manifest.copy(sha256 = "bad").validate().isNotEmpty()) }
    @Test fun unmappedLabelRemainsUnknown() {
        val result = SkuMatchGate.classify(listOf(ModelCandidate("mystery", .99f, NormalizedBox(.1f,.1f,.4f,.4f))), manifest, setOf("variant-cola"))
        assertTrue(result.single() is SkuRecognition.Unknown)
    }
    @Test fun closeClassScoresRemainUnknown() {
        val result = SkuMatchGate.classify(listOf(ModelCandidate("cola_can", .88f, NormalizedBox(.1f,.1f,.4f,.4f), .82f)), manifest, setOf("variant-cola"))
        assertTrue(result.single() is SkuRecognition.Unknown)
    }
    @Test fun verifiedMappedLabelCanMatch() {
        val result = SkuMatchGate.classify(listOf(ModelCandidate("cola_can", .92f, NormalizedBox(.1f,.1f,.4f,.4f), .2f)), manifest, setOf("variant-cola"))
        assertTrue(result.single() is SkuRecognition.Matched)
    }
    @Test fun sha256VerificationIsExact() {
        val bytes = "stockvision".toByteArray()
        val digest = ModelArtifactVerifier.sha256(bytes)
        assertTrue(ModelArtifactVerifier.verify(bytes, digest))
        assertFalse(ModelArtifactVerifier.verify("different".toByteArray(), digest))
    }
}
