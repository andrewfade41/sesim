import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var vm: AppModel
    let onShowTour: () -> Void
    @State private var picking = false
    @State private var pendingURL: URL?
    @State private var newName = ""
    @State private var renaming: (folder: String, name: String)?
    @State private var renameText = ""
    @State private var deleting: (folder: String, name: String)?

    @AppStorage("gorunum") private var appearance = "acik"

    var body: some View {
        Form {
            Section {
                Text("Konuşma hızı: \(String(format: "%.1f", vm.speed))×").font(.title3).bold()
                Slider(value: Binding(get: { Double(vm.speed) }, set: { vm.updateSpeed(Float($0)) }), in: 0.6...2.0, step: 0.1)
                Button("Hızı dene") { vm.speak("Merhaba, bu benim sesim. Konuşma hızı böyle.") }.disabled(!vm.ready)
            }
            Section {
                Text("Görünüm").font(.title3).bold()
                Picker("Görünüm", selection: $appearance) {
                    Text("Açık").tag("acik")
                    Text("Koyu").tag("koyu")
                    Text("Sistem").tag("sistem")
                }
                .pickerStyle(.segmented)
            }
            Section {
                Text("Durum: \(vm.status)").font(.subheadline).muted()
                modelRow(nil, "Varsayılan Türkçe ses (Fahrettin)")
                ForEach(vm.customModels, id: \.folder) { m in modelRow(m.folder, m.name) }
                Button("Ses modeli içe aktar (.zip)") { picking = true }.disabled(!vm.ready)
            } header: { Text("Ses modeli") } footer: {
                Text("Ses bankası kayıtlarınla eğitilen model hazır olduğunda (.onnx + tokens.txt içeren zip) buradan yükle ve bir ad ver. Yenilenmiş bir model gelirse onu da yükleyip eskisini silebilirsin. Konuşma ve metinler yalnızca telefonda işlenir. İnternet yalnızca isteğe bağlı klon modelini indirmek, (sen \"Sesimi oluştur\" dersen) ses bankanı eğitime göndermek ve destekçi listesini göstermek için kullanılır.")
            }
            Section { SupportCard().padding(.vertical, 6) }
            Section { SupportersSection().padding(.vertical, 6) }
            Section { Button("Tanıtım turunu yeniden göster", action: onShowTour) }
            Section {
                Text("Varsayılan ses: Piper tr_TR \"fahrettin\" (CC0). Konuşma motoru: sherpa-onnx (Apache-2.0). Ses klonlama: OmniVoice modeli (Han Zhu ve ark., CC-BY-NC 4.0; GGUF: Serveurperso), omnivoice.cpp ve ggml (MIT).")
                    .font(.caption).muted()
                Link("Gizlilik politikası", destination: URL(string: "https://boralabs.app/sesim/gizlilik/")!)
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.zip]) { r in
            if case .success(let url) = r { newName = vm.suggestModelName(); pendingURL = url }
        }
        .alert("Ses modeline ad ver", isPresented: Binding(get: { pendingURL != nil }, set: { if !$0 { pendingURL = nil } })) {
            TextField("Ad", text: $newName)
            Button("İçe aktar") { if let u = pendingURL { vm.importModel(u, name: newName) } }
            Button("Vazgeç", role: .cancel) {}
        }
        .alert("Adını değiştir", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Ad", text: $renameText)
            Button("Kaydet") { if let m = renaming { vm.renameModel(m.folder, renameText) } }
            Button("Vazgeç", role: .cancel) {}
        }
        .alert("\"\(deleting?.name ?? "")\" silinsin mi?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Sil", role: .destructive) { if let m = deleting { vm.deleteModel(m.folder) } }
            Button("Vazgeç", role: .cancel) {}
        } message: { Text("Bu ses modeli telefondan silinecek. Tekrar kullanmak için zip dosyasını yeniden içe aktarman gerekir.") }
    }

    private func modelRow(_ folder: String?, _ name: String) -> some View {
        HStack {
            Button { vm.selectModel(folder) } label: {
                HStack {
                    Image(systemName: vm.activeModel == folder ? "largecircle.fill.circle" : "circle")
                    Text(name).foregroundStyle(.primary)
                    Spacer()
                }
            }
            .buttonStyle(.borderless).disabled(!vm.ready)
            if let folder {
                Button { renameText = name; renaming = (folder, name) } label: { Image(systemName: "pencil") }.buttonStyle(.borderless)
                Button { deleting = (folder, name) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).tint(.red).disabled(!vm.ready)
            }
        }
    }
}
