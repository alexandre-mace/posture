// La caméra, allumée le temps de quelques images : c'est elle qui consomme, pas l'analyse.
import AVFoundation
import CoreMediaIO
import OSLog

final class SnapshotCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    /// Les premières images sont sombres, le temps que l'exposition se règle.
    private static let warmUp: TimeInterval = 0.6
    private static let frameGap: TimeInterval = 0.12
    private static let timeout: TimeInterval = 5

    /// Lu et écrit sur le fil principal.
    private(set) var isCapturing = false
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let sessionQueue = DispatchQueue(label: "posture.session")
    private let frameQueue = DispatchQueue(label: "posture.frames")
    private var input: AVCaptureDeviceInput?

    // Sur frameQueue.
    private var remaining = 0
    private var readings: [Reading] = []
    private var firstFrame: Date?
    private var lastFrame = Date.distantPast
    private var completion: (([Reading]) -> Void)?
    private var startedAt = Date()
    private var captureID = 0

    override init() {
        super.init()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: frameQueue)
    }

    /// Allume la caméra, lit `frames` images, l'éteint, et rend les lectures où un visage est
    /// visible, sur le fil principal.
    func capture(_ device: AVCaptureDevice, frames: Int, completion: @escaping ([Reading]) -> Void) {
        isCapturing = true
        frameQueue.async {
            self.captureID += 1
            let id = self.captureID
            self.remaining = frames
            self.readings = []
            self.firstFrame = nil
            self.lastFrame = .distantPast
            self.startedAt = Date()
            self.completion = completion
            self.frameQueue.asyncAfter(deadline: .now() + Self.timeout) {
                if self.captureID == id { self.finish() }
            }
            self.sessionQueue.async { self.startSession(device) }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard remaining > 0, let image = CMSampleBufferGetImageBuffer(buffer) else { return }
        let now = Date()
        if firstFrame == nil { firstFrame = now }
        guard let firstFrame, now.timeIntervalSince(firstFrame) >= Self.warmUp,
              now.timeIntervalSince(lastFrame) >= Self.frameGap else { return }
        lastFrame = now
        if let reading = PoseReader.read(image) { readings.append(reading) }
        remaining -= 1
        if remaining == 0 { finish() }
    }

    private func finish() {
        guard let completion else { return }
        self.completion = nil
        remaining = 0
        let result = readings, startedAt = startedAt
        sessionQueue.async {
            self.session.stopRunning()
            self.restoreCenterStage()
            log.info("caméra allumée \(Date().timeIntervalSince(startedAt), format: .fixed(precision: 2)) s, \(result.count) lectures")
            DispatchQueue.main.async {
                self.isCapturing = false
                completion(result)
            }
        }
    }

    // MARK: - Sur sessionQueue

    private func startSession(_ device: AVCaptureDevice) {
        if input?.device.uniqueID != device.uniqueID {
            session.beginConfiguration()
            if let input { session.removeInput(input) }
            input = nil
            if let new = try? AVCaptureDeviceInput(device: device), session.canAddInput(new) {
                session.addInput(new)
                input = new
            }
            if session.outputs.isEmpty, session.canAddOutput(output) { session.addOutput(output) }
            if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }
            session.commitConfiguration()
        }
        suspendCenterStage()
        session.startRunning()
    }

    /// Cadre centré recadre l'image sur le visage : la tête ne descendrait jamais. Il est coupé le
    /// temps de la capture, puis remis comme il était, Mirror compris.
    private var savedCenterStage: (mode: AVCaptureDevice.CenterStageControlMode, enabled: Bool)?

    private func suspendCenterStage() {
        savedCenterStage = (AVCaptureDevice.centerStageControlMode, AVCaptureDevice.isCenterStageEnabled)
        AVCaptureDevice.centerStageControlMode = .app
        AVCaptureDevice.isCenterStageEnabled = false
    }

    private func restoreCenterStage() {
        guard let saved = savedCenterStage else { return }
        savedCenterStage = nil
        AVCaptureDevice.isCenterStageEnabled = saved.enabled
        AVCaptureDevice.centerStageControlMode = saved.mode
    }
}

/// L'état d'une caméra pour tout le Mac : AVFoundation ne dit que ce que fait sa propre session.
enum CameraUsage {
    static func isRunning(_ device: AVCaptureDevice) -> Bool {
        guard let id = devices.first(where: { uid($0) == device.uniqueID }) else { return false }
        var running: UInt32 = 0
        return read(id, kCMIODevicePropertyDeviceIsRunningSomewhere, &running) && running != 0
    }

    private static func address(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(selector),
                                  mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private static func read<T>(_ id: CMIOObjectID, _ selector: Int, _ value: inout T) -> Bool {
        var address = address(selector)
        var used: UInt32 = 0
        return withUnsafeMutablePointer(to: &value) {
            CMIOObjectGetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<T>.size), &used, $0)
        } == noErr
    }

    private static var devices: [CMIOObjectID] {
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var address = address(kCMIOHardwarePropertyDevices)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func uid(_ id: CMIOObjectID) -> String? {
        var value: Unmanaged<CFString>?
        guard read(id, kCMIODevicePropertyDeviceUID, &value) else { return nil }
        return value?.takeRetainedValue() as String?
    }
}
