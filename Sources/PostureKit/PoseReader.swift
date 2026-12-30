// La lecture d'une image avec Vision, sur le Mac : le visage, et les épaules si elles sont dans
// le champ. L'image n'est ni gardée ni envoyée.
import Vision

enum PoseReader {
    static func read(_ image: CVPixelBuffer) -> Reading? {
        read(VNImageRequestHandler(cvPixelBuffer: image),
             aspect: Double(CVPixelBufferGetWidth(image)) / Double(CVPixelBufferGetHeight(image)))
    }

    static func read(_ image: CGImage) -> Reading? {
        read(VNImageRequestHandler(cgImage: image), aspect: Double(image.width) / Double(image.height))
    }

    private static func read(_ handler: VNImageRequestHandler, aspect: Double) -> Reading? {
        let faces = VNDetectFaceRectanglesRequest()
        let bodies = VNDetectHumanBodyPoseRequest()
        guard (try? handler.perform([faces, bodies])) != nil,
              // La personne devant l'écran est la plus proche, donc la plus grande.
              let face = faces.results?.max(by: { $0.boundingBox.height < $1.boundingBox.height })?.boundingBox
        else { return nil }
        return Reading(faceY: face.midY, faceHeight: face.height,
                       neck: neck(face: face, bodies: bodies.results ?? [], aspect: aspect))
    }

    private static func neck(face: CGRect, bodies: [VNHumanBodyPoseObservation], aspect: Double) -> Double? {
        for body in bodies {
            guard let left = try? body.recognizedPoint(.leftShoulder), left.confidence > 0.3,
                  let right = try? body.recognizedPoint(.rightShoulder), right.confidence > 0.3,
                  // Les épaules de cette personne, pas celles de quelqu'un derrière.
                  min(left.x, right.x) < face.midX, max(left.x, right.x) > face.midX else { continue }
            let width = hypot((left.x - right.x) * aspect, left.y - right.y)
            guard width > 0.1 else { continue }
            return (face.midY - (left.y + right.y) / 2) / width
        }
        return nil
    }
}
