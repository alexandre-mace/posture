// Posture : prévient quand on s'affaisse devant l'écran. La caméra s'allume une à deux secondes
// toutes les 30 s (réglable), Vision lit la place du visage et des épaules sur le Mac, et l'outil compare à
// une posture de référence enregistrée une fois. Aucune image n'est gardée. Au choix, les capteurs
// des AirPods remplacent la caméra quand ils sont portés.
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
    /// Quand la vérification n'a pas pu se faire (pause, caméra absente), quelle que soit la fréquence.
    private static let retryDelay: TimeInterval = 30
    private static let delays: [(seconds: TimeInterval, title: String)] = [
        (15, "Toutes les 15 secondes"), (30, "Toutes les 30 secondes"), (60, "Toutes les minutes"),
        (120, "Toutes les 2 minutes"), (300, "Toutes les 5 minutes"),
    ]

    private enum Source: String {
        case camera, headphones
    }

    private enum Status: Equatable {
        case waiting, calibrating, good(Date), bad(Issue), absent, paused(String), noCamera, denied
    }

    /// Appelé quand l'outil est activé ou coupé, et quand la posture change.
    public var onChange: (() -> Void)?
    /// La caméra réglée par l'app qui accueille l'outil. Quand elle est fournie, l'outil n'affiche
    /// plus son propre choix : deux réglages de caméra dans un même menu se confondent.
    public var hostCameraID: (() -> String?)?
    private let camera = SnapshotCamera()
    private let headphones = HeadphoneMotion()
    private let alert = AlertPanel()
    private let display = StudioDisplay()
    /// La fréquence réglée dans le menu.
    private var delay = PostureTool.retryDelay
    private var timer: Timer?
    private var status = Status.waiting { didSet { if status != oldValue { onChange?() } } }
    /// Le domaine de l'app autonome, pour que les réglages soient les mêmes dans les deux apps.
    private let defaults = UserDefaults(suiteName: "local.posture") ?? .standard

    /// Suit le branchement du Studio Display ; l'interrupteur vaut jusqu'au branchement suivant.
    public private(set) var enabled: Bool {
        get { defaults.bool(forKey: "enabled") }
        set { defaults.set(newValue, forKey: "enabled") }
    }

    /// Le dernier état vu du Studio Display, gardé d'un lancement à l'autre.
    private var knownDisplay: Bool? {
        get { defaults.object(forKey: "studioDisplay") as? Bool }
        set { defaults.set(newValue, forKey: "studioDisplay") }
    }

    /// La source choisie. Avec les AirPods, la caméra prend le relais quand ils ne sont pas portés.
    private var source: Source {
        get { defaults.string(forKey: "source").flatMap(Source.init) ?? .camera }
        set { defaults.set(newValue.rawValue, forKey: "source") }
    }
    /// Celle qui a servi à la dernière vérification.
    private var lastSource = Source.camera

    /// Vrai quand la dernière vérification a vu une mauvaise posture.
    public var slouching: Bool {
        if case .bad = status { return enabled }
        return false
    }

    /// Une posture à corriger, ou une caméra à autoriser.
    public var needsAttention: Bool {
        if case .denied = status { return enabled }
        return slouching
    }

    public override init() {
        super.init()
        let saved = defaults.double(forKey: "delay")
        if Self.delays.contains(where: { $0.seconds == saved }) { delay = saved }
    }

    public func start() {
        display.onSettled = { [weak self] in self?.displaySettled($0) }
        display.start()
        // Après le premier état de l'écran, qui peut couper la surveillance.
        if enabled { schedule(after: 5) }
    }

    private func displaySettled(_ connected: Bool) {
        guard let on = DisplayRule.change(connected: connected, known: knownDisplay) else { return }
        knownDisplay = connected
        log.notice("Studio Display \(connected ? "branché" : "débranché", privacy: .public)")
        // Un accès refusé s'affiche dans le menu : ouvrir les Réglages à chaque branchement gênerait.
        if on != enabled { setEnabled(on, opensSettings: false) }
    }

    public func toggle() { setEnabled(!enabled, opensSettings: true) }

    private func setEnabled(_ on: Bool, opensSettings: Bool) {
        enabled = on
        status = .waiting
        if on {
            requestAccess(opensSettings: opensSettings) { [weak self] in self?.check() }
        } else {
            timer?.invalidate()
            alert.hide()
        }
        onChange?()
    }

    public var subtitle: String {
        guard enabled else {
            return StudioDisplay.connected ? "Prévenir quand je m'affaisse" : "S'active avec le Studio Display"
        }
        return switch status {
        case .waiting: "Première vérification…"
        case .calibrating: "Enregistrement de ta posture…"
        case .good(let date): "Bien droit à \(date.formatted(date: .omitted, time: .shortened))" + sourceSuffix
        case .bad(let issue): issue.title + sourceSuffix
        case .absent: "Personne devant la caméra"
        case .paused(let reason): "En pause : \(reason)"
        case .noCamera: "Aucune caméra disponible"
        case .denied: "Pas d'accès à la caméra"
        }
    }

    /// En mode AirPods, dit laquelle des deux sources a répondu.
    private var sourceSuffix: String {
        guard source == .headphones else { return "" }
        return lastSource == .headphones ? " (AirPods)" : " (caméra)"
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
        guard enabled, !camera.isCapturing, !headphones.isCapturing, status != .calibrating else { return }
        guard source == .headphones else { return checkCamera() }
        if let reason = pauseReason(selectedCamera()) {
            status = .paused(reason)
            return schedule(after: Self.retryDelay)
        }
        headphones.capture { [weak self] tilt in
            guard let self, self.enabled, self.status != .calibrating else { return }
            guard let tilt else { return self.checkCamera() }
            guard let baseline: HeadTilt = self.saved(self.headphonesKey) else { return self.calibrate() }
            self.lastSource = .headphones
            log.notice("AirPods, tête \(tilt.pitch - baseline.pitch, format: .fixed(precision: 1))° : \(tilt.issue(from: baseline)?.title ?? "bien", privacy: .public)")
            self.report(tilt.issue(from: baseline))
            self.schedule(after: self.delay)
        }
    }

    private func checkCamera() {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            status = .denied
            return schedule(after: Self.retryDelay)
        }
        guard let device = selectedCamera() else {
            status = .noCamera
            return schedule(after: Self.retryDelay)
        }
        if let reason = pauseReason(device) {
            status = .paused(reason)
            return schedule(after: Self.retryDelay)
        }
        guard let baseline: Reading = saved(baselineKey(device)) else { return calibrate() }

        camera.capture(device, frames: Self.frames) { [weak self] readings in
            guard let self, self.enabled, self.status != .calibrating else { return }
            self.judge(Reading.median(readings), baseline)
            self.schedule(after: self.delay)
        }
    }

    private func judge(_ reading: Reading?, _ baseline: Reading) {
        guard let reading else {
            status = .absent
            return
        }
        lastSource = .camera
        let deviation = Deviation(reading, from: baseline), issue = deviation.issue
        log.notice("""
            taille \(deviation.growth, format: .fixed(precision: 2)), \
            descente \(deviation.drop, format: .fixed(precision: 2)), \
            cou \(deviation.neckLoss ?? .nan, format: .fixed(precision: 2)) : \
            \(issue?.title ?? "bien", privacy: .public)
            """)
        report(issue)
    }

    private func report(_ issue: Issue?) {
        status = issue.map(Status.bad) ?? .good(Date())
        if let issue {
            log.notice("alerte : \(issue.title, privacy: .public)")
            alert.show(title: issue.title, message: issue.advice)
        }
    }

    private func pauseReason(_ device: AVCaptureDevice?) -> String? {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        if session?["CGSSessionScreenIsLocked"] as? Bool == true || CGDisplayIsAsleep(CGMainDisplayID()) != 0 {
            return "écran verrouillé ou éteint"
        }
        // Une visio, ou Mirror : la caméra n'est pas à nous, et une alerte y gênerait.
        if let device, CameraUsage.isRunning(device) { return "caméra déjà utilisée" }
        let anyInput = CGEventType(rawValue: ~0)!
        if CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput) > Self.idleLimit {
            return "clavier et souris inactifs"
        }
        return nil
    }

    // MARK: - Posture de référence

    private func calibrate() {
        timer?.invalidate()
        status = .calibrating
        alert.show(title: "Tiens-toi bien droit", message: "Regarde ici : ta posture est enregistrée dans 4 s.",
                   duration: 5, centered: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.recordBaseline() }
    }

    private func recordBaseline() {
        guard enabled else { return }
        guard !camera.isCapturing, !headphones.isCapturing else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.recordBaseline() }
            return
        }
        guard source == .headphones else { return recordCameraBaseline() }
        headphones.capture { [weak self] tilt in
            guard let self, self.enabled else { return }
            guard let tilt else { return self.recordCameraBaseline() }
            self.lastSource = .headphones
            self.save(tilt, self.headphonesKey)
            log.notice("posture de référence enregistrée avec les AirPods, tête à \(tilt.pitch, format: .fixed(precision: 1))°")
            self.confirmBaseline()
        }
    }

    private func recordCameraBaseline() {
        guard let device = selectedCamera() else {
            status = .noCamera
            return schedule(after: Self.retryDelay)
        }
        camera.capture(device, frames: Self.calibrationFrames) { [weak self] readings in
            guard let self, self.enabled else { return }
            guard readings.count * 2 >= Self.calibrationFrames, let baseline = Reading.median(readings) else {
                self.alert.show(title: "Je ne te vois pas", message: "Place ton visage devant la caméra : je réessaie dans 30 s.")
                self.status = .absent
                return self.schedule(after: Self.retryDelay)
            }
            self.lastSource = .camera
            self.save(baseline, self.baselineKey(device))
            log.notice("posture de référence enregistrée, épaules \(baseline.neck == nil ? "hors champ" : "visibles", privacy: .public)")
            self.confirmBaseline()
        }
    }

    private func confirmBaseline() {
        alert.show(title: "Posture enregistrée", message: "Je te préviens quand tu t'en éloignes.", duration: 4)
        status = .good(Date())
        schedule(after: delay)
    }

    /// Une référence par caméra : celle de l'écran externe ne voit pas la même chose.
    private func baselineKey(_ device: AVCaptureDevice) -> String { "baseline.\(device.uniqueID)" }

    private var headphonesKey: String { "headphones.\(HeadphoneMotion.wornID)" }

    private func saved<T: Decodable>(_ key: String) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private func save<T: Encodable>(_ baseline: T, _ key: String) {
        defaults.set(try? JSONEncoder().encode(baseline), forKey: key)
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

    private func requestAccess(opensSettings: Bool = true, then action: @escaping () -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { _ in DispatchQueue.main.async(execute: action) }
        case .authorized:
            action()
        default:
            status = .denied
            if opensSettings,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                NSWorkspace.shared.open(url)
            }
            schedule(after: Self.retryDelay)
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

    /// La posture de référence, la source, la fréquence, et le choix de la caméra dès qu'il y en a
    /// plusieurs, sauf si l'app hôte s'en charge.
    public func settingsItems() -> [NSMenuItem] {
        let reference = item("Réenregistrer ma bonne posture", #selector(calibrateClicked))
        reference.image = NSImage(systemSymbolName: "figure.seated.side.right", accessibilityDescription: nil)
        reference.isHidden = !enabled
        let sources = NSMenuItem(title: "Surveiller avec", action: nil, keyEquivalent: "")
        sources.image = NSImage(systemSymbolName: "airpodspro", accessibilityDescription: nil)
        sources.isHidden = !enabled
        let choices = NSMenu()
        for (choice, title) in [(Source.camera, "La caméra"), (.headphones, "Les AirPods, ou la caméra sans eux")] {
            let entry = item(title, #selector(sourceChosen(_:)))
            entry.representedObject = choice.rawValue
            entry.state = choice == source ? .on : .off
            choices.addItem(entry)
        }
        sources.submenu = choices
        let frequency = NSMenuItem(title: "Fréquence de vérification", action: nil, keyEquivalent: "")
        frequency.image = NSImage(systemSymbolName: "timer", accessibilityDescription: nil)
        frequency.isHidden = !enabled
        let frequencies = NSMenu()
        for delay in Self.delays {
            let entry = item(delay.title, #selector(delayChosen(_:)))
            entry.representedObject = delay.seconds
            entry.state = delay.seconds == self.delay ? .on : .off
            frequencies.addItem(entry)
        }
        frequency.submenu = frequencies
        var items = [reference, sources, frequency]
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
        self.delay = delay
        // Une capture ou un enregistrement en cours programme lui-même la suite.
        if !camera.isCapturing, !headphones.isCapturing, status != .calibrating { schedule(after: delay) }
    }

    @objc private func sourceChosen(_ sender: NSMenuItem) {
        guard let choice = (sender.representedObject as? String).flatMap(Source.init) else { return }
        source = choice
        if choice == .headphones, HeadphoneMotion.denied,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Motion") {
            NSWorkspace.shared.open(url)
        }
        guard enabled, status != .calibrating else { return }
        status = .waiting
        schedule(after: 1)
    }

    @objc private func cameraChosen(_ sender: NSMenuItem) {
        defaults.set(sender.representedObject as? String, forKey: "cameraID")
        cameraChanged()
    }

    /// Vérifie tout de suite avec la nouvelle caméra, et y enregistre la posture si c'est la première fois.
    public func cameraChanged() {
        guard enabled, status != .calibrating else { return }
        status = .waiting
        schedule(after: 1)
    }
}
