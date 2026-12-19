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
    func savePhoto(_ data:Data,_ variantId:String) { do { let saved=try ReferenceImageStore.save(data,variantId:variantId); try db.addReferenceImage(variantId:variantId,path:saved.path,sha256:saved.sha256); reload() } catch { self.error=error.localizedDescription } }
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
    init() {
        do { let url=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true); let database=try LocalDatabase(appSupport:url); _model=StateObject(wrappedValue:CatalogueModel(db:database)) }
        catch { fatalError("Secure local database initialization failed: \(error)") }
    }
    var body:some View {
        NavigationStack {
            Group {
                if let product=model.selectedProduct {
                    Form {
                        Section("Product details") {
                            TextField("Product name",text:$editName); TextField("Brand",text:$editBrand)
                            Button("Save changes") { model.update(product,editName,editBrand) }.disabled(editName.trimmingCharacters(in:.whitespaces).isEmpty)
                            Button("Archive product",role:.destructive) { model.archive(product) }
                        }
                        Section("Add variant") {
                            TextField("Variant (e.g. 330 ml can)",text:$variantName)
                            TextField("Volume in ml (optional)",text:$volume).keyboardType(.numberPad)
                            Button("Add variant") { model.addVariant(variantName,Int(volume)); variantName=""; volume="" }.disabled(variantName.trimmingCharacters(in:.whitespaces).isEmpty)
                        }
                        Section("Variants & reference photos") {
                            ForEach(model.variants) { variant in
                                VStack(alignment:.leading,spacing:8) {
                                    Text(variant.name).font(.headline)
                                    Text("\(variant.volumeMl.map { "\($0) ml · " } ?? "")\(model.photoCount(variant.id)) learning photo(s)").foregroundStyle(.secondary)
                                    Text(model.photoCount(variant.id) < 3 ? "Add \(3 - model.photoCount(variant.id)) more photo(s); aim for 3–5 different angles." : "Reference set collected · recognition still needs model validation.")
                                        .font(.caption).foregroundStyle(.secondary)
                                    ForEach(model.photos(variant.id)) { photo in
                                        HStack {
                                            if let docs=try? FileManager.default.url(for:.documentDirectory,in:.userDomainMask,appropriateFor:nil,create:false), let url=try? ReferenceImageStore.safeURL(relativePath:photo.relativePath,documentsDirectory:docs), let image=UIImage(contentsOfFile:url.path) {
                                                Image(uiImage:image).resizable().scaledToFill().frame(width:64,height:64).clipShape(RoundedRectangle(cornerRadius:8))
                                            }
                                            VStack(alignment:.leading) {
                                                Text("Reference image")
                                                Text(model.verifyPhoto(photo) ? "Integrity verified" : "Missing or modified").font(.caption).foregroundStyle(model.verifyPhoto(photo) ? .green : .red)
                                            }
                                            Spacer()
                                            Button("Delete",role:.destructive) { model.deletePhoto(photo) }
                                        }
                                    }
                                    Button { cameraVariantId=variant.id } label: { Label("Take product photo",systemImage:"camera") }
                                    PhotosPicker("Import existing photo",selection:$photoItem,matching:.images).onChange(of:photoItem) { _, item in
                                        Task { if let data=try? await item?.loadTransferable(type:Data.self) { await MainActor.run { model.savePhoto(data,variant.id); photoItem=nil } } }
                                    }
                                }.padding(.vertical,4)
                            }
                        }
                        Button("← Product Library") { model.selectedProduct=nil }
                    }.navigationTitle(product.name)
                } else {
                    Form {
                        Section("New product") {
                            TextField("Product name",text:$name); TextField("Brand (optional)",text:$brand)
                            Picker("Category",selection:$categoryId) { ForEach(model.categories) { c in Text(c.name).tag(c.id) } }
                            Button("Add product") { model.add(name,brand.isEmpty ? nil:brand,categoryId); name=""; brand="" }.disabled(name.trimmingCharacters(in:.whitespaces).isEmpty || categoryId.isEmpty)
                        }
                        Section("Products (\(model.products.count))") {
                            ForEach(model.products) { p in Button { model.select(p); editName=p.name; editBrand=p.brand ?? "" } label: { VStack(alignment:.leading) { Text(p.name).font(.headline); Text(p.brand ?? "No brand specified").foregroundStyle(.secondary) } } }
                        }
                    }.navigationTitle("STOCKVISION AI").task { if categoryId.isEmpty { categoryId=model.categories.first?.id ?? "" } }
                }
            }
            .alert("STOCKVISION AI",isPresented:Binding(get:{model.error != nil},set:{if !$0 {model.error=nil}})) { Button("OK",role:.cancel) { model.error=nil } } message: { Text(model.error ?? "") }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(destination: CameraCountView(db: model.db)) {
                    Label("Count Stock", systemImage: "camera")
                }
            }
        }
        .sheet(isPresented: Binding(get:{cameraVariantId != nil},set:{if !$0 {cameraVariantId=nil}})) {
            if let variantId=cameraVariantId {
                NativeReferenceCamera { image in
                    if let data=image.jpegData(compressionQuality:0.92) { model.savePhoto(data,variantId); cameraVariantId=nil }
                }
                .ignoresSafeArea()
            }
        }
        .preferredColorScheme(.dark)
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
