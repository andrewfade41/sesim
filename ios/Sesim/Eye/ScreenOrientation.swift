import UIKit

/// iPhone'da uygulama dikeydir; yalnızca Göz Modu yatay açılabilir. iPad her yöne döner.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        ScreenOrientation.isPhone ? ScreenOrientation.mask : .all
    }
}

@MainActor
enum ScreenOrientation {
    static var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    fileprivate(set) static var mask: UIInterfaceOrientationMask = .portrait

    private static var scene: UIWindowScene? {
        UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
    }
    static var isLandscape: Bool { scene?.interfaceOrientation.isLandscape ?? false }

    /// Telefonun döndürme kilidi açık olsa da ekranı çevirir.
    static func set(landscape: Bool) { apply(landscape ? .landscape : .portrait) }

    /// Göz ayarı ekranın o anki duruşuna göre yapılır; kullanım boyunca ters yatay duruşa da dönmesin.
    static func lockCurrent() {
        switch scene?.interfaceOrientation {
        case .landscapeLeft: apply(.landscapeLeft)
        case .landscapeRight: apply(.landscapeRight)
        default: apply(.portrait)
        }
    }

    private static func apply(_ m: UIInterfaceOrientationMask) {
        guard isPhone, mask != m, let scene else { return }
        mask = m
        for w in scene.windows {
            var vc = w.rootViewController
            while let v = vc { v.setNeedsUpdateOfSupportedInterfaceOrientations(); vc = v.presentedViewController }
        }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: m)) { print("Ekran döndürülemedi: \($0.localizedDescription)") }
    }
}
