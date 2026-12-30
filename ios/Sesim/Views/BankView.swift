import MessageUI
import SwiftUI

/// İlk model için gereken en az kayıt sayısı (liste 450 cümleye kadar kaydetmeye izin verir).
let BANK_MIN = 145
/// Kayıtların model eğitimi için gönderildiği adres.
let DEV_EMAIL = "destek@boralabs.app"

struct BankView: View {
    @EnvironmentObject var vm: AppModel
    @State private var exporting = false
    @State private var confirmDelete = false
    @State private var confirmEmail = false
    @State private var confirmServer = false
    @State private var showSupport = false
    @State private var share: ShareItem?
    @State private var mail: MailDraft?

    var body: some View {
        let _ = vm.bankVersion
        let done = vm.bankDoneCount()
        let currentDone = vm.bankDone(vm.bankIndex)
        let total = vm.sentences.count
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if vm.sentences.isEmpty { Text("Cümle listesi boş.") } else {
                    Text("Ses modeli eğitimi için cümleleri sakin ve doğal bir sesle oku.")
                    Text("\(done) / \(total) cümle kaydedildi").font(.headline)
                    ProgressView(value: Double(done), total: Double(max(total, 1)))

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Cümle \(vm.bankIndex + 1)" + (currentDone ? "  ✓ kaydedildi" : "")).muted()
                        Text(vm.sentences[vm.bankIndex]).font(.system(size: 30, weight: .medium))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                    .background(currentDone ? Theme.card : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))

                    RecordButton(recording: vm.recording, onStart: { vm.startBank() }, onStop: { vm.finishBank() })
                    HStack(spacing: 8) {
                        navButton("◀ Geri") { vm.goBank(vm.bankIndex - 1) }.disabled(vm.recording)
                        navButton("Dinle") { vm.playBank() }.disabled(!currentDone || vm.recording)
                        navButton("İleri ▶") { vm.goBank(vm.bankIndex + 1) }.disabled(vm.recording)
                    }
                    HStack {
                        Button("Sıradaki kaydedilmemiş") { vm.nextUnrecorded() }.buttonStyle(.bordered).disabled(vm.recording)
                        Spacer()
                        Button("Bu kaydı sil") { confirmDelete = true }.disabled(!currentDone || vm.recording)
                    }

                    Text("İpuçları").bold().padding(.top, 8)
                    Text("• Sessiz bir oda; telefon ağızdan 20–30 cm uzakta ve hep aynı yerde.\n• Başlat'a bas, yarım saniye bekle, cümleyi oku, yarım saniye bekle, bitir.\n• Takılırsan aynı cümleyi yeniden kaydet; eskisinin yerine geçer.\n• Yorulmadan bırak. Her gün biraz kaydetmek en iyisi.")
                        .font(.callout)
                    Divider().padding(.vertical, 6)
                    Text("Ses modelin").font(.title3).bold()
                    let unlocked = done >= BANK_MIN
                    Text(!unlocked ? "\(BANK_MIN - done) cümle daha kaydedince kayıtlarını gönderip kendi ses modelini isteyebilirsin."
                         : done < total ? "İlk model için yeterli kayıt var. Gönderebilirsin; \(total) cümleye tamamlayınca tekrar gönderirsen sesin daha doğal olur."
                         : "Tüm \(total) cümle tamam! Tekrar gönder; model bu kayıtlarla yenilenir.")
                        .font(.callout)
                    if vm.trainStatus != nil || vm.trainBusy == "upload" {
                        TrainingCard(onSend: { confirmServer = true })
                    } else {
                        let noRights = (vm.trainRights?.left ?? 1) <= 0
                        Button { confirmServer = true } label: {
                            Text("☁  Sesimi oluştur").font(.title3.bold()).frame(maxWidth: .infinity, minHeight: 58)
                        }
                        .buttonStyle(.borderedProminent).disabled(!unlocked || exporting || vm.recording || noRights)
                        if let r = vm.trainRights {
                            Text(noRights ? "Bu telefonun ses oluşturma hakkı doldu. Yeni bir hak için destek@boralabs.app adresine yaz ve şu kodu belirt: \(r.code)"
                                 : "Kalan ses oluşturma hakkın: \(r.left) / \(r.limit) · ücretsiz")
                                .font(noRights ? .callout : .callout.weight(.medium))
                        }
                        Button("💚  Sesim'e destek ol") { showSupport = true }
                        Text("Kayıtların güvenli bir sunucuya gönderilir, sesin birkaç saatte hazırlanır ve buradan tek dokunuşla telefonuna kurulur. Her telefona 2 ücretsiz hak verilir: ilkini \(BANK_MIN) cümlede, ikincisini \(total) cümleyi tamamlayınca kullanmanı öneririz.")
                            .font(.footnote).muted()
                    }
                    Button { confirmEmail = true } label: {
                        Text(exporting ? "Paketleniyor…" : "✉  E-postayla gönder").font(.title3).frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.bordered).disabled(!unlocked || exporting || vm.recording)
                    Button {
                        exporting = true
                        Task {
                            do { share = ShareItem(url: try await vm.exportZip()) } catch { vm.message = "Paketlenemedi: \(error.localizedDescription)" }
                            exporting = false
                        }
                    } label: { Text("⬇  Zip olarak indir / yedekle").font(.title3).frame(maxWidth: .infinity, minHeight: 50) }
                    .buttonStyle(.bordered).disabled(!unlocked || exporting || vm.recording)
                    Text("Zip, ses bankasını (wavs/ + metadata.csv) içerir; yedekte Kayıtlarım da bulunur. Model bu dosyayla eğitilir. Kayıtlar Dosyalar uygulamasında \"Sesim\" klasöründe de görünür.")
                        .font(.footnote).muted()
                }
            }
            .padding(12)
        }
        .sheet(item: $share) { s in ShareSheet(items: [s.url]) }
        .sheet(isPresented: $showSupport) {
            NavigationStack {
                ScrollView { SupportCard().padding() }
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Kapat") { showSupport = false } } }
            }
        }
        .sheet(item: $mail) { m in MailView(draft: m) { mail = nil } }
        // Ekran açıkken sunucudaki eğitimi yarım dakikada bir yokla
        .task(id: vm.trainStatus?.state) {
            while ["sirada", "egitiliyor"].contains(vm.trainStatus?.state ?? "") {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if Task.isCancelled { break }
                vm.refreshTraining()
            }
        }
        .alert("Sesin oluşturulsun mu?", isPresented: $confirmServer) {
            Button("Gönder") { vm.sendBankToServer() }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Ne olacak: \(done) cümlelik ses kaydın Sesim'in eğitim sunucusuna (Cloudflare) gönderilecek ve bir GPU sunucusunda (Modal, ABD) yalnızca senin ses modelini eğitmek için kullanılacak. Eğitim 2–3 saat sürer; hazır olunca bu ekranda \"Sesimi kur\" düğmesi çıkar.\n\nHakların: Her telefonun 2 ücretsiz ses oluşturma hakkı vardır\(vm.trainRights.map { "; bu gönderimle \($0.left - 1) hakkın kalacak" } ?? ""). \(done < vm.sentences.count ? "Daha doğal bir ses için \(vm.sentences.count) cümleyi tamamlayıp sonra göndermeyi de seçebilirsin. " : "")Eğitim bizim tarafımızda başarısız olursa hakkın geri verilir.\n\n• Kayıtların model hazır olunca hemen silinir.\n• Model, sen indirince sunucudan silinir; indirmezsen en geç 30 günde silinir.\n• Kayıtlarım'daki kişisel kayıtların gönderilmez.\n• İstediğin an \"Sunucudan sil\" ile her şeyi silebilirsin.\n\nGönderim yaklaşık \(Int((Double(vm.bankBytes()) / 1e6).rounded())) MB; mümkünse Wi-Fi kullan ve gönderim bitene kadar Sesim'i açık tut. Eğitim birkaç saat sürer.")
        }
        .alert("Kayıtlar gönderilsin mi?", isPresented: $confirmEmail) {
            Button("Gönder") { sendMail(done: done) }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("\(done) cümlelik ses kaydın, e-posta uygulaman açılarak \(DEV_EMAIL) adresine gönderilecek. Kayıtlar yalnızca senin ses modelini eğitmek için kullanılır; model hazır olunca sana geri gönderilir. Kayıtlarım'daki kişisel kayıtların gönderilmez.\n\nDosya büyükse Mail onu iCloud bağlantısı (Mail Drop) olarak göndermeyi önerebilir.")
        }
        .alert("Kayıt silinsin mi?", isPresented: $confirmDelete) {
            Button("Sil", role: .destructive) { vm.deleteBank() }
            Button("Vazgeç", role: .cancel) {}
        } message: { Text("Cümle \(vm.bankIndex + 1) kaydı kalıcı olarak silinecek.") }
    }

    private func navButton(_ t: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(t).font(.title3).lineLimit(1).frame(maxWidth: .infinity, minHeight: 50) }.buttonStyle(.bordered)
    }

    private func sendMail(done: Int) {
        exporting = true
        Task {
            defer { exporting = false }
            do {
                let zip = try await vm.exportZip(includeClips: false)
                let mb = Double((try? FileManager.default.attributesOfItem(atPath: zip.path)[.size] as? Int) ?? 0) / 1e6
                let body = "Merhaba,\n\nSesim ses bankası kayıtlarım ekte (\(done) cümle, \(String(format: "%.1f", mb)) MB). Ses modelimi hazırlayabilir misiniz?\n"
                if MFMailComposeViewController.canSendMail() {
                    mail = MailDraft(subject: "Sesim ses bankası – \(done) cümle", body: body, attachment: zip)
                } else {
                    // Mail uygulaması kurulu değilse: paylaşım ekranıyla Gmail vb. üzerinden gönderilir.
                    vm.message = "Alıcı: \(DEV_EMAIL)"
                    share = ShareItem(url: zip)
                }
            } catch { vm.message = "Paketlenemedi: \(error.localizedDescription)" }
        }
    }
}

struct TrainingCard: View {
    @EnvironmentObject var vm: AppModel
    let onSend: () -> Void
    @State private var confirmDelete = false

    var body: some View {
        let job = vm.trainStatus
        let uploading = vm.trainBusy == "upload", downloading = vm.trainBusy == "download"
        let state = uploading ? "yukleniyor" : (job?.state ?? "")
        VStack(alignment: .leading, spacing: 10) {
            switch state {
            case "yukleniyor":
                Text(uploading ? "Kayıtların gönderiliyor…" : "Gönderim yarım kaldı").font(.title3.bold())
                if uploading {
                    ProgressView(value: vm.trainProgress)
                    Text("%\(Int(vm.trainProgress * 100)) · Sesim'i açık tut.").muted()
                    Button("Duraklat") { vm.cancelUpload() }
                } else {
                    Text("Bağlantı kesildi ya da uygulama kapandı. Kaldığı yerden sürdürebilirsin.")
                    Button { vm.sendBankToServer() } label: { Text("Gönderime devam et").font(.title3).frame(maxWidth: .infinity, minHeight: 50) }
                        .buttonStyle(.borderedProminent)
                }
            case "sirada", "egitiliyor":
                Text(state == "sirada" ? "Sırada bekliyor" : "Sesin hazırlanıyor").font(.title3.bold())
                ProgressView(value: job?.progress ?? 0)
                Text([job?.message.isEmpty == false ? job?.message : nil, remaining(job?.minutesLeft)].compactMap { $0 }.joined(separator: " · ")).muted()
                Text("Uygulamayı kapatabilirsin. Hazır olunca bu ekranda \"Sesimi kur\" düğmesi çıkar.").font(.callout)
                Button("Durumu yenile") { vm.refreshTraining() }
            case "hazir":
                Text("Sesin hazır! 🎉").font(.title2.bold())
                if downloading {
                    ProgressView()
                    Text("İndiriliyor ve kuruluyor…").muted()
                } else {
                    Text("Telefonuna kurulunca Konuş ekranı senin sesinle konuşur. Sunucudaki kopya silinir.")
                    Button { vm.installTrainedVoice() } label: {
                        Text("⬇  Sesimi kur" + (job?.modelBytes.map { " (\(Int((Double($0) / 1e6).rounded())) MB)" } ?? ""))
                            .font(.title3).frame(maxWidth: .infinity, minHeight: 54)
                    }.buttonStyle(.borderedProminent)
                }
            case "hata":
                Text("Sesin hazırlanamadı").font(.title3.bold())
                Text(job?.message.isEmpty == false ? job!.message : "Bir sorun oldu.")
                Button { vm.retryTraining() } label: { Text("Yeniden dene").font(.title3).frame(maxWidth: .infinity, minHeight: 50) }
                    .buttonStyle(.borderedProminent)
            default:
                Text("Durum alınıyor…")
            }
            if !uploading && !downloading && job != nil {
                Button("Sunucudan sil", role: .destructive) { confirmDelete = true }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        .background(state == "hazir" ? Theme.card : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        .alert("Sunucudan silinsin mi?", isPresented: $confirmDelete) {
            Button("Sil", role: .destructive) { vm.deleteTraining() }
            Button("Vazgeç", role: .cancel) {}
        } message: { Text("Sunucudaki kayıtların ve (hazırsa) ses modelin silinir; süren eğitim de iptal edilir. Telefonundaki kayıtların durur.") }
    }

    private func remaining(_ m: Int?) -> String? {
        guard let m else { return nil }
        return m >= 90 ? "yaklaşık \((m + 30) / 60) saat kaldı" : "yaklaşık \(m) dakika kaldı"
    }
}

struct MailDraft: Identifiable { let id = UUID(); let subject: String; let body: String; let attachment: URL }

struct MailView: UIViewControllerRepresentable {
    let draft: MailDraft
    let onDone: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDone) }
    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let vc = MFMailComposeViewController()
        vc.mailComposeDelegate = context.coordinator
        vc.setToRecipients([DEV_EMAIL]); vc.setSubject(draft.subject); vc.setMessageBody(draft.body, isHTML: false)
        if let d = try? Data(contentsOf: draft.attachment) { vc.addAttachmentData(d, mimeType: "application/zip", fileName: draft.attachment.lastPathComponent) }
        return vc
    }
    func updateUIViewController(_ vc: MFMailComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let onDone: () -> Void
        init(_ f: @escaping () -> Void) { onDone = f }
        func mailComposeController(_ c: MFMailComposeViewController, didFinishWith r: MFMailComposeResult, error: Error?) { onDone() }
    }
}
