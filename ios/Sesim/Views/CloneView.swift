import SwiftUI

// Kısa tutulur: model referansı her adımda yeniden işler, uzun referans konuşmayı yavaşlatır.
private let REF_METIN = "Merhaba, bu benim sesim. Sevdiklerimle konuşmayı çok seviyorum."

struct CloneView: View {
    @EnvironmentObject var vm: AppModel
    @State private var refText = REF_METIN
    @State private var refRecorded = false
    @State private var confirmDelete = false
    @AppStorage("klonIzinOnayi") private var consent = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Kendi sesinle konuş").font(.title2).bold()
                Text("Birkaç saniyelik bir kayıttan, yazdığın her şeyi senin sesine benzeyen bir sesle söyleyen bir \"klon ses\" oluşturulur. Eğitim gerekmez, her şey telefonda çalışır. Klon ses üretmek standart sesten yavaştır; bu yüzden hazır cümleler önceden hazırlanıp saklanır ve anında çalar.")
                    .font(.callout)

                Divider()
                Text("1. Klon modeli").font(.title3).bold()
                Text("Telefon belleği: \(String(format: "%.1f", vm.ramGb)) GB").font(.subheadline).muted()
                ForEach(ClonePack.allCases) { p in
                    Button { vm.selectPack(p) } label: {
                        HStack {
                            Image(systemName: vm.clonePack == p ? "largecircle.fill.circle" : "circle").font(.title3)
                            VStack(alignment: .leading) {
                                Text(p.title).foregroundStyle(.primary)
                                let warn = vm.ramGb < Double(p.minRamGb) ? "  – bu telefon için ağır olabilir" : ""
                                Text("Önerilen bellek: \(p.minRamGb) GB+\(warn)").font(.caption).foregroundStyle(warn.isEmpty ? Color.secondary : Color.red)
                            }
                        }
                    }
                    .buttonStyle(.plain).disabled(vm.downloadProgress != nil)
                }
                if let prog = vm.downloadProgress {
                    Text("İndiriliyor… %\(Int(prog * 100))  (uygulamayı açık tutun)")
                    ProgressView(value: prog)
                    Button("Durdur (sonra kaldığı yerden devam eder)") { vm.cancelDownload() }.buttonStyle(.bordered)
                } else if vm.cloneDownloaded {
                    HStack {
                        Text("✓ İndirildi").foregroundStyle(Theme.accent)
                        Spacer()
                        Button("Modeli sil") { confirmDelete = true }
                    }
                } else {
                    Text("Model: OmniVoice (CC-BY-NC 4.0, yalnızca ticari olmayan kullanım). İndirme Hugging Face'ten yapılır; Wi-Fi önerilir.")
                        .font(.caption).muted()
                    Button { vm.downloadPack() } label: { Text("Modeli indir").font(.title3).frame(maxWidth: .infinity, minHeight: 50) }
                        .buttonStyle(.borderedProminent)
                }

                Divider()
                Text("2. Sesini kaydet").font(.title3).bold()
                Text("Aşağıdaki cümleyi sessiz bir odada, doğal sesinle oku (5–8 saniye). Metni değiştirirsen, okuduğunla aynı olsun.").font(.subheadline)
                Toggle(isOn: $consent) {
                    Text("Bu ses benim, ya da sesi kaydedilen kişi buna açıkça izin verdi. Klon sesi kimseyi taklit etmek ya da yanıltmak için kullanmayacağım.").font(.subheadline)
                }
                TextField("", text: $refText, axis: .vertical).font(.title3).lineLimit(2...4).textFieldStyle(.roundedBorder)
                RecordButton(recording: vm.recording, onStart: { vm.startRefRecording() },
                             onStop: { vm.finishRefRecording(); refRecorded = vm.refRecorded })
                HStack {
                    Button("Kaydı dinle") { vm.playRef() }.buttonStyle(.bordered).disabled(!refRecorded || vm.recording)
                    Button("Klon sesi oluştur") { vm.createCloneVoice(refText) }.buttonStyle(.borderedProminent)
                        .disabled(!consent || !refRecorded || !vm.cloneDownloaded || vm.recording || vm.cloneBusy != nil)
                }
                if let busy = vm.cloneBusy { Text(busy); ProgressView() }

                Divider()
                Text("3. Kullan").font(.title3).bold()
                Toggle("Konuşurken klon sesi kullan", isOn: Binding(get: { vm.useClone }, set: { vm.toggleClone($0) }))
                    .disabled(!(vm.hasCloneVoice && vm.cloneDownloaded))
                Text("Hız ↔ kalite: \(vm.cloneSteps) adım")
                Slider(value: Binding(get: { Double(vm.cloneSteps) }, set: { vm.updateCloneSteps(Int($0)) }), in: 8...32, step: 4)
                Text("Az adım daha hızlı ama daha az net; 16 önerilir. Değiştirirsen hazır cümlelerin yeniden hazırlanması gerekir.").font(.caption).muted()
                if let pg = vm.pregenProgress {
                    Text("Hazır cümleler klon sesle hazırlanıyor: \(pg.done) / \(pg.total)" + (vm.pregenLastSec.map { "  (son cümle \($0) sn sürdü)" } ?? ""))
                    ProgressView(value: Double(pg.done), total: Double(max(pg.total, 1)))
                    Text("Uygulama açık kalmalı (açıkken ekran kapanmaz). Uygulamadan çıkarsan hazırlık durur; geri dönünce yeniden başlatabilirsin. Hazır olanlar Konuş ekranında 🎙 ile işaretlenir.")
                        .font(.caption).muted()
                    Button("Durdur") { vm.stopPregen() }.buttonStyle(.bordered)
                } else {
                    Button("Hazır cümleleri klon sesle hazırla") { vm.pregenPhrases() }.buttonStyle(.bordered)
                        .disabled(!(vm.hasCloneVoice && vm.cloneDownloaded))
                }
                HStack {
                    Button("Klonu dene") { vm.speak("Merhaba, bu benim klon sesim. Nasıl olmuş?") }.buttonStyle(.borderedProminent)
                        .disabled(!vm.useClone || vm.speaking)
                    if vm.hasCloneVoice { Button("Klon sesi sil", role: .destructive) { vm.deleteCloneVoice() } }
                }
                Divider()
                Text("Klon ses yalnızca sesin sahibinin izniyle ve onun iletişimi için kullanılmalıdır. Tüm işlemler telefonda yapılır; kayıtlar hiçbir yere gönderilmez.")
                    .font(.caption).muted()
            }
            .padding(16)
        }
        .onAppear { refRecorded = vm.refRecorded }
        .alert("Model silinsin mi?", isPresented: $confirmDelete) {
            Button("Sil", role: .destructive) { vm.deletePack() }
            Button("Vazgeç", role: .cancel) {}
        } message: { Text("\(vm.clonePack.title) paketi telefondan silinecek; tekrar kullanmak için yeniden indirmeniz gerekir. Klon ses kaydınız silinmez.") }
    }
}
