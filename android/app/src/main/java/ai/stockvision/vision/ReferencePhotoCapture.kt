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
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner

/** Native CameraX capture for learning/reference images. Returns JPEG bytes; caller stores them privately. */
@Composable
fun ReferencePhotoCapture(onCaptured: (ByteArray) -> Unit, onCancel: () -> Unit) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    var granted by remember { mutableStateOf(ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) }
    var capture by remember { mutableStateOf<ImageCapture?>(null) }
    var provider by remember { mutableStateOf<ProcessCameraProvider?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted = it }
    DisposableEffect(Unit) { onDispose { provider?.unbindAll() } }
    LaunchedEffect(Unit) { if (!granted) permission.launch(Manifest.permission.CAMERA) }
    Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("Add a real product photo", style = MaterialTheme.typography.titleLarge)
        Text("Take a clear photo of one product. Add front, side and alternate-angle examples. Photos stay on this device.", style = MaterialTheme.typography.bodySmall)
        if (granted) {
            AndroidView(Modifier.fillMaxWidth().height(360.dp), factory = { ctx ->
                val view = PreviewView(ctx)
                val future = ProcessCameraProvider.getInstance(ctx)
                future.addListener({
                    try {
                        val p = future.get(); provider = p
                        val preview = Preview.Builder().build().also { it.surfaceProvider = view.surfaceProvider }
                        val image = ImageCapture.Builder().setCaptureMode(ImageCapture.CAPTURE_MODE_MAXIMIZE_QUALITY).build()
                        capture = image
                        p.unbindAll(); p.bindToLifecycle(owner, CameraSelector.DEFAULT_BACK_CAMERA, preview, image)
                    } catch (t: Throwable) { error = t.message ?: "Camera could not start" }
                }, ContextCompat.getMainExecutor(ctx))
                view
            })
            Button(enabled = capture != null && !busy, onClick = {
                val useCase = capture ?: return@Button
                busy = true
                val temp = java.io.File(context.cacheDir, "stockvision-reference-${System.currentTimeMillis()}.jpg")
                useCase.takePicture(ImageCapture.OutputFileOptions.Builder(temp).build(), ContextCompat.getMainExecutor(context), object : ImageCapture.OnImageSavedCallback {
                    override fun onImageSaved(output: ImageCapture.OutputFileResults) {
                        try { onCaptured(temp.readBytes()) }
                        catch (t: Throwable) { error = t.message ?: "Could not read captured photo"; busy = false }
                        finally { temp.delete() }
                    }
                    override fun onError(exception: ImageCaptureException) { error = exception.message ?: "Capture failed"; busy = false; temp.delete() }
                })
            }, modifier = Modifier.fillMaxWidth()) { Text(if (busy) "Saving…" else "Take product photo") }
        } else {
            Text("Camera permission is needed to photograph a product.")
            Button(onClick = { permission.launch(Manifest.permission.CAMERA) }) { Text("Allow camera") }
        }
        error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
        TextButton(onClick = onCancel) { Text("Cancel") }
    }
}
