import SwiftUI

struct ClipsView: View {
    @EnvironmentObject var vm: AppModel
    @State private var label = ""
    @State private var toDelete: Clip?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Kendi gerçek sesinle ifadeler kaydet: \"Seni seviyorum\", isimler, gülme… Bunlar olduğu gibi çalınır.")
            TextField("Ad (boş bırakırsan kayıttan sonra sorulur)", text: $label)
                .font(.title3).textFieldStyle(.roundedBorder).submitLabel(.done)
            RecordButton(recording: vm.recording, onStart: { vm.startClip() }, onStop: { vm.finishClip(label); label = "" })
            List {
                ForEach(vm.clips) { c in
                    HStack {
                        Button { vm.playClip(c) } label: {
                            Label(c.label, systemImage: "play.fill").font(.title3).frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                        }
                        .buttonStyle(.borderless)
                        Button { vm.askClipName(c) } label: { Image(systemName: "pencil") }.buttonStyle(.borderless)
                            .accessibilityLabel("Adını değiştir")
                        Button { toDelete = c } label: { Image(systemName: "trash") }.buttonStyle(.borderless).tint(.red)
                            .accessibilityLabel("Sil")
                    }
                }
            }
            .listStyle(.plain)
        }
        .padding(12)
        .sheet(item: Binding(get: { vm.clipToName }, set: { if $0 == nil { vm.dismissClipName() } })) { c in
            ClipNameSheet(clip: c)
        }
        .alert("Kayıt silinsin mi?", isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } })) {
            Button("Sil", role: .destructive) { if let c = toDelete { vm.removeClip(c) } }
            Button("Vazgeç", role: .cancel) {}
        } message: { Text("\"\(toDelete?.label ?? "")\" kalıcı olarak silinecek. Bu geri alınamaz.") }
    }
}

private struct ClipNameSheet: View {
    @EnvironmentObject var vm: AppModel
    let clip: Clip
    @State private var name = ""
    @State private var edited = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("Ad", text: Binding(get: { name }, set: { name = $0; edited = true }))
                    .font(.title3).submitLabel(.done).onSubmit { vm.renameClip(clip, name) }
                if vm.clipNameSuggestion != nil && !edited {
                    Text("Konuşmandan önerildi; istersen değiştir.").font(.footnote).muted()
                }
                Button { vm.playClip(clip) } label: { Label("Kaydı dinle", systemImage: "play.fill") }
            }
            .navigationTitle("Kayda ad ver").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { vm.dismissClipName() } }
                ToolbarItem(placement: .confirmationAction) { Button("Kaydet") { vm.renameClip(clip, name) } }
            }
        }
        .presentationDetents([.medium])
        .onAppear { name = clip.label }
        // Konuşmadan çıkarılan öneri gelince, kullanıcı henüz yazmadıysa kutuya koy.
        .onChange(of: vm.clipNameSuggestion) { s in if let s, !edited { name = s } }
    }
}
