package ai.stockvision.vision

import android.Manifest
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import ai.stockvision.data.StockVisionDatabase
import ai.stockvision.vision.runtime.TFLiteSkuDetector
import kotlinx.coroutines.launch
import java.io.File

@Composable
fun CameraCountScreen(onClose: () -> Unit) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val dao = remember { StockVisionDatabase.get(context).dao() }
    val scope = rememberCoroutineScope()
    var granted by remember { mutableStateOf(ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) }
    var captured by remember { mutableStateOf<File?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var captureUseCase by remember { mutableStateOf<ImageCapture?>(null) }
    var cameraProvider by remember { mutableStateOf<ProcessCameraProvider?>(null) }
    var detections by remember { mutableStateOf<List<Detection>>(emptyList()) }
    var analyzing by remember { mutableStateOf(false) }
    var skuModelActive by remember { mutableStateOf(false) }
    var learnedSuggestions by remember { mutableStateOf<Map<String, List<Pair<String, Float>>>>(emptyMap()) }
    var catalog by remember { mutableStateOf<CatalogSnapshot?>(null) }
    val assignments = remember { mutableStateMapOf<String, String>() }
    val counts = remember { mutableStateMapOf<String, String>() }
    val confirmedVariants = remember { mutableStateMapOf<String, Boolean>() }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted = it }

    DisposableEffect(Unit) { onDispose { cameraProvider?.unbindAll(); captured?.delete() } }
    LaunchedEffect(Unit) { if (!granted) permission.launch(Manifest.permission.CAMERA) }
    LaunchedEffect(captured) {
        val file = captured ?: return@LaunchedEffect
        analyzing = true
        error = null
        detections = emptyList()
        learnedSuggestions = emptyMap()
        assignments.clear(); counts.clear(); confirmedVariants.clear()
        try {
            val snapshot = CatalogRecognitionRepository(context).load()
            catalog = snapshot
            val bytes = file.readBytes()
            val skuResults = runCatching {
                TFLiteSkuDetector.fromAssets(context, activeVariantIds = snapshot.activeVariantIds).use { detector ->
                    detector.detect(bytes, snapshot.verifiedReferences)
                }
            }
            if (skuResults.isSuccess) {
                skuModelActive = true
                detections = skuResults.getOrThrow().map { result ->
                    when (result) {
                        is SkuRecognition.Matched -> result.detection
                        is SkuRecognition.Unknown -> result.detection.copy(unknownReason = result.reason)
                    }
                }
            } else {
                // Safe fallback: region proposals only. Never describe these as SKU matches.
                skuModelActive = false
                detections = DetectionDeduplicator.suppress(MlKitShelfRegionDetector().detect(bytes))
                val modelError = skuResults.exceptionOrNull()?.message
                if (modelError?.contains("not found", true) == true || modelError?.contains("models/", true) == true) {
                    error = "No SKU model is installed. Showing generic regions only."
                }
            }
            // Few-shot suggestions run on each generic region crop. They are suggestions only;
            // no candidate is auto-assigned and no stock is changed by visual similarity.
            if (!skuModelActive && snapshot.verifiedReferences.isNotEmpty()) {
                val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                if (bitmap != null) {
                    val suggestions = linkedMapOf<String, List<Pair<String, Float>>>()
                    try {
                        val repository = CatalogRecognitionRepository(context)
                        detections.forEach { detection ->
                            val b = detection.box
                            val left = (b.left * bitmap.width).toInt().coerceIn(0, bitmap.width - 1)
                            val top = (b.top * bitmap.height).toInt().coerceIn(0, bitmap.height - 1)
                            val right = (b.right * bitmap.width).toInt().coerceIn(left + 1, bitmap.width)
                            val bottom = (b.bottom * bitmap.height).toInt().coerceIn(top + 1, bitmap.height)
                            val crop = android.graphics.Bitmap.createBitmap(bitmap, left, top, right - left, bottom - top)
                            try {
                                suggestions[detection.id] = repository.rankLearnedExamples(crop, snapshot, 3)
                                    .map { it.variantId to it.similarity }
                            } finally { crop.recycle() }
                        }
                    } finally { bitmap.recycle() }
                    learnedSuggestions = suggestions
                }
            }
            detections.filter { it.matchedVariantId != null }.forEach { assignments[it.id] = it.matchedVariantId!! }
            detections.forEach { d -> d.matchedVariantId?.let { id -> counts[id] = (counts[id]?.toIntOrNull()?.plus(1) ?: 1).toString() } }
        } catch (t: Throwable) {
            error = t.message ?: "On-device analysis failed"
        } finally { analyzing = false }
    }

    val variantNames = catalog?.variantNames.orEmpty()
    val grouped = detections.mapNotNull { d -> assignments[d.id]?.let { it to d } }.groupBy({ it.first }, { it.second })

    Column(Modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            TextButton(onClick = onClose) { Text("← Back") }
            Text("Count Stock", style = MaterialTheme.typography.headlineSmall)
        }
        Text("Camera analysis runs on this device. Stock changes only after you confirm an individual reviewed count.", style = MaterialTheme.typography.bodySmall)
        if (captured == null && granted) {
            AndroidView(modifier = Modifier.weight(1f).fillMaxWidth(), factory = { ctx ->
                val previewView = PreviewView(ctx).apply { scaleType = PreviewView.ScaleType.FILL_CENTER }
                val providerFuture = ProcessCameraProvider.getInstance(ctx)
                providerFuture.addListener({
                    try {
                        val provider = providerFuture.get(); cameraProvider = provider
                        val preview = Preview.Builder().build().also { it.surfaceProvider = previewView.surfaceProvider }
                        val imageCapture = ImageCapture.Builder().setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY).build()
                        captureUseCase = imageCapture
                        provider.unbindAll(); provider.bindToLifecycle(lifecycleOwner, CameraSelector.DEFAULT_BACK_CAMERA, preview, imageCapture)
                    } catch (t: Throwable) { error = t.message ?: "Camera could not start" }
                }, ContextCompat.getMainExecutor(ctx))
                previewView
            })
            Button(onClick = {
                val useCase = captureUseCase ?: run { error = "Camera is still starting"; return@Button }
                val file = File(context.cacheDir, "stockvision-capture-${System.currentTimeMillis()}.jpg")
                useCase.takePicture(ImageCapture.OutputFileOptions.Builder(file).build(), ContextCompat.getMainExecutor(context), object : ImageCapture.OnImageSavedCallback {
                    override fun onImageSaved(output: ImageCapture.OutputFileResults) { captured = file }
                    override fun onError(exception: ImageCaptureException) { error = exception.message ?: "Capture failed" }
                })
            }, modifier = Modifier.fillMaxWidth()) { Text("Capture shelf") }
        } else if (!granted) {
            Text("Camera permission is required. You can still use manual stock entry.")
            Button(onClick = { permission.launch(Manifest.permission.CAMERA) }) { Text("Allow camera") }
        } else {
            val bitmap = remember(captured) { captured?.let { BitmapFactory.decodeFile(it.absolutePath) } }
            bitmap?.let { image ->
                Box(Modifier.fillMaxWidth().weight(0.8f)) {
                    Image(image.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Fit)
                    Canvas(Modifier.fillMaxSize()) {
                        val scale = minOf(size.width / image.width, size.height / image.height)
                        val rw = image.width * scale; val rh = image.height * scale
                        val ox = (size.width - rw) / 2f; val oy = (size.height - rh) / 2f
                        detections.forEach { d ->
                            val b = d.box
                            drawRect(if (d.matchedVariantId != null) Color(0xFF42C98A) else Color(0xFFFFC247),
                                Offset(ox + b.left * rw, oy + b.top * rh),
                                Size((b.right - b.left) * rw, (b.bottom - b.top) * rh), style = Stroke(width = 3.dp.toPx()))
                        }
                    }
                }
            }
            if (analyzing) LinearProgressIndicator(Modifier.fillMaxWidth())
            else {
                Text(if (skuModelActive) "SKU model detections: ${detections.size}" else "Generic region candidates: ${detections.size}", style = MaterialTheme.typography.titleMedium)
                Text(if (skuModelActive) "Green = model/catalog match. Amber = unknown or needs manual identification." else "No compatible SKU-specific model is installed. Generic regions are not product identifications.", style = MaterialTheme.typography.bodySmall)
                Text("Catalog: ${catalog?.activeVariantCount ?: 0} active variants · ${catalog?.verifiedReferences?.size ?: 0} verified reference photos", style = MaterialTheme.typography.bodySmall)
                LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(detections, key = { it.id }) { detection ->
                        var expanded by remember(detection.id) { mutableStateOf(false) }
                        Card(Modifier.fillMaxWidth()) { Column(Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text("${detection.label} · ${(detection.confidence * 100).toInt()}%")
                            if (detection.matchedVariantId == null) Text(detection.unknownReason ?: "Not identified — choose the correct catalog variant", color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
                            learnedSuggestions[detection.id].orEmpty().forEachIndexed { index, suggestion ->
                                val suggestionName = variantNames[suggestion.first] ?: suggestion.first
                                Text("Learned-photo suggestion ${index + 1}: $suggestionName · ${(suggestion.second * 100).toInt()}% similarity (experimental)", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.tertiary)
                                TextButton(onClick = { assignments[detection.id] = suggestion.first; counts[suggestion.first] = ((grouped[suggestion.first]?.size ?: 0) + 1).toString() }) { Text("Use this suggestion") }
                            }
                            ExposedDropdownMenuBox(expanded = expanded, onExpandedChange = { expanded = !expanded }) {
                                OutlinedTextField(value = variantNames[assignments[detection.id]].orEmpty().ifBlank { "Select product / variant" }, onValueChange = {}, readOnly = true,
                                    label = { Text(if (detection.matchedVariantId == null) "Manual identification" else "Model match") }, trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(expanded) }, modifier = Modifier.menuAnchor().fillMaxWidth())
                                ExposedDropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
                                    variantNames.forEach { (id, name) -> DropdownMenuItem(text = { Text(name) }, onClick = { assignments[detection.id] = id; counts[id] = (grouped[id]?.size ?: 0).plus(1).toString(); expanded = false }) }
                                }
                            }
                        } }
                    }
                }
                grouped.forEach { (variantId, group) ->
                    Card(Modifier.fillMaxWidth()) { Column(Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(variantNames[variantId] ?: variantId, style = MaterialTheme.typography.titleSmall)
                        OutlinedTextField(value = counts[variantId] ?: group.size.toString(), onValueChange = { v -> if (v.all(Char::isDigit)) counts[variantId] = v }, label = { Text("Count to record") })
                        Button(enabled = confirmedVariants[variantId] != true, onClick = {
                            val quantity = counts[variantId]?.toIntOrNull()
                            if (quantity == null) { error = "Enter a valid non-negative count"; return@Button }
                            val matchedOnly = group.all { it.matchedVariantId == variantId }
                            val proposal = VariantCountProposal(variantId, variantNames[variantId] ?: variantId, quantity, group.map { it.confidence }.average().toFloat(), group.map { it.id }, if (matchedOnly) ReviewStatus.ACCEPTED else ReviewStatus.CORRECTED)
                            scope.launch {
                                runCatching { InventoryConfirmationService(dao).confirm(proposal, null) }
                                    .onSuccess { confirmedVariants[variantId] = true; error = "Count saved for ${variantNames[variantId]}." }
                                    .onFailure { error = it.message ?: "Could not save count" }
                            }
                        }, modifier = Modifier.fillMaxWidth()) { Text(if (confirmedVariants[variantId] == true) "Confirmed" else "Confirm this count") }
                    } }
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(onClick = { captured?.delete(); captured = null; detections = emptyList(); assignments.clear(); counts.clear(); confirmedVariants.clear(); catalog = null }) { Text("Retake") }
                Button(onClick = { captured?.delete(); captured = null; detections = emptyList(); onClose() }) { Text("Finish") }
            }
        }
        error?.let { Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall) }
    }
}
