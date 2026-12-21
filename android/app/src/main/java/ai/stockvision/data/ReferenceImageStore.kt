package ai.stockvision.data

import android.content.Context
import android.net.Uri
import android.graphics.BitmapFactory
import java.io.File
import java.security.MessageDigest
import java.util.UUID

/** Copies validated reference photos into app-private storage; never stores the source URI. */
object ReferenceImageStore {
    private const val MAX_BYTES = 20L * 1024L * 1024L
    fun save(context: Context, uri: Uri, variantId: String): Pair<String, String> {
        val resolver = context.contentResolver
        val mime = resolver.getType(uri) ?: throw IllegalArgumentException("Unknown image type")
        require(mime in setOf("image/jpeg", "image/png", "image/webp", "image/heic")) { "Unsupported image format" }
        val bytes = resolver.openInputStream(uri)?.use { input ->
            val out = java.io.ByteArrayOutputStream()
            val buffer = ByteArray(8192)
            var total = 0L
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                total += n
                require(total <= MAX_BYTES) { "Image exceeds 20 MB" }
                out.write(buffer, 0, n)
            }
            out.toByteArray()
        } ?: throw IllegalArgumentException("Cannot read selected image")
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        require(bounds.outWidth in 1..12000 && bounds.outHeight in 1..12000) { "Invalid image dimensions" }
        val root = File(context.filesDir, "reference-images/$variantId").apply { mkdirs() }
        val file = File(root, "${UUID.randomUUID()}.img")
        file.writeBytes(bytes)
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
        return "reference-images/$variantId/${file.name}" to digest
    }

    /** Saves a camera-captured JPEG into app-private storage with the same validation and digest rules. */
    fun saveBytes(context: Context, bytes: ByteArray, variantId: String): Pair<String, String> {
        require(bytes.isNotEmpty() && bytes.size <= MAX_BYTES) { "Image must be between 1 byte and 20 MB" }
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        require(bounds.outWidth in 1..12000 && bounds.outHeight in 1..12000) { "Invalid image dimensions" }
        require(bounds.outMimeType == "image/jpeg" || bounds.outMimeType == "image/png") { "Camera image must be JPEG or PNG" }
        val root = File(context.filesDir, "reference-images/$variantId").apply { mkdirs() }
        val file = File(root, "${UUID.randomUUID()}.jpg")
        file.writeBytes(bytes)
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
        return "reference-images/$variantId/${file.name}" to digest
    }

    fun file(context: Context, relativePath: String): File {
        require(relativePath.startsWith("reference-images/") && !relativePath.contains("..")) { "Invalid image path" }
        val root = context.filesDir.canonicalFile
        val target = File(root, relativePath).canonicalFile
        require(target.path.startsWith(root.path + File.separator)) { "Image path escapes private storage" }
        return target
    }

    fun verify(context: Context, image: ProductReferenceImageEntity): Boolean {
        val file = file(context, image.relativePath)
        if (!file.isFile) return false
        val digest = MessageDigest.getInstance("SHA-256").digest(file.readBytes()).joinToString("") { "%02x".format(it) }
        return digest.equals(image.sha256, ignoreCase = true)
    }

    fun delete(context: Context, relativePath: String) { file(context, relativePath).delete() }

    fun cleanupOrphans(context: Context, knownPaths: Set<String>): Int {
        val folder = File(context.filesDir, "reference-images")
        if (!folder.exists()) return 0
        var removed = 0
        folder.walkTopDown().filter { it.isFile && it.relativeTo(context.filesDir).invariantSeparatorsPath !in knownPaths }.forEach {
            if (it.delete()) removed++
        }
        return removed
    }
}
