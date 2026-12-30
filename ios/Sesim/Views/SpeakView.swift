import SwiftUI

struct SpeakView: View {
    @EnvironmentObject var vm: AppModel
    @State private var text = ""
    @FocusState private var focused: Bool
    @State private var rendering = false
    @State private var share: ShareItem?
    @State private var selected: String?
    @State private var lastLength = 0
    @State private var eyeMode = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !vm.ready {
                Text(vm.status).foregroundStyle(.red)
                ProgressView().frame(maxWidth: .infinity)
            }
            if let busy = vm.cloneBusy { Text(busy); ProgressView().frame(maxWidth: .infinity) }
            if vm.useClone {
                Text("🎙 Klon ses açık  (🎙 işaretli cümleler anında çalar)").font(.subheadline).foregroundStyle(Theme.accent)
            }
            if let pg = vm.pregenProgress {
                Text("Hazır cümleler klon sesle hazırlanıyor: \(pg.done) / \(pg.total)"
                     + (vm.pregenLastSec.map { "  (son cümle \($0) sn)" } ?? "") + ". Uygulamayı açık tut.")
                    .font(.footnote).muted()
            }
            if let w = vm.cloneWaiting { waitingCard(w) }

            // Uzun metin yapıştırılınca alan büyüyüp düğmeleri ekrandan itmesin: en fazla 5 satır, içinde kaydırılır.
            HStack(alignment: .top) {
                TextField("Söylemek istediğini yaz…", text: $text, axis: .vertical)
                    .font(.system(size: 26))
                    .lineLimit(3...5)
                    .focused($focused)
                    .submitLabel(.done)
                    .onChange(of: text) { v in
                        // Klavyedeki "Bitti" yeni satır eklemesin, klavyeyi kapatsın;
                        // yapıştırılan metindeki satır sonları boşluk olsun (kelimeler birleşmesin).
                        defer { lastLength = text.count }
                        guard v.contains("\n") else { return }
                        let typedDone = v.count == lastLength + 1 && v.filter({ $0 == "\n" }).count == 1
                        var clean = v.replacingOccurrences(of: "\\s*\\n\\s*", with: " ", options: .regularExpression)
                        if typedDone { clean = clean.trimmingCharacters(in: .whitespaces); focused = false }
                        text = clean
                    }
                if focused {
                    Button { focused = false } label: { Image(systemName: "keyboard.chevron.compact.down").font(.title2) }
                        .accessibilityLabel("Klavyeyi kapat")
                }
            }
            .padding(12)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(focused ? Theme.accent : Color.secondary.opacity(0.5), lineWidth: focused ? 2 : 1))

            HStack(spacing: 8) {
                Button {
                    focused = false
                    if vm.speaking { vm.stopAll() } else { vm.speak(text) }
                } label: {
                    Text(vm.speaking ? "■  Durdur" : "▶  Konuş").font(.system(size: 26, weight: .bold)).frame(maxWidth: .infinity, minHeight: 64)
                }
                .buttonStyle(.borderedProminent).tint(vm.speaking ? .red : Theme.accent)
                .disabled(!vm.ready)

                Button { focused = false; vm.addPhrase(text) } label: { Text("+ Sakla").font(.title3).frame(minHeight: 64) }
                    .buttonStyle(.bordered)
                Button {
                    focused = false; rendering = true
                    Task {
                        do { share = ShareItem(url: try await vm.renderSpeech(text)) } catch { vm.message = error.localizedDescription }
                        rendering = false
                    }
                } label: { Group { if rendering { ProgressView() } else { Image(systemName: "square.and.arrow.down") } }.font(.title2).frame(minHeight: 64) }
                    .buttonStyle(.bordered)
                    .disabled(!vm.ready || rendering || text.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityLabel("Sesi kaydet ya da gönder")
                Button { text = "" } label: { Image(systemName: "xmark").font(.title2).frame(minHeight: 64) }
                    .buttonStyle(.bordered).accessibilityLabel("Temizle")
            }

            Text("Hazır cümleler  (silmek ya da öne almak için basılı tut)").font(.subheadline).muted().padding(.top, 4)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 8)], spacing: 8) {
                    ForEach(vm.phrases, id: \.self) { p in
                        Button { focused = false; vm.speak(p) } label: {
                            ZStack(alignment: .topTrailing) {
                                Text(p).font(.system(size: 20, weight: .medium)).multilineTextAlignment(.center)
                                    .foregroundStyle(Theme.onCard)
                                    .frame(maxWidth: .infinity, minHeight: 76).padding(10)
                                if vm.isCloneCached(p) { Text("🎙").font(.caption).padding(6) }
                            }
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .simultaneousGesture(LongPressGesture().onEnded { _ in selected = p })
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .padding(12)
        .contentShape(Rectangle())
        .onTapGesture { focused = false }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { focused = false; eyeMode = true } label: { HStack(spacing: 4) { Image(systemName: "eye"); Text("Göz Modu") } }
            }
        }
        .fullScreenCover(isPresented: $eyeMode) { EyeView() }
        .sheet(item: $share) { s in ShareSheet(items: [s.url]).presentationDetents([.medium, .large]) }
        .confirmationDialog(selected ?? "", isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }), titleVisibility: .visible) {
            if let p = selected {
                Button("Öne al") { vm.movePhraseUp(p) }
                Button("Sil", role: .destructive) { vm.removePhrase(p) }
                Button("Vazgeç", role: .cancel) {}
            }
        } message: { Text("Bu cümleyle ne yapalım?") }
    }

    private func waitingCard(_ w: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Klon sesle hazırlanıyor… (telefona göre birkaç saniye–1 dk)").bold()
            Text("\"\(w)\"").lineLimit(2)
            ProgressView()
            Button { vm.speakWaitingNow() } label: { Text("Beklemeden standart sesle söyle").font(.title3).frame(maxWidth: .infinity, minHeight: 50) }
                .buttonStyle(.borderedProminent)
            Text("Klon kaydı yine de tamamlanıp saklanır; bir dahaki sefere anında çalar.").font(.caption).muted()
        }
        .padding(12).background(Theme.warm, in: RoundedRectangle(cornerRadius: 12))
    }
}
