// Le jugement, sans caméra ni interface : une mesure comparée à la posture de référence.
import Foundation

/// Ce que la caméra voit de la posture. Les hauteurs sont en fraction de l'image, vers le haut.
struct Reading: Codable, Equatable {
    var faceY: Double
    var faceHeight: Double
    /// La hauteur du visage au-dessus des épaules, en largeurs d'épaules. Nil quand les épaules
    /// sont hors champ.
    var neck: Double?

    /// La médiane de chaque valeur, pour qu'une image ratée ne compte pas.
    static func median(_ readings: [Reading]) -> Reading? {
        guard let faceY = middle(readings.map(\.faceY)),
              let faceHeight = middle(readings.map(\.faceHeight)) else { return nil }
        let necks = readings.compactMap(\.neck)
        // Des épaules vues sur moins de la moitié des images ne sont pas fiables.
        return Reading(faceY: faceY, faceHeight: faceHeight,
                       neck: necks.count * 2 >= readings.count ? middle(necks) : nil)
    }

    private static func middle(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.sorted()[values.count / 2]
    }
}

enum Issue: Equatable {
    case tooClose, headLow, neckShort, headDown

    var title: String {
        switch self {
        case .tooClose: "Trop près de l'écran"
        case .headLow: "Tu t'affaisses"
        case .neckShort: "Tête rentrée dans les épaules"
        case .headDown: "Tête penchée en avant"
        }
    }

    var advice: String {
        switch self {
        case .tooClose: "Recule-toi, le dos contre le dossier."
        case .headLow: "Redresse-toi, la tête haute."
        case .neckShort: "Relâche les épaules et grandis-toi."
        case .headDown: "Redresse-toi, le regard droit devant."
        }
    }
}

/// L'écart d'une mesure à la posture de référence.
struct Deviation {
    /// De combien le visage a grossi : 1,25 veut dire 20 % plus près.
    let growth: Double
    /// De combien la tête est descendue, en hauteurs de visage.
    let drop: Double
    /// De combien le cou a raccourci, en fraction de sa longueur de référence.
    let neckLoss: Double?

    init(_ reading: Reading, from baseline: Reading) {
        growth = reading.faceHeight / baseline.faceHeight
        drop = (baseline.faceY - reading.faceY) / baseline.faceHeight
        if let now = reading.neck, let then = baseline.neck, then > 0 {
            neckLoss = 1 - now / then
        } else {
            neckLoss = nil
        }
    }

    /// Les seuils sont des points de départ, à régler avec les écarts du journal.
    var issue: Issue? {
        if growth > 1.25 { return .tooClose }
        if drop > 0.35 { return .headLow }
        if let neckLoss, neckLoss > 0.25 { return .neckShort }
        return nil
    }
}

/// Ce que les AirPods sentent de la posture : l'inclinaison de la tête, en degrés, positive vers le
/// haut. Ils ne voient ni la distance à l'écran, ni un dos affaissé quand la tête reste droite.
struct HeadTilt: Codable, Equatable {
    var pitch: Double

    /// Le seuil est un point de départ, à régler avec les écarts du journal.
    func issue(from baseline: HeadTilt) -> Issue? { baseline.pitch - pitch > 15 ? .headDown : nil }
}
