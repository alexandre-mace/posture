// Le jugement, sans caméra ni interface : une mesure comparée à la posture de référence, puis la
// suite des mesures qui décide d'une alerte.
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
    case tooClose, headLow, neckShort

    var title: String {
        switch self {
        case .tooClose: "Trop près de l'écran"
        case .headLow: "Tu t'affaisses"
        case .neckShort: "Tête rentrée dans les épaules"
        }
    }

    var advice: String {
        switch self {
        case .tooClose: "Recule-toi, le dos contre le dossier."
        case .headLow: "Redresse-toi, la tête haute."
        case .neckShort: "Relâche les épaules et grandis-toi."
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

/// La suite des mesures : une mauvaise posture se confirme sur des mesures rapprochées avant
/// d'alerter, pour ne pas réagir à quelqu'un qui se penche pour attraper sa tasse.
struct SlouchWatch {
    static let normalDelay: TimeInterval = 30
    static let confirmDelay: TimeInterval = 5
    static let confirmations = 3
    /// Délai avant de répéter l'alerte tant que la posture reste mauvaise, et délai minimal quand
    /// elle s'est redressée entre-temps.
    static let repeatDelay: TimeInterval = 300
    static let relapseDelay: TimeInterval = 60

    /// La fréquence réglée dans le menu.
    var delay = normalDelay
    private(set) var slouching = false
    private var streak = 0
    private var lastAlert: Date?
    private var recovered = true

    /// Enregistre une mesure et dit s'il faut alerter maintenant.
    mutating func record(_ issue: Issue?, at now: Date) -> Bool {
        guard issue != nil else {
            reset()
            return false
        }
        streak += 1
        guard streak >= Self.confirmations else { return false }
        slouching = true
        let wait = recovered ? Self.relapseDelay : Self.repeatDelay
        if let lastAlert, now.timeIntervalSince(lastAlert) < wait { return false }
        lastAlert = now
        recovered = false
        return true
    }

    mutating func reset() {
        streak = 0
        slouching = false
        recovered = true
    }

    var nextDelay: TimeInterval {
        // Affaissé, une fréquence lente laisserait l'alerte affichée bien après s'être redressé.
        if slouching { return min(delay, Self.normalDelay) }
        return streak > 0 ? Self.confirmDelay : delay
    }
}
