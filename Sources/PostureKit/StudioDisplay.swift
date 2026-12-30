// Le branchement du Studio Display, qui active et coupe la surveillance.
import AppKit

/// Dit quoi faire quand l'écran change : rien tant qu'il reste branché ou débranché, pour qu'un
/// réglage à la main tienne jusqu'au prochain branchement, relance de l'app comprise.
struct DisplayRule {
    static func isStudioDisplay(_ name: String) -> Bool { name.contains("Studio Display") }

    /// `known` est le dernier état vu, nil au tout premier lancement.
    static func change(connected: Bool, known: Bool?) -> Bool? { connected == known ? nil : connected }
}

final class StudioDisplay {
    /// Un écran disparaît puis revient quand le Mac se réveille : seul un état stable compte.
    private static let settling: TimeInterval = 3

    /// Appelé une fois l'état stable, au démarrage puis à chaque changement d'écrans.
    var onSettled: ((Bool) -> Void)?
    private var timer: Timer?

    static var connected: Bool {
        NSScreen.screens.contains { DisplayRule.isStudioDisplay($0.localizedName) }
    }

    func start() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // L'écran a pu être débranché pendant la veille, où l'état n'est pas lu.
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(screensChanged),
            name: NSWorkspace.screensDidWakeNotification, object: nil)
        screensChanged()
    }

    @objc private func screensChanged() {
        timer?.invalidate()
        let next = Timer(timeInterval: Self.settling, repeats: false) { [weak self] _ in
            guard CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { return }
            self?.onSettled?(Self.connected)
        }
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }
}
