// L'alerte : un bandeau en haut de l'écran, par-dessus les apps en plein écran, qui ne prend pas
// le clavier et s'efface seul. Une notification de macOS demanderait une autorisation de plus et
// disparaîtrait dans un mode de concentration, justement là où la posture se dégrade.
import AppKit

final class AlertPanel {
    private var panel: NSPanel?
    private var hideTimer: Timer?

    /// `centered` pour l'enregistrement de la référence : en haut de l'écran, le bandeau ferait lever la tête.
    func show(title: String, message: String, duration: TimeInterval = 6, centered: Bool = false) {
        hide()
        let content = AlertView(title: title, message: message) { [weak self] in self?.hide() }
        content.layoutSubtreeIfNeeded()
        let size = content.fittingSize
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = content
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        if let area = NSScreen.main?.visibleFrame {
            let y = centered ? area.midY - size.height / 2 : area.maxY - size.height - 12
            panel.setFrameOrigin(NSPoint(x: area.midX - size.width / 2, y: y))
        }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.animator().alphaValue = 1
        self.panel = panel

        let timer = Timer(timeInterval: duration, repeats: false) { [weak self] _ in self?.hide() }
        RunLoop.main.add(timer, forMode: .common)
        hideTimer = timer
    }

    func hide() {
        hideTimer?.invalidate()
        hideTimer = nil
        guard let panel else { return }
        self.panel = nil
        NSAnimationContext.runAnimationGroup { _ in panel.animator().alphaValue = 0 } completionHandler: {
            panel.orderOut(nil)
        }
    }
}

/// Le contenu du bandeau : le symbole, le titre et le conseil. Un clic le ferme.
private final class AlertView: NSVisualEffectView {
    private let onClick: () -> Void

    init(title: String, message: String, onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
        material = .popover
        state = .active
        maskImage = Self.roundedMask(radius: 16)

        let icon = NSImageView(image: PostureTool.icon(pointSize: 24))
        icon.contentTintColor = .controlAccentColor
        icon.setContentHuggingPriority(.required, for: .horizontal)
        let titleField = NSTextField(labelWithString: title)
        titleField.font = .systemFont(ofSize: 14, weight: .semibold)
        let messageField = NSTextField(labelWithString: message)
        messageField.font = .systemFont(ofSize: 13)
        messageField.textColor = .secondaryLabelColor
        let text = NSStackView(views: [titleField, messageField])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        let row = NSStackView(views: [icon, text])
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseUp(with event: NSEvent) { onClick() }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        return mask
    }
}
