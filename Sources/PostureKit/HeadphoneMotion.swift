// L'inclinaison de la tête, lue par les capteurs des AirPods : ni caméra, ni voyant.
import AudioToolbox
import CoreMotion

final class HeadphoneMotion {
    /// Environ une seconde, les AirPods envoyant 25 mesures par seconde.
    private static let samples = 25
    private static let timeout: TimeInterval = 3
    /// À la première utilisation, le temps de répondre à la demande d'accès de macOS.
    private static let firstTimeout: TimeInterval = 60

    private(set) var isCapturing = false
    private let manager = CMHeadphoneMotionManager()
    private var pitches: [Double] = []
    private var completion: ((HeadTilt?) -> Void)?
    private var captureID = 0

    static var denied: Bool {
        [.denied, .restricted].contains(CMHeadphoneMotionManager.authorizationStatus())
    }

    /// Rend l'inclinaison médiane, ou nil quand aucun AirPods compatible n'est porté.
    /// À appeler sur le fil principal, où arrive aussi la réponse.
    func capture(completion: @escaping (HeadTilt?) -> Void) {
        guard !Self.denied, manager.isDeviceMotionAvailable else { return completion(nil) }
        isCapturing = true
        captureID += 1
        let id = captureID
        pitches = []
        self.completion = completion
        let undecided = CMHeadphoneMotionManager.authorizationStatus() == .notDetermined
        DispatchQueue.main.asyncAfter(deadline: .now() + (undecided ? Self.firstTimeout : Self.timeout)) { [weak self] in
            if self?.captureID == id { self?.finish() }
        }
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, error in
            guard let self, self.captureID == id else { return }
            if let error {
                log.error("capteurs des AirPods : \(error.localizedDescription, privacy: .public)")
                return self.finish()
            }
            guard let motion else { return }
            self.pitches.append(motion.attitude.pitch * 180 / .pi)
            if self.pitches.count == Self.samples { self.finish() }
        }
    }

    private func finish() {
        guard let completion else { return }
        self.completion = nil
        manager.stopDeviceMotionUpdates()
        isCapturing = false
        // Quelques mesures puis plus rien : les AirPods viennent d'être retirés.
        completion(pitches.count == Self.samples ? HeadTilt(pitch: pitches.sorted()[Self.samples / 2]) : nil)
    }

    /// Ce qui distingue les AirPods Max des Pro, qui ne se portent pas au même angle. CoreMotion ne
    /// dit pas lesquels répondent : c'est la sortie audio qui l'indique.
    static var wornID: String {
        var device = AudioDeviceID()
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr
        else { return "unknown" }
        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        address.mSelector = kAudioDevicePropertyDeviceUID
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid) == noErr, let uid else { return "unknown" }
        return uid.takeRetainedValue() as String
    }
}
