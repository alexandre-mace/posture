// Posture : prévient quand on s'affaisse devant l'écran. La caméra s'allume une à deux secondes
// toutes les 30 s (réglable), Vision lit la place du visage et des épaules sur le Mac, et l'outil compare à
// une posture de référence enregistrée une fois. Aucune image n'est gardée.
// Le module sert l'app autonome et l'app Tray, qui regroupe les outils sous une seule icône.
import AppKit
import AVFoundation
import OSLog

let log = Logger(subsystem: "local.posture", category: "posture")

/// L'outil, sans élément de barre des menus : l'app qui l'accueille ajoute `menuItems()` à son menu.
public final class PostureTool: NSObject {
    /// Sans clavier ni souris depuis ce temps, on n'est sans doute plus devant l'écran.
    private static let idleLimit: TimeInterval = 180
    private static let frames = 5
    private static let calibrationFrames = 15
    private static let delays: [(seconds: TimeInterval, title: String)] = [
        (15, "Toutes les 15 secondes"), (30, "Toutes les 30 secondes"), (60, "Toutes les minutes"),
        (120, "Toutes les 2 minutes"), (300, "Toutes les 5 minutes"),
    ]

    private enum Status: Equatable {
        case waiting, calibrating, good(Date), bad(Issue), absent, paused(String), noCamera, denied
    }

    /// Appelé quand l'outil est activé ou coupé, et quand la posture change.
    public var onChange: (() -> Void)?
    /// La caméra réglée par l'app qui accueille l'outil. Quand elle est fournie, l'outil n'affiche
    /// plus son propre choix : deux réglages de caméra dans un même menu se confondent.
    public var hostCameraID: (() -> String?)?
    private let camera = SnapshotCamera()
    private let alert = AlertPanel()
    private var watch = SlouchWatch()
    private var timer: Timer?
    private var status = Status.waiting { didSet { if status != oldValue { onChange?() } } }
    /// Le domaine de l'app autonome, pour que les réglages soient les mêmes dans les deux apps.
    private let defaults = UserDefaults(suiteName: "local.posture") ?? .standard

    /// Coupé par défaut : la caméra ne s'allume que si on l'a demandé.
    public private(set) var enabled: Bool {
        get { defaults.bool(forKey: "enabled") }
        set { defaults.set(newValue, forKey: "enabled") }
    }

    /// Vrai quand la mauvaise posture est confirmée.
    public var slouching: Bool { enabled && watch.slouching }

    public override init() {
        super.init()
        let saved = defaults.double(forKey: "delay")
        if Self.delays.contains(where: { $0.seconds == saved }) { watch.delay = saved }
    }

    public func start() {
        if enabled { schedule(after: 2) }
    }

    public func toggle() {
        enabled.toggle()
        watch.reset()
        status = .waiting
        if enabled {
            requestAccess { [weak self] in self?.check() }
        } else {
            timer?.invalidate()
            alert.hide()
        }
        onChange?()
    }

    public var subtitle: String {
        guard enabled else { return "Prévenir quand je m'affaisse" }
        return switch status {
        case .waiting: "Première vérification…"
        case .calibrating: "Enregistrement de ta posture…"
        case .good(let date): "Bien droit à \(date.formatted(date: .omitted, time: .shortened))"
        case .bad(let issue): issue.title
        case .absent: "Personne devant la caméra"
        case .paused(let reason): "En pause : \(reason)"
        case .noCamera: "Aucune caméra disponible"
        case .denied: "Pas d'accès à la caméra"
        }
    }

    // MARK: - Vérification

    private func schedule(after delay: TimeInterval) {
        timer?.invalidate()
        guard enabled else { return }
        let next = Timer(timeInterval: delay, repeats: false) { [weak self] _ in self?.check() }
        // Une marge laisse macOS grouper les réveils du processeur.
        next.tolerance = delay / 10
        // En mode commun : sinon la vérification attend la fermeture du menu.
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    private func check() {
        guard enabled, !camera.isCapturing, status != .calibrating else { return }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            status = .denied
            return schedule(after: SlouchWatch.normalDelay)
        }
        guard let device = selectedCamera() else {
            status = .noCamera
            return schedule(after: SlouchWatch.normalDelay)
        }
        if let reason = pauseReason(device) {
            watch.reset()
            status = .paused(reason)
            return schedule(after: SlouchWatch.normalDelay)
        }
        guard let baseline = baseline(for: device) else { return calibrate() }

        camera.capture(device, frames: Self.frames) { [weak self] readings in
            guard let self, self.enabled, self.status != .calibrating else { return }
            self.judge(Reading.median(readings), baseline)
            self.schedule(after: self.watch.nextDelay)
        }
    }

    private func judge(_ reading: Reading?, _ baseline: Reading) {
        guard let reading else {
            watch.reset()
            status = .absent
            return
        }
        let deviation = Deviation(reading, from: baseline), issue = deviation.issue
        log.info("""
            taille \(deviation.growth, format: .fixed(precision: 2)), \
            descente \(deviation.drop, format: .fixed(precision: 2)), \
            cou \(deviation.neckLoss ?? .nan, format: .fixed(precision: 2)) : \
            \(issue?.title ?? "bien", privacy: .public)
            """)
        let shouldAlert = watch.record(issue, at: Date())
        status = issue.map(Status.bad) ?? .good(Date())
        if shouldAlert, let issue {
            log.notice("alerte : \(issue.title, privacy: .public)")
            alert.show(title: issue.title, message: issue.advice)
        }
    }

    private func pauseReason(_ device: AVCaptureDevice) -> String? {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        if session?["CGSSessionScreenIsLocked"] as? Bool == true || CGDisplayIsAsleep(CGMainDisplayID()) != 0 {
            return "écran verrouillé ou éteint"
        }
        // Une visio, ou Mirror : la caméra n'est pas à nous, et une alerte y gênerait.
        if CameraUsage.isRunning(device) { return "caméra déjà utilisée" }
        let anyInput = CGEventType(rawValue: ~0)!
        if CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput) > Self.idleLimit {
            return "clavier et souris inactifs"
        }
        return nil
    }

    // MARK: - Posture de référence

    private func calibrate() {
        guard let device = selectedCamera() else {
            status = .noCamera
            return schedule(after: SlouchWatch.normalDelay)
        }
        timer?.invalidate()
        watch.reset()
        status = .calibrating
        alert.show(title: "Tiens-toi bien droit", message: "Regarde l'écran, ta posture est enregistrée dans 4 s.", duration: 4)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.recordBaseline(device) }
    }

    private func recordBaseline(_ device: AVCaptureDevice) {
        guard enabled else { return }
        guard !camera.isCapturing else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.recordBaseline(device) }
            return
        }
        camera.capture(device, frames: Self.calibrationFrames) { [weak self] readings in
            guard let self, self.enabled else { return }
            guard readings.count * 2 >= Self.calibrationFrames, let baseline = Reading.median(readings),
                  let data = try? JSONEncoder().encode(baseline) else {
                self.alert.show(title: "Je ne te vois pas", message: "Place ton visage devant la caméra : je réessaie dans 30 s.")
                self.status = .absent
                return self.schedule(after: SlouchWatch.normalDelay)
            }
            self.defaults.set(data, forKey: self.baselineKey(device))
            log.notice("posture de référence enregistrée, épaules \(baseline.neck == nil ? "hors champ" : "visibles", privacy: .public)")
            self.alert.show(title: "Posture enregistrée", message: "Je te préviens quand tu t'en éloignes.", duration: 4)
            self.status = .good(Date())
            self.schedule(after: self.watch.nextDelay)
        }
    }

    /// Une référence par caméra : celle de l'écran externe ne voit pas la même chose.
    private func baselineKey(_ device: AVCaptureDevice) -> String { "baseline.\(device.uniqueID)" }

    private func baseline(for device: AVCaptureDevice) -> Reading? {
        defaults.data(forKey: baselineKey(device)).flatMap { try? JSONDecoder().decode(Reading.self, from: $0) }
    }

    // MARK: - Caméra

    private func cameras() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video, position: .unspecified
        ).devices.filter { !$0.isSuspended }
    }

    /// La caméra choisie, sinon celle du Mac, sinon une webcam. L'iPhone n'est jamais pris d'office,
    /// même réglé dans l'app hôte : il se réveillerait toutes les 30 s.
    private func selectedCamera() -> AVCaptureDevice? {
        let all = cameras()
        let chosen: AVCaptureDevice?
        if let hostCameraID {
            let id = hostCameraID()
            chosen = all.first { $0.uniqueID == id && !$0.isContinuityCamera }
        } else {
            let id = defaults.string(forKey: "cameraID")
            chosen = all.first { $0.uniqueID == id }
        }
        return chosen
            ?? all.first { $0.deviceType == .builtInWideAngleCamera }
            // macOS range aussi l'iPhone dans les caméras externes.
            ?? all.first { $0.deviceType == .external && !$0.isContinuityCamera }
    }

    private func requestAccess(then action: @escaping () -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { _ in DispatchQueue.main.async(execute: action) }
        case .authorized:
            action()
        default:
            status = .denied
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                NSWorkspace.shared.open(url)
            }
            schedule(after: SlouchWatch.normalDelay)
        }
    }

    // MARK: - Menu

    public static func icon(pointSize: CGFloat) -> NSImage {
        NSImage(systemSymbolName: "figure.seated.side.right", accessibilityDescription: "Posture")?
            .withSymbolConfiguration(.init(pointSize: pointSize, weight: .medium)) ?? NSImage()
    }

    /// Le menu de l'app autonome : l'interrupteur, puis les réglages.
    public func menuItems() -> [NSMenuItem] {
        let toggle = item("Surveiller ma posture", #selector(toggleClicked))
        toggle.state = enabled ? .on : .off
        toggle.subtitle = subtitle
        return [toggle] + settingsItems()
    }

    /// La posture de référence, la fréquence, et le choix de la caméra dès qu'il y en a plusieurs, sauf si l'app
    /// hôte s'en charge.
    public func settingsItems() -> [NSMenuItem] {
        let reference = item("Réenregistrer ma bonne posture", #selector(calibrateClicked))
        reference.image = NSImage(systemSymbolName: "figure.seated.side.right", accessibilityDescription: nil)
        reference.isHidden = !enabled
        let frequency = NSMenuItem(title: "Fréquence de vérification", action: nil, keyEquivalent: "")
        frequency.image = NSImage(systemSymbolName: "timer", accessibilityDescription: nil)
        frequency.isHidden = !enabled
        let frequencies = NSMenu()
        for delay in Self.delays {
            let entry = item(delay.title, #selector(delayChosen(_:)))
            entry.representedObject = delay.seconds
            entry.state = delay.seconds == watch.delay ? .on : .off
            frequencies.addItem(entry)
        }
        frequency.submenu = frequencies
        var items = [reference, frequency]
        let all = cameras()
        if hostCameraID == nil, all.count > 1 {
            let current = selectedCamera()?.uniqueID
            let choice = NSMenuItem(title: "Caméra de la posture", action: nil, keyEquivalent: "")
            choice.image = NSImage(systemSymbolName: "camera", accessibilityDescription: nil)
            let submenu = NSMenu()
            for device in all {
                let entry = item(device.localizedName, #selector(cameraChosen(_:)))
                entry.representedObject = device.uniqueID
                entry.state = device.uniqueID == current ? .on : .off
                submenu.addItem(entry)
            }
            choice.submenu = submenu
            items.append(choice)
        }
        return items
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        return entry
    }

    @objc private func toggleClicked() { toggle() }

    @objc private func calibrateClicked() {
        guard enabled, status != .calibrating else { return }
        requestAccess { [weak self] in self?.calibrate() }
    }

    @objc private func delayChosen(_ sender: NSMenuItem) {
        guard let delay = sender.representedObject as? TimeInterval else { return }
        defaults.set(delay, forKey: "delay")
        watch.delay = delay
        // Une capture ou un enregistrement en cours programme lui-même la suite.
        if !camera.isCapturing, status != .calibrating { schedule(after: watch.nextDelay) }
    }

    @objc private func cameraChosen(_ sender: NSMenuItem) {
        defaults.set(sender.representedObject as? String, forKey: "cameraID")
        cameraChanged()
    }

    /// Vérifie tout de suite avec la nouvelle caméra, et y enregistre la posture si c'est la première fois.
    public func cameraChanged() {
        guard enabled, status != .calibrating else { return }
        watch.reset()
        status = .waiting
        schedule(after: 1)
    }
}
