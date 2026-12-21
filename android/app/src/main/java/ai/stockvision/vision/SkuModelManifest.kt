package ai.stockvision.vision

import java.security.MessageDigest

/** Metadata required before a SKU-specific model can be enabled. */
data class SkuModelManifest(
    val modelId: String,
    val version: String,
    val format: ModelFormat,
    val artifactFile: String,
    val sha256: String,
    val inputWidth: Int,
    val inputHeight: Int,
    val labels: Map<String, String>, // model label -> catalog variant ID
    val classOrder: List<String> = labels.keys.sorted(), // class index -> model label, must match training class IDs
    val outputContract: String = "yolo_nms_xyxy_v1",
    val minimumObjectConfidence: Float = 0.55f,
    val minimumMatchConfidence: Float = 0.80f,
    val minimumTopTwoMargin: Float = 0f
) {
    fun validate(): List<String> = buildList {
        if (!modelId.matches(Regex("[A-Za-z0-9._-]{3,80}"))) add("Invalid modelId")
        if (version.isBlank() || version.length > 40) add("Invalid version")
        if (!artifactFile.matches(Regex("[A-Za-z0-9._-]{1,120}\\.tflite")) || artifactFile.contains("..")) add("Unsafe artifactFile path; expected a single .tflite filename")
        if (!sha256.matches(Regex("[a-fA-F0-9]{64}"))) add("Invalid SHA-256")
        if (inputWidth !in 32..4096 || inputHeight !in 32..4096) add("Invalid input dimensions")
        if (classOrder.isEmpty() || classOrder.size != labels.size || classOrder.toSet() != labels.keys || classOrder.size != classOrder.toSet().size) add("classOrder must contain every model label exactly once in training class-ID order")
        if (outputContract != "yolo_nms_xyxy_v1") add("Unsupported output contract; expected yolo_nms_xyxy_v1")
        if (minimumTopTwoMargin != 0f) add("yolo_nms_xyxy_v1 does not expose runner-up class scores; minimumTopTwoMargin must be 0")
        if (labels.isEmpty()) add("No SKU labels configured")
        if (labels.keys.any { it.isBlank() } || labels.values.any { it.isBlank() }) add("Blank label or variant ID")
        if (labels.keys.size != labels.keys.toSet().size) add("Duplicate model labels")
        if (!minimumObjectConfidence.isFinite() || minimumObjectConfidence !in 0f..1f) add("Invalid object confidence threshold")
        if (!minimumMatchConfidence.isFinite() || minimumMatchConfidence !in 0f..1f) add("Invalid match confidence threshold")
        if (!minimumTopTwoMargin.isFinite() || minimumTopTwoMargin !in 0f..1f) add("Invalid ambiguity margin")
    }
}

enum class ModelFormat { TFLITE, CORE_ML }

data class ModelCandidate(val label: String, val confidence: Float, val box: NormalizedBox, val runnerUpConfidence: Float = 0f)

sealed interface SkuRecognition {
    data class Matched(val detection: Detection, val variantId: String) : SkuRecognition
    data class Unknown(val detection: Detection, val reason: String) : SkuRecognition
}

/** Converts model output to a catalog match only when thresholds and the catalog mapping agree. */
object SkuMatchGate {
    fun classify(
        candidates: List<ModelCandidate>,
        manifest: SkuModelManifest,
        activeVariantIds: Set<String>
    ): List<SkuRecognition> {
        val errors = manifest.validate()
        require(errors.isEmpty()) { "Invalid model manifest: ${errors.joinToString()}" }
        return candidates.map { candidate ->
            require(candidate.confidence.isFinite() && candidate.confidence in 0f..1f)
            require(candidate.runnerUpConfidence.isFinite() && candidate.runnerUpConfidence in 0f..1f)
            val variantId = manifest.labels[candidate.label]
            val detection = Detection(
                label = candidate.label,
                confidence = candidate.confidence,
                box = candidate.box,
                matchedVariantId = null,
                matchConfidence = null
            )
            when {
                variantId == null -> SkuRecognition.Unknown(detection, "Label is not mapped in the model manifest")
                variantId !in activeVariantIds -> SkuRecognition.Unknown(detection, "Mapped catalog variant is missing or inactive")
                candidate.confidence < manifest.minimumObjectConfidence || candidate.confidence < manifest.minimumMatchConfidence ->
                    SkuRecognition.Unknown(detection, "Confidence is below the configured SKU threshold")
                candidate.confidence - candidate.runnerUpConfidence < manifest.minimumTopTwoMargin ->
                    SkuRecognition.Unknown(detection, "Top-two class scores are too close; manual identification required")
                else -> SkuRecognition.Matched(
                    detection.copy(matchedVariantId = variantId, matchConfidence = candidate.confidence), variantId
                )
            }
        }
    }
}

object ModelArtifactVerifier {
    fun sha256(bytes: ByteArray): String = MessageDigest.getInstance("SHA-256")
        .digest(bytes).joinToString("") { "%02x".format(it) }

    fun verify(bytes: ByteArray, expectedSha256: String): Boolean {
        if (!expectedSha256.matches(Regex("[a-fA-F0-9]{64}"))) return false
        return MessageDigest.isEqual(
            sha256(bytes).lowercase().toByteArray(Charsets.US_ASCII),
            expectedSha256.lowercase().toByteArray(Charsets.US_ASCII)
        )
    }
}
