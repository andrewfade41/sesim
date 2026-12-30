import Foundation

/// Ses bankasının sunucuda eğitilmesi (Android AppViewModel'deki "Sunucuda ses eğitimi" bölümünün karşılığı).
extension AppModel {
    /// Yarım kalan yüklemenin aynı baytlarla sürmesi için gönderilen zip saklanır.
    private var pendingZip: URL { store.support.appendingPathComponent("egitim_gonderim.zip") }

    func bankBytes() -> Int {
        sentences.indices.reduce(0) { sum, i in
            sum + ((try? FileManager.default.attributesOfItem(atPath: store.bankFile(i).path)[.size] as? Int) ?? 0)
        }
    }

    func refreshRights() {
        let t = training
        Task { if let r = try? await t.rights() { trainRights = r } }
    }

    func refreshTraining() {
        guard let id = training.jobId else { trainStatus = nil; return }
        let t = training
        Task {
            do { trainStatus = try await t.status(id) } catch TrainingError.notFound {
                t.jobId = nil; trainStatus = nil; try? FileManager.default.removeItem(at: pendingZip)
            } catch {}
        }
    }

    /// Ses bankasını gönderir (yarım kalmışsa kaldığı yerden sürdürür) ve eğitimi başlatır.
    func sendBankToServer() {
        guard trainBusy == nil else { return }
        trainBusy = "upload"; trainProgress = 0; trainCancel.value = false
        let t = training, zipURL = pendingZip, done = bankDoneCount(), cancel = trainCancel
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        Task {
            do {
                var id = t.jobId
                let existing: TrainingStatus? = if let id { try? await t.status(id) } else { nil }
                if let e = existing, ["sirada", "egitiliyor"].contains(e.state) { throw TrainingError.server("Önceki eğitim hâlâ sürüyor") }
                if existing?.state != "yukleniyor" || !FileManager.default.fileExists(atPath: zipURL.path) {
                    if let e = existing { try? await t.delete(e.id) }
                    let zip = try await exportZip(includeClips: false)
                    try? FileManager.default.removeItem(at: zipURL)
                    try FileManager.default.moveItem(at: zip, to: zipURL)
                    let size = (try FileManager.default.attributesOfItem(atPath: zipURL.path)[.size] as? Int) ?? 0
                    let files = sentences.indices.map { store.bankFile($0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
                    let fp = await Task.detached { VoiceTraining.fingerprint(files) }.value
                    id = try await t.create(size: size, sentences: done, version: version, fingerprint: fp)
                }
                try await t.upload(id!, zip: zipURL,
                                   progress: { p in Task { @MainActor in self.trainProgress = p } },
                                   cancelled: { cancel.value })
                try? FileManager.default.removeItem(at: zipURL)
                trainStatus = try await t.status(id!)
                refreshRights()
                message = "Kayıtların gönderildi. Sesin hazırlanıyor."
            } catch is CancellationError {
                refreshTraining()
            } catch let e as TrainingError {
                message = e.localizedDescription
                refreshTraining()
            } catch {
                message = "Gönderilemedi: bağlantı kesildi. Tekrar deneyebilirsin; kaldığı yerden sürer."
                refreshTraining()
            }
            trainBusy = nil
        }
    }

    func cancelUpload() { trainCancel.value = true }

    /// Hata veren eğitimi yeniden başlatır; kayıtlar sunucuda yoksa baştan gönderir.
    func retryTraining() {
        guard let id = trainStatus?.id, trainBusy == nil else { return }
        let t = training
        Task {
            do { trainStatus = try await t.retry(id); message = "Eğitim yeniden başlatıldı." } catch { sendBankToServer() }
        }
    }

    /// Hazır modeli indirir, kurar, etkin ses yapar ve sunucudaki kopyayı siler.
    func installTrainedVoice() {
        guard let id = trainStatus?.id, trainBusy == nil else { return }
        trainBusy = "download"
        let t = training, m = models
        Task {
            do {
                let zip = try await t.download(id)
                let folder = try await Task.detached { try m.importZip(zip) }.value
                try? FileManager.default.removeItem(at: zip)
                let name = suggestModelName()
                store.setModelName(folder, name); store.activeModel = folder
                refreshModels(); loadModel()
                message = "\"\(name)\" kuruldu ve seçildi. Ayarlar'dan değiştirebilirsin."
                trainStatus = nil
                try? await t.delete(id)
            } catch {
                message = "İndirilemedi: \(error.localizedDescription). Tekrar dene."
            }
            trainBusy = nil
        }
    }

    /// Sunucudaki işi ve tüm kopyaları siler.
    func deleteTraining() {
        guard let id = training.jobId else { return }
        trainCancel.value = true
        let t = training
        Task {
            do {
                try await t.delete(id)
                trainStatus = nil; try? FileManager.default.removeItem(at: pendingZip)
                refreshRights()
                message = "Sunucudaki kayıtların silindi."
            } catch { message = "Silinemedi: \(error.localizedDescription)" }
        }
    }
}
