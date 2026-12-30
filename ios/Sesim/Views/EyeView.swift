import SwiftUI

/// Göz Modu: dört büyük kutudan birini bakarak ya da göz kırparak söyletir.
struct EyeView: View {
    @EnvironmentObject var vm: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var eye = EyeController()
    /// Konuşma hatası: ana ekrandaki bildirim bu ekranın altında kaldığı için burada gösterilir.
    @State private var speechError: String?
    @AppStorage("gozYontem") private var method = EyeMethod.gaze
    @AppStorage("gozBekleme") private var dwell = 1.5
    @AppStorage("gozTarama") private var scanStep = 2.0
    @AppStorage("gozYatay") private var landscape = false
    @AppStorage("gozKutu") private var count = 4

    /// Hazır cümlelerin ilk dördü (ya da ikisi); azsa temel sözlerle tamamlanır.
    private var boxes: [String] {
        let base = ["Evet", "Hayır", "Teşekkür ederim", "Lütfen bekle"]
        return Array((vm.phrases + base.filter { !vm.phrases.contains($0) }).prefix(count))
    }

    /// Kutularda o an yazan sözler. Bakarak dört cümlede önce ikililer, sonra seçilen ikilinin içi.
    private var labels: [[String]] {
        guard method == .gaze, count == 4 else { return boxes.map { [$0] } }
        if let g = eye.group { return boxes[(g * 2)..<(g * 2 + 2)].map { [$0] } }
        return [Array(boxes[0..<2]), Array(boxes[2..<4])]
    }

    var body: some View {
        Group { if eye.phase == .setup { setup } else { session } }
            .background(Color(.systemBackground).ignoresSafeArea())
            .onChange(of: vm.speaking) { eye.setSpeaking($0) }
            .onReceive(vm.$message) { if let m = $0, eye.phase != .setup { speechError = m } }
            .onChange(of: scenePhase) { eye.setActive($0 == .active) }
            .onAppear { ScreenOrientation.set(landscape: landscape) }
            .onChange(of: landscape) { ScreenOrientation.set(landscape: $0) }
            .onChange(of: eye.phase == .setup) { if $0 { ScreenOrientation.set(landscape: landscape) } else { ScreenOrientation.lockCurrent() } }
            .onDisappear { eye.finish(); ScreenOrientation.set(landscape: false) }
            .alert("Kamera izni gerekli", isPresented: $eye.cameraDenied) {
                Button("Ayarları aç") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
                Button("Vazgeç", role: .cancel) {}
            } message: { Text("Göz Modu için Ayarlar → Sesim → Kamera iznini aç.") }
    }

    // MARK: Başlangıç (yakını dokunarak ayarlar)

    private var setup: some View {
        NavigationStack {
            Form {
                if let n = eye.notice { Section { Text(n).foregroundStyle(.red) } }
                Section {
                    Picker("Seçme yöntemi", selection: $method) {
                        Text("Bakarak").tag(EyeMethod.gaze)
                        Text("Göz kırparak").tag(EyeMethod.blink)
                    }
                    .pickerStyle(.segmented)
                    if method == .gaze {
                        Text("Kutunun kenarındaki noktaya bakıp beklersin, Sesim cümleyi söyler. Başlarken kısa bir ayar yapılır: sırayla çıkan noktalara bak.").font(.callout)
                        Stepper("Bakma süresi: \(String(format: "%.1f", dwell)) sn", value: $dwell, in: 0.8...4, step: 0.1)
                    } else {
                        Text("Kutular sırayla yanar. İstediğin kutu yanınca gözlerini yaklaşık 1 saniye kapatıp aç. Kısa kırpmalar sayılmaz.").font(.callout)
                        Stepper("Sıra hızı: \(String(format: "%.1f", scanStep)) sn", value: $scanStep, in: 1...6, step: 0.5)
                    }
                } header: { Text("Seçme yöntemi") }
                Section {
                    Picker("Cümle sayısı", selection: $count) {
                        Text("2 cümle").tag(2)
                        Text("4 cümle").tag(4)
                    }
                    .pickerStyle(.segmented)
                    Text("Hazır cümlelerin ilk ikisi ya da dördü gösterilir. Bakarak seçerken dört cümle iki adımdadır: önce cümlenin olduğu tarafa, sonra cümleye bakarsın.").font(.callout)
                } header: { Text("Cümle sayısı") }
                if ScreenOrientation.isPhone {
                    Section {
                        Picker("Telefonun duruşu", selection: $landscape) {
                            Text("Dikey").tag(false)
                            Text("Yatay").tag(true)
                        }
                        .pickerStyle(.segmented)
                        Text("Bakarak seçerken Yatay daha iyi ayırır.").font(.callout)
                    } header: { Text("Telefonun duruşu") }
                }
                Section {
                    Text("• Telefonu sabitle; yüzden 30–40 cm uzakta, göz hizasında dursun.\n• Yüz aydınlık olsun, arkadan ışık gelmesin.\n• Telefon ya da baş yer değiştirirse ayarı yeniden yap.").font(.callout)
                } header: { Text("İyi çalışması için") }
                Section {
                    Button { start() } label: { Text("Başla").font(.title2.bold()).frame(maxWidth: .infinity, minHeight: 56) }
                        .buttonStyle(.borderedProminent).disabled(!vm.ready || !EyeController.isSupported)
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                } footer: {
                    Text(EyeController.isSupported
                         ? "Deneme özelliğidir; acil durumda tek iletişim yolu olarak güvenme. Kamera görüntüsü yalnızca telefonda işlenir; kaydedilmez, gönderilmez."
                         : "Bu cihaz yüz takibini desteklemediği için Göz Modu kullanılamıyor.")
                }
            }
            .navigationTitle("Göz Modu").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Kapat") { dismiss() } }
                // Yatay telefonda alttaki düğme ekranın dışında kalıyor.
                if ScreenOrientation.isPhone && landscape {
                    ToolbarItem(placement: .confirmationAction) { Button("Başla") { start() }.disabled(!vm.ready || !EyeController.isSupported) }
                }
            }
        }
    }

    private func start() {
        let list = boxes
        speechError = nil
        eye.dwell = dwell; eye.scanStep = scanStep
        eye.onSelect = { [vm] i in speechError = nil; vm.speak(list[i]) }
        eye.begin(method, count: list.count)
    }

    // MARK: Kullanım

    /// Bakılacak noktalar ekranın dış köşelerindedir: araları ne kadar açıksa bakış o kadar kolay ayrılır.
    /// Durum satırı ortadadır; oraya bakmak hiçbir kutuyu seçmez, göz orada dinlenebilir.
    private var session: some View {
        VStack(spacing: 12) {
            GeometryReader { g in
                let wide = g.size.width > g.size.height
                Group {
                    if count == 4 && method == .blink {
                        VStack(spacing: 8) { HStack(spacing: 20) { box(0, .topLeading); box(1, .topTrailing) }; bar
                            HStack(spacing: 20) { box(2, .bottomLeading); box(3, .bottomTrailing) } }
                    } else if wide {
                        VStack(spacing: 8) { bar; HStack(spacing: 60) { box(0, .leading); box(1, .trailing) } }
                    } else {
                        VStack(spacing: 40) { box(0, .top); bar; box(1, .bottom) }
                    }
                }
                // Ayar bu yerleşime göre yapıldı; ekran dönünce geçersiz kalır.
                .onChange(of: g.size) { _ in if eye.phase != .setup, method == .gaze { eye.finish(notice: "Ekran döndü. Göz ayarını yeniden yapmak için Başla'ya dokun.") } }
                #if targetEnvironment(simulator)
                .contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance: 0)
                    .onChanged { eye.source.look = CGPoint(x: $0.location.x / g.size.width, y: $0.location.y / g.size.height) }
                    .onEnded { _ in eye.source.look = nil })
                .onChange(of: eye.phase) { simulateCalibration($0, wide) }
                .onAppear { simulateCalibration(eye.phase, wide) }
                #endif
            }
            #if targetEnvironment(simulator)
            Text("Simülatör: gözü kapatmak için basılı tut").font(.footnote).frame(maxWidth: .infinity, minHeight: 36).background(Theme.warm)
                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in eye.source.closed = true }.onEnded { _ in eye.source.closed = false })
            #endif
        }
        .padding(12)
    }

    private var bar: some View {
        // Yazı ortada durur: okurken göz bir kutunun noktasına yaklaşmasın.
        ZStack(alignment: .trailing) {
            Text(status).font(.headline).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center)
                .padding(.horizontal, 92).frame(maxWidth: .infinity)
            Button("Durdur") { vm.stopAll(); eye.finish() }.buttonStyle(.bordered).font(.headline)
        }
        .frame(height: 44)
    }

    #if targetEnvironment(simulator)
    private func simulateCalibration(_ p: EyeController.Phase, _ wide: Bool) {
        guard case .calibrating(_, let i) = p else { eye.source.look = nil; return }
        if wide { eye.source.look = CGPoint(x: i == 0 ? 0.05 : 0.95, y: 0.5) }
        else { eye.source.look = CGPoint(x: 0.5, y: i == 0 ? 0.07 : 0.93) }
    }
    #endif

    private var status: String {
        if !eye.faceVisible { return "Yüzünü göremiyorum. Telefonu yüzüne çevir." }
        if case .calibrating(let i, _) = eye.phase { return "Ayar \(i + 1)/4: noktaya bak" }
        if vm.speaking { return "Söylüyor…" }
        if let speechError { return "Ses çalınamadı: \(speechError)" }
        if method == .gaze, eye.lost { return "Bakışını bulamıyorum. Başın oynadıysa Durdur'a dokunup ayarı yenile." }
        if method == .gaze, eye.group != nil { return "Önce ortaya, sonra cümlenin noktasına bak. Beklersen başa döner." }
        return method == .gaze ? "Kutunun noktasına bak, dinlenmek için ortaya bak" : (eye.eyesClosed ? "Gözlerin kapalı…" : "Kutu yanınca gözlerini 1 sn kapat")
    }

    private func box(_ i: Int, _ corner: Alignment) -> some View {
        let calibrating: Int? = { if case .calibrating(_, let c) = eye.phase { return c } else { return nil } }()
        let chosen = eye.selected == i, lit = calibrating == nil && eye.target == i
        return GeometryReader { g in
            // Alçak kutuda (yatay telefon) nokta yazının yanında, yüksek kutuda üstünde ya da altında kalır.
            let low = g.size.height < 180
            let side = low || corner == .leading || corner == .trailing
            ZStack {
                RoundedRectangle(cornerRadius: 24).fill(chosen ? Theme.accent : Theme.card)
                RoundedRectangle(cornerRadius: 24).strokeBorder(Theme.accent, lineWidth: lit ? 8 : 0)
                if calibrating == nil {
                    let lines = labels[i]
                    VStack(spacing: 10) {
                        ForEach(lines.indices, id: \.self) { n in
                            // Çizgi iki ayrı cümle olduğunu gösterir.
                            if n > 0 { Rectangle().fill(Theme.accent.opacity(0.4)).frame(height: 2) }
                            Text(lines[n]).frame(maxHeight: .infinity)
                        }
                    }
                    .font(.system(size: fontSize(lines, g.size.width - (side ? 88 : 0), g.size.height), weight: .bold)).minimumScaleFactor(0.5)
                        .multilineTextAlignment(.center).foregroundStyle(chosen ? .white : Theme.onCard).padding(.horizontal, side ? 56 : 12).padding(.vertical, side ? 4 : 52)
                }
                // Ayarda ve kullanımda aynı yerde duran bakış noktası.
                if calibrating == nil || calibrating == i {
                    dot(active: calibrating == i || (lit && !chosen), on: chosen)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: corner).padding(14)
                }
            }
        }
        .opacity(calibrating == nil || calibrating == i ? 1 : 0.35)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(labels[i].joined(separator: ", "))
    }

    /// En uzun kelime bölünmeden sığsın; iPad'de yazı da büyüsün.
    private func fontSize(_ t: [String], _ width: CGFloat, _ height: CGFloat) -> CGFloat {
        let longest = t.joined(separator: " ").split(whereSeparator: \.isWhitespace).map(\.count).max() ?? 1
        return min(72, width * 0.2, height * (t.count > 1 ? 0.15 : 0.32), (width - 24) / (CGFloat(longest) * 0.66))
    }

    private func dot(active: Bool, on chosen: Bool) -> some View {
        let color = chosen ? Color.white : Theme.accent
        return ZStack {
            if active {
                Circle().stroke(color.opacity(0.25), lineWidth: 7)
                Circle().trim(from: 0, to: eye.progress).stroke(color, style: StrokeStyle(lineWidth: 7, lineCap: .round)).rotationEffect(.degrees(-90))
            }
            Circle().fill(color).frame(width: 14, height: 14)
        }
        .frame(width: 40, height: 40)
    }
}
