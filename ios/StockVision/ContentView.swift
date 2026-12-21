import SwiftUI
import PhotosUI

@MainActor final class CatalogueModel: ObservableObject {
    @Published var categories:[Category] = []
    @Published var products:[Product] = []
    @Published var variants:[ProductVariant] = []
    @Published var selectedProduct:Product?
    @Published var error:String?
    let db:LocalDatabase
    init(db:LocalDatabase) { self.db=db; do { try db.seedCategories(); reload() } catch { self.error=error.localizedDescription } }
    func reload() { do { categories=try db.categories(); products=try db.products(); if let p=selectedProduct { variants=try db.variants(productId:p.id) } } catch { self.error=error.localizedDescription } }
    func add(_ name:String,_ brand:String?,_ category:String) { do { try db.addProduct(name:name,brand:brand,categoryId:category); reload() } catch { self.error=error.localizedDescription } }
    func select(_ product:Product) { selectedProduct=product; do { variants=try db.variants(productId:product.id) } catch { self.error=error.localizedDescription } }
    func update(_ product:Product,_ name:String,_ brand:String) { do { try db.updateProduct(id:product.id,name:name,brand:brand.isEmpty ? nil:brand); reload(); if let updated=products.first(where:{$0.id==product.id}) { selectedProduct=updated } } catch { self.error=error.localizedDescription } }
    func archive(_ product:Product) { do { try db.archiveProduct(id:product.id); selectedProduct=nil; reload() } catch { self.error=error.localizedDescription } }
    func addVariant(_ name:String,_ volume:Int?) { guard let p=selectedProduct else { return }; do { try db.addVariant(productId:p.id,name:name,volumeMl:volume); reload() } catch { self.error=error.localizedDescription } }
    func savePhoto(_ data:Data,_ variantId:String,angle:String? = nil,lighting:String? = nil) { do { let saved=try ReferenceImageStore.save(data,variantId:variantId); try db.addReferenceImage(variantId:variantId,path:saved.path,sha256:saved.sha256,viewAngle:angle,lighting:lighting); reload() } catch { self.error=error.localizedDescription } }
    func photoCount(_ variantId:String)->Int { (try? db.imageCount(variantId:variantId)) ?? 0 }
    func photos(_ variantId:String)->[ProductReferenceImage] { (try? db.referenceImages(variantId:variantId)) ?? [] }
    func deletePhoto(_ photo:ProductReferenceImage) {
        do { let path=try db.deleteReferenceImage(id:photo.id); if let path { let docs=try FileManager.default.url(for:.documentDirectory,in:.userDomainMask,appropriateFor:nil,create:true); try ReferenceImageStore.delete(relativePath:path,documentsDirectory:docs) }; reload() }
        catch { errorMessage(error) }
    }
    private func errorMessage(_ error:Error) { self.error=error.localizedDescription }
    func verifyPhoto(_ photo:ProductReferenceImage)->Bool {
        do { let docs=try FileManager.default.url(for:.documentDirectory,in:.userDomainMask,appropriateFor:nil,create:true); return try db.verifyReferenceImage(photo,documentsDirectory:docs) } catch { return false }
    }
}

struct ContentView:View {
    @StateObject private var model:CatalogueModel
    @State private var name=""
    @State private var brand=""
    @State private var categoryId=""
    @State private var editName=""
    @State private var editBrand=""
    @State private var variantName=""
    @State private var volume=""
    @State private var photoItem:PhotosPickerItem?
    @State private var cameraVariantId:String?
    @State private var cameraAngle = "front"
    @State private var captureAngle = "front"
    @State private var captureLighting = "normal"
    let refreshToken:Int
    init(db:LocalDatabase,refreshToken:Int = 0) { self.refreshToken=refreshToken; _model=StateObject(wrappedValue:CatalogueModel(db:db)) }
    var body:some View {
        NavigationStack {
            Group {
                if let product=model.selectedProduct {
                    Form {
                        Section(tr("Product details")) {
                            TextField(tr("Product name"),text:$editName); TextField(tr("Brand"),text:$editBrand)
                            Button(tr("Save changes")) { model.update(product,editName,editBrand) }.disabled(editName.trimmingCharacters(in:.whitespaces).isEmpty)
                            Button(tr("Archive product"),role:.destructive) { model.archive(product) }
                        }
                        Section(tr("Add variant")) {
                            TextField(tr("Variant (e.g. 330 ml can)"),text:$variantName)
                            TextField(tr("Volume in ml (optional)"),text:$volume).keyboardType(.numberPad)
                            Button(tr("Add variant")) { model.addVariant(variantName,Int(volume)); variantName=""; volume="" }.disabled(variantName.trimmingCharacters(in:.whitespaces).isEmpty)
                        }
                        Section(tr("Variants & reference photos")) {
                            ForEach(model.variants) { variant in
                                VStack(alignment:.leading,spacing:8) {
                                    Text(variant.name).font(.headline)
                                    Text("\(variant.volumeMl.map { "\($0) ml · " } ?? "")" + tr("%d learning photo(s)", model.photoCount(variant.id))).foregroundStyle(.secondary)
                                    Text(model.photoCount(variant.id) < 3 ? "Add \(3 - model.photoCount(variant.id)) more photo(s); aim for 3–5 different angles." : "Reference set collected · recognition still needs model validation.")
                                        .font(.caption).foregroundStyle(.secondary)
                                    ForEach(model.photos(variant.id)) { photo in
                                        HStack {
                                            if let docs=try? FileManager.default.url(for:.documentDirectory,in:.userDomainMask,appropriateFor:nil,create:false), let url=try? ReferenceImageStore.safeURL(relativePath:photo.relativePath,documentsDirectory:docs), let image=UIImage(contentsOfFile:url.path) {
                                                Image(uiImage:image).resizable().scaledToFill().frame(width:64,height:64).clipShape(RoundedRectangle(cornerRadius:8))
                                            }
                                            VStack(alignment:.leading) {
                                                Text("\(photo.viewAngle?.capitalized ?? tr("Reference image")) · \(photo.lighting ?? "unknown")")
                                                Text(model.verifyPhoto(photo) ? "Integrity verified" : "Missing or modified").font(.caption).foregroundStyle(model.verifyPhoto(photo) ? .green : .red)
                                            }
                                            Spacer()
                                            Button(tr("Delete"),role:.destructive) { model.deletePhoto(photo) }
                                        }
                                    }
                                    VStack(alignment:.leading,spacing:8) {
                                        Text("GUIDED PRODUCT CAPTURE").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                        Text("Capture the same SKU from different sides. Keep the whole package visible, avoid glare, and use a plain background.").font(.caption).foregroundStyle(.secondary)
                                        Picker("View angle",selection:$cameraAngle) {
                                            Text("Front").tag("front")
                                            Text("Back").tag("back")
                                            Text("Left side").tag("left")
                                            Text("Right side").tag("right")
                                            Text("Top").tag("top")
                                            Text("Angled").tag("angled")
                                        }
                                        Picker("Lighting",selection:$captureLighting) {
                                            Text("Normal indoor").tag("normal")
                                            Text("Bright").tag("bright")
                                            Text("Low light").tag("low")
                                        }
                                        HStack {
                                            Label("Front: \(model.photos(variant.id).filter{$0.viewAngle == "front"}.count)",systemImage:"checkmark.circle")
                                            Label("Sides: \(model.photos(variant.id).filter{$0.viewAngle == "left" || $0.viewAngle == "right"}.count)",systemImage:"checkmark.circle")
                                        }.font(.caption).foregroundStyle(.secondary)
                                        Button { captureAngle=cameraAngle; cameraVariantId=variant.id } label: { Label("Capture \(cameraAngle.capitalized) photo",systemImage:"camera") }
                                        PhotosPicker("Import existing photo",selection:$photoItem,matching:.images).onChange(of:photoItem) { _, item in
                                            Task { if let data=try? await item?.loadTransferable(type:Data.self) { await MainActor.run { model.savePhoto(data,variant.id,angle:"imported",lighting:"unknown"); photoItem=nil } } }
                                        }
                                    }
                                }.padding(.vertical,4)
                            }
                        }
                        Button(tr("← Product Library")) { model.selectedProduct=nil }
                    }.svScreen().navigationTitle(product.name)
                } else {
                    Form {
                        Section(tr("New product")) {
                            TextField(tr("Product name"),text:$name); TextField(tr("Brand (optional)"),text:$brand)
                            Picker(tr("Category"),selection:$categoryId) { ForEach(model.categories) { c in Text(c.name).tag(c.id) } }
                            Button(tr("Add product")) { model.add(name,brand.isEmpty ? nil:brand,categoryId); name=""; brand="" }.disabled(name.trimmingCharacters(in:.whitespaces).isEmpty || categoryId.isEmpty)
                        }
                        Section("\(tr("Products")) (\(model.products.count))") {
                            ForEach(model.products) { p in Button { model.select(p); editName=p.name; editBrand=p.brand ?? "" } label: { VStack(alignment:.leading) { Text(p.name).font(.headline); Text(p.brand ?? "No brand specified").foregroundStyle(.secondary) } } }
                        }
                    }.svScreen().navigationTitle(tr("Products")).task { if categoryId.isEmpty { categoryId=model.categories.first?.id ?? "" } }
                }
            }
            .onChange(of:refreshToken) { _, _ in model.reload() }
            .alert("STOCKVISION GO",isPresented:Binding(get:{model.error != nil},set:{if !$0 {model.error=nil}})) { Button(tr("OK"),role:.cancel) { model.error=nil } } message: { Text(model.error ?? "") }
        }
        .sheet(isPresented: Binding(get:{cameraVariantId != nil},set:{if !$0 {cameraVariantId=nil}})) {
            if let variantId=cameraVariantId {
                NativeReferenceCamera { image in
                    if let data=image.jpegData(compressionQuality:0.92) { model.savePhoto(data,variantId,angle:captureAngle,lighting:captureLighting); cameraVariantId=nil }
                }
                .ignoresSafeArea()
            }
        }
    }
}


/// Uses the native iOS camera for in-app product enrollment; the caller persists the image privately.
private struct NativeReferenceCamera: UIViewControllerRepresentable {
    let onCapture: (UIImage) -> Void
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker=UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.cameraCaptureMode = .photo
        picker.delegate=context.coordinator
        return picker
    }
    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onCapture:onCapture) }
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onCapture:(UIImage)->Void
        init(onCapture:@escaping (UIImage)->Void) { self.onCapture=onCapture }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info:[UIImagePickerController.InfoKey:Any]) {
            if let image=info[.originalImage] as? UIImage { onCapture(image) }
            picker.dismiss(animated:true)
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { picker.dismiss(animated:true) }
    }
}
