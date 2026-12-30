import SwiftUI
import UIKit

@main
struct SesimApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var vm = AppModel()
    /// "acik" (varsayılan), "koyu" ya da "sistem".
    @AppStorage("gorunum") private var appearance = "acik"

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(vm)
                .tint(Theme.accent)
                .preferredColorScheme(appearance == "koyu" ? .dark : appearance == "sistem" ? nil : .light)
                // Uygulama açıkken ekran kararmasın / kilitlenmesin (iletişim anında kesilmesin).
                .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        }
    }
}

enum Theme {
    /// Android ile aynı yeşil; koyu temada biraz açık tonu (üzerindeki beyaz yazı okunur kalır).
    static let accent = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0x3F/255, green: 0x92/255, blue: 0x80/255, alpha: 1)
        : UIColor(red: 0x2E/255, green: 0x6B/255, blue: 0x5E/255, alpha: 1) })
    static let card = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0x1F/255, green: 0x4F/255, blue: 0x45/255, alpha: 1)
        : UIColor(red: 0xCD/255, green: 0xE8/255, blue: 0xE0/255, alpha: 1) })
    static let onCard = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0xD5/255, green: 0xEE/255, blue: 0xE7/255, alpha: 1)
        : UIColor(red: 0x0B/255, green: 0x2B/255, blue: 0x24/255, alpha: 1) })
    static let warm = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0x4A/255, green: 0x3B/255, blue: 0x12/255, alpha: 1)
        : UIColor(red: 0xFF/255, green: 0xF3/255, blue: 0xE0/255, alpha: 1) })
    static let record = Color(red: 0x8A/255, green: 0x5A/255, blue: 0x44/255)
}

enum Tab: Int, CaseIterable {
    case konus, kayitlar, banka, klon, ayarlar
    var title: String { ["Konuş", "Kayıtlarım", "Ses Bankası", "Klon Ses", "Ayarlar"][rawValue] }
    var icon: String { ["play.fill", "heart.fill", "list.bullet", "face.smiling", "gearshape.fill"][rawValue] }
}

struct RootView: View {
    @EnvironmentObject var vm: AppModel
    @State private var tab: Tab = .konus
    @State private var tourStep: Int = -1
    @State private var toast: String?

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { t in
                    NavigationStack { screen(t).navigationTitle(t.title).navigationBarTitleDisplayMode(.inline) }
                        .tabItem { Label(t.title, systemImage: t.icon) }
                        .tag(t)
                }
            }
            if let toast {
                Text(toast)
                    .font(.body).foregroundStyle(.white)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 16).padding(.bottom, 70)
                    .transition(.opacity)
                    .onTapGesture { self.toast = nil }
            }
            if tour.indices.contains(tourStep) {
                TourOverlay(step: tourStep,
                            onBack: { tourStep -= 1 },
                            onNext: { if tourStep == tour.count - 1 { endTour() } else { tourStep += 1 } },
                            onSkip: endTour)
            }
        }
        .onAppear { if !vm.tourSeen { tourStep = 0 } }
        .onChange(of: tourStep) { s in if tour.indices.contains(s) { tab = tour[s].tab } }
        .onChange(of: vm.message) { m in
            guard let m else { return }
            withAnimation { toast = m }
            vm.message = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if toast == m { withAnimation { toast = nil } } }
        }
    }

    private func endTour() { tourStep = -1; vm.tourSeen = true; tab = .konus }

    @ViewBuilder private func screen(_ t: Tab) -> some View {
        switch t {
        case .konus: SpeakView()
        case .kayitlar: ClipsView()
        case .banka: BankView()
        case .klon: CloneView()
        case .ayarlar: SettingsView(onShowTour: { tourStep = 0 })
        }
    }
}

// MARK: - Ortak parçalar

struct RecordButton: View {
    let recording: Bool
    let onStart: () -> Void
    let onStop: () -> Void
    @State private var micDenied = false

    var body: some View {
        Button {
            if recording { onStop() } else { AudioSession.requestMic { ok in if ok { onStart() } else { micDenied = true } } }
        } label: {
            Text(recording ? "■  Kaydı bitir" : "●  Kaydı başlat")
                .font(.system(size: 24, weight: .bold)).frame(maxWidth: .infinity, minHeight: 64)
        }
        .buttonStyle(.borderedProminent)
        .tint(recording ? Color(red: 0xC6/255, green: 0x28/255, blue: 0x28/255) : Theme.record)
        .alert("Mikrofon izni gerekli", isPresented: $micDenied) {
            Button("Ayarları aç") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
            Button("Vazgeç", role: .cancel) {}
        } message: { Text("Kayıt yapmak için Ayarlar → Sesim → Mikrofon iznini aç.") }
    }
}

/// UIKit paylaşım ekranı (Dosyalar'a kaydet, WhatsApp, Mail…).
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct ShareItem: Identifiable { let id = UUID(); let url: URL }

extension View {
    func muted() -> some View { foregroundStyle(.secondary) }
}

func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}
