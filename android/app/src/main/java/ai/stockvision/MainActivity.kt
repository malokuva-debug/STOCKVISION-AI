package ai.stockvision

import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import android.graphics.BitmapFactory
import java.io.File
import androidx.compose.ui.unit.dp
import androidx.lifecycle.lifecycleScope
import ai.stockvision.data.*
import ai.stockvision.vision.CameraCountScreen
import ai.stockvision.vision.ReferencePhotoCapture
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.flowOf
import java.util.UUID

@OptIn(ExperimentalMaterial3Api::class)
class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val db = StockVisionDatabase.get(this)
        lifecycleScope.launch { seedStarterCategories(db.dao()) }
        setContent {
            MaterialTheme(colorScheme = darkColorScheme()) {
                var showCamera by remember { mutableStateOf(false) }
                var name by remember { mutableStateOf("") }
                var brand by remember { mutableStateOf("") }
                var selectedCategory by remember { mutableStateOf("") }
                var selectedProduct by remember { mutableStateOf<ProductEntity?>(null) }
                var editName by remember { mutableStateOf("") }
                var editBrand by remember { mutableStateOf("") }
                var variantName by remember { mutableStateOf("") }
                var volume by remember { mutableStateOf("") }
                var variantIdForPhoto by remember { mutableStateOf<String?>(null) }
                var captureVariantId by remember { mutableStateOf<String?>(null) }
                var message by remember { mutableStateOf<String?>(null) }
                val products by db.dao().observeProducts().collectAsState(initial = emptyList())
                val categories by db.dao().observeCategories().collectAsState(initial = emptyList())
                val variantsFlow = selectedProduct?.let { db.dao().observeVariants(it.id) } ?: flowOf(emptyList())
                val variants by variantsFlow.collectAsState(initial = emptyList())
                val photoPicker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri: Uri? ->
                    val variantId = variantIdForPhoto
                    if (uri != null && variantId != null) lifecycleScope.launch {
                        try {
                            val (path, hash) = ReferenceImageStore.save(this@MainActivity, uri, variantId)
                            db.dao().insertReferenceImage(ProductReferenceImageEntity(UUID.randomUUID().toString(), variantId, path, null, null, hash))
                            message = "Reference photo saved securely."
                        } catch (e: Exception) { message = e.message ?: "Could not save image" }
                    }
                }
                LaunchedEffect(categories) { if (selectedCategory.isEmpty()) selectedCategory = categories.firstOrNull()?.id.orEmpty() }
                Scaffold(topBar = { TopAppBar(title = { Text("STOCKVISION AI") }) }) { padding ->
                    Column(Modifier.padding(padding).fillMaxSize()) {
                        if (showCamera) { CameraCountScreen(onClose = { showCamera = false }) } else if (selectedProduct == null) {
                            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), horizontalArrangement = Arrangement.End) { Button(onClick = { showCamera = true }) { Text("Count Stock") } }
                            Text("Product Library", style = MaterialTheme.typography.headlineMedium)
                            Text("Local catalogue · reference photos stay on this device", color = MaterialTheme.colorScheme.onSurfaceVariant)
                            Spacer(Modifier.height(16.dp))
                            OutlinedTextField(name, { name = it }, label = { Text("Product name") }, modifier = Modifier.fillMaxWidth())
                            OutlinedTextField(brand, { brand = it }, label = { Text("Brand (optional)") }, modifier = Modifier.fillMaxWidth())
                            var expanded by remember { mutableStateOf(false) }
                            ExposedDropdownMenuBox(expanded, { expanded = !expanded }) {
                                OutlinedTextField(categories.firstOrNull { it.id == selectedCategory }?.name.orEmpty(), {}, readOnly = true, label = { Text("Category") }, trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(expanded) }, modifier = Modifier.menuAnchor().fillMaxWidth())
                                ExposedDropdownMenu(expanded, { expanded = false }) { categories.forEach { c -> DropdownMenuItem(text = { Text(c.name) }, onClick = { selectedCategory = c.id; expanded = false }) } }
                            }
                            Button(onClick = {
                                val c = categories.firstOrNull { it.id == selectedCategory } ?: return@Button
                                lifecycleScope.launch { db.dao().insertProduct(ProductEntity(UUID.randomUUID().toString(), name.trim(), brand.trim().ifBlank { null }, c.id, null, null, null)); name = ""; brand = "" }
                            }, enabled = name.isNotBlank() && selectedCategory.isNotBlank()) { Text("Add product") }
                            Spacer(Modifier.height(18.dp))
                            Text("Products (${products.size})", style = MaterialTheme.typography.titleLarge)
                            LazyColumn { items(products, key = { it.id }) { p -> ListItem(headlineContent = { Text(p.name) }, supportingContent = { Text(p.brand ?: "No brand specified") }, modifier = Modifier.fillMaxWidth(), trailingContent = { TextButton(onClick = { selectedProduct = p; editName = p.name; editBrand = p.brand.orEmpty() }) { Text("Manage") } }) } }
                        } else if (captureVariantId != null) {
                            ReferencePhotoCapture(onCaptured = { bytes ->
                                val targetVariant = captureVariantId
                                if (targetVariant != null) lifecycleScope.launch {
                                    try {
                                        val (path, hash) = ReferenceImageStore.saveBytes(this@MainActivity, bytes, targetVariant)
                                        db.dao().insertReferenceImage(ProductReferenceImageEntity(UUID.randomUUID().toString(), targetVariant, path, null, null, hash))
                                        message = "Learning photo saved. Add more angles; recognition is enabled only when a compatible model supports it."
                                    } catch (e: Exception) { message = e.message ?: "Could not save product photo" }
                                    captureVariantId = null
                                }
                            }, onCancel = { captureVariantId = null })
                        } else {
                            TextButton(onClick = { selectedProduct = null; message = null }) { Text("← Product Library") }
                            Text(selectedProduct!!.name, style = MaterialTheme.typography.headlineMedium)
                            OutlinedTextField(editName, { editName = it }, label = { Text("Product name") }, modifier = Modifier.fillMaxWidth())
                            OutlinedTextField(editBrand, { editBrand = it }, label = { Text("Brand") }, modifier = Modifier.fillMaxWidth())
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                Button(onClick = { lifecycleScope.launch { selectedProduct?.let { db.dao().updateProduct(it.copy(name = editName.trim(), brand = editBrand.trim().ifBlank { null }, updatedAt = System.currentTimeMillis())) }; message = "Product updated." } }, enabled = editName.isNotBlank()) { Text("Save changes") }
                                OutlinedButton(onClick = { lifecycleScope.launch { selectedProduct?.let { db.dao().archiveProduct(it.id) }; selectedProduct = null; message = "Product archived." } }) { Text("Archive") }
                            }
                            HorizontalDivider(Modifier.padding(vertical = 12.dp))
                            Text("Variants", style = MaterialTheme.typography.titleLarge)
                            OutlinedTextField(variantName, { variantName = it }, label = { Text("Variant name (e.g. 330 ml can)") }, modifier = Modifier.fillMaxWidth())
                            OutlinedTextField(volume, { volume = it.filter(Char::isDigit) }, label = { Text("Volume in ml (optional)") }, modifier = Modifier.fillMaxWidth())
                            Button(onClick = {
                                val p = selectedProduct ?: return@Button
                                lifecycleScope.launch { db.dao().insertVariant(ProductVariantEntity(UUID.randomUUID().toString(), p.id, variantName.trim(), volume.toIntOrNull(), null, null)); variantName = ""; volume = ""; message = "Variant added." }
                            }, enabled = variantName.isNotBlank()) { Text("Add variant") }
                            LazyColumn { items(variants, key = { it.id }) { v ->
                                val photos by db.dao().observeImages(v.id).collectAsState(initial = emptyList())
                                Card(Modifier.fillMaxWidth().padding(vertical = 4.dp)) { Column(Modifier.padding(12.dp)) {
                                    Text(v.name, style = MaterialTheme.typography.titleMedium)
                                    Text("${v.volumeMl?.let { "$it ml · " } ?: ""}${photos.size} learning photo(s)", color = MaterialTheme.colorScheme.onSurfaceVariant)
                                    val readiness = when { photos.size < 3 -> "Collect ${3 - photos.size} more photo(s) · aim for 3–5 angles"; else -> "Reference set collected · model validation still required" }
                                    Text(readiness, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.tertiary)
                                    photos.forEach { photo ->
                                        val imageFile = remember(photo.relativePath) { runCatching { ReferenceImageStore.file(this@MainActivity, photo.relativePath) }.getOrNull() }
                                        val bitmap = remember(photo.relativePath) { imageFile?.takeIf { it.isFile }?.let { BitmapFactory.decodeFile(it.absolutePath) } }
                                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                            bitmap?.let { Image(it.asImageBitmap(), contentDescription = "Product reference photo", modifier = Modifier.size(76.dp)) }
                                            Column(Modifier.weight(1f)) {
                                                Text(if (runCatching { ReferenceImageStore.verify(this@MainActivity, photo) }.getOrDefault(false)) "Integrity verified" else "Missing or modified", color = MaterialTheme.colorScheme.onSurfaceVariant)
                                                TextButton(onClick = { lifecycleScope.launch {
                                                    runCatching { ReferenceImageStore.delete(this@MainActivity, photo.relativePath); db.dao().deleteImageRecord(photo.id) }
                                                        .onFailure { message = it.message ?: "Could not delete photo" }
                                                } }) { Text("Delete photo") }
                                            }
                                        }
                                    }
                                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                        Button(onClick = { captureVariantId = v.id }) { Text("Take product photo") }
                                        TextButton(onClick = { variantIdForPhoto = v.id; photoPicker.launch("image/*") }) { Text("Import photo") }
                                    }
                                } }
                            } }
                        }
                        message?.let { Text(it, color = MaterialTheme.colorScheme.primary, modifier = Modifier.padding(top = 8.dp)) }
                    }
                }
            }
        }
    }
}
