import AppKit

class ActionButton: NSButton {
    var run: () -> Void = {}
    @objc func fire() { run() }
    /// A page that has left the window must not keep itself in memory through its own buttons.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { run = {} }
    }
}

func button(_ title: String, symbol: String? = nil, _ run: @escaping () -> Void) -> ActionButton {
    let b = ActionButton(title: title, target: nil, action: #selector(ActionButton.fire))
    b.target = b
    b.run = run
    b.controlSize = .large
    keepSize(b)
    if let symbol {
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        b.imagePosition = .imageLeading
    }
    return b
}

func keepSize(_ v: NSView) {
    v.setContentHuggingPriority(.required, for: .horizontal)
    v.setContentCompressionResistancePriority(.required, for: .horizontal)
}

func label(_ s: String, _ size: CGFloat = 13, _ weight: NSFont.Weight = .regular, _ color: NSColor = .labelColor) -> NSTextField {
    let l = NSTextField(labelWithString: s)
    l.font = .systemFont(ofSize: size, weight: weight)
    l.textColor = color
    l.lineBreakMode = .byTruncatingMiddle
    l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return l
}

func text(_ s: String, _ size: CGFloat = 13, _ color: NSColor = .secondaryLabelColor) -> NSTextField {
    let l = NSTextField(wrappingLabelWithString: s)
    l.font = .systemFont(ofSize: size)
    l.textColor = color
    l.isSelectable = false
    l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return l
}

func symbol(_ name: String, _ size: CGFloat, _ color: NSColor = .secondaryLabelColor, width: CGFloat? = nil) -> NSImageView {
    let v = NSImageView(image: NSImage(systemSymbolName: name, accessibilityDescription: nil)!)
    v.symbolConfiguration = .init(pointSize: size, weight: .regular)
    v.contentTintColor = color
    keepSize(v)
    if let width { v.widthAnchor.constraint(equalToConstant: width).isActive = true }
    return v
}

func row(_ views: [NSView], spacing: CGFloat = 10, _ alignment: NSLayoutConstraint.Attribute = .centerY) -> NSStackView {
    let s = NSStackView(views: views)
    s.spacing = spacing
    s.alignment = alignment
    s.distribution = .fill
    return s
}

/// Every view takes the whole width.
func column(_ views: [NSView], spacing: CGFloat = 4) -> NSStackView {
    let s = NSStackView(views: views)
    s.orientation = .vertical
    s.spacing = spacing
    s.alignment = .leading
    for v in views { v.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true }
    return s
}

func spacer() -> NSView {
    let v = NSView()
    v.setContentHuggingPriority(.init(1), for: .horizontal)
    v.setContentCompressionResistancePriority(.init(1), for: .horizontal)
    return v
}

func pin(_ v: NSView, to p: NSView, _ i: NSEdgeInsets) {
    v.translatesAutoresizingMaskIntoConstraints = false
    p.addSubview(v)
    NSLayoutConstraint.activate([
        v.topAnchor.constraint(equalTo: p.topAnchor, constant: i.top),
        v.bottomAnchor.constraint(equalTo: p.bottomAnchor, constant: -i.bottom),
        v.leadingAnchor.constraint(equalTo: p.leadingAnchor, constant: i.left),
        v.trailingAnchor.constraint(equalTo: p.trailingAnchor, constant: -i.right),
    ])
}

/// Rows in one rounded box, as in System Settings.
func box(_ rows: [NSView], fill: NSColor = .quaternarySystemFill) -> NSBox {
    let b = NSBox()
    b.boxType = .custom
    b.borderWidth = 0
    b.cornerRadius = 10
    b.fillColor = fill
    b.contentViewMargins = .zero
    var views: [NSView] = []
    for r in rows {
        if !views.isEmpty {
            let line = NSBox()
            line.boxType = .separator
            views.append(line)
        }
        let padded = NSView()
        pin(r, to: padded, NSEdgeInsets(top: 11, left: 14, bottom: 11, right: 14))
        views.append(padded)
    }
    pin(column(views, spacing: 0), to: b.contentView!, NSEdgeInsets())
    return b
}

/// Partitions side by side in proportion, as in Windows Disk Management. The strip at the bottom shows how much is taken by files.
final class DiskBar: NSView {
    private static let colors: [NSColor] = [.systemBlue, .systemTeal, .systemPurple, .systemGreen, .systemPink]
    static func color(_ i: Int, _ p: Partition) -> NSColor { p.format == nil ? .systemGray : colors[i % colors.count] }
    private let pieces: [Disk.Piece], chosen: Int?, pressed: ((Int, _ twice: Bool, _ keyboard: Bool) -> Void)?
    private var buttons: [PieceButton] = []
    /// `chosen`: each piece is a button, and this one is pressed. Two clicks open it, as in Finder.
    init(_ pieces: [Disk.Piece], chosen: Int? = nil, _ pressed: ((Int, Bool, Bool) -> Void)? = nil) {
        (self.pieces, self.chosen, self.pressed) = (pieces, chosen, pressed)
        super.init(frame: .zero)
        let words = pieces.map {
            switch $0 {
            case .partition(_, let p): "\(p.name), \(bytes(p.size)), \(p.isDisguised ? L("protected by BitLocker") : p.format?.name ?? L("unrecognized format"))"
            case .gap(let g): L("Free space") + ", " + bytes(g.size)
            }
        }
        guard chosen != nil else {
            setAccessibilityElement(true)
            setAccessibilityRole(.image)
            setAccessibilityLabel(words.joined(separator: "; "))
            return
        }
        buttons = pieces.indices.map { i in
            let b = PieceButton(title: "", target: nil, action: #selector(ActionButton.fire))
            b.target = b
            b.isTransparent = true
            b.run = { pressed?(i, false, NSApp.currentEvent?.type != .leftMouseDown) }
            b.twice = { pressed?(i, true, false) }
            b.setAccessibilityLabel(words[i])
            b.setAccessibilityRole(.radioButton)
            b.setAccessibilityValue(i == chosen)
            b.isChosen = i == chosen
            addSubview(b)
            return b
        }
    }
    func button(_ i: Int) -> NSView? { buttons.indices.contains(i) ? buttons[i] : nil }
    private static let gap: CGFloat = 4
    private var places: [NSRect] {
        var x: CGFloat = 0
        return Self.widths(pieces.map { Double($0.size) }, bounds.width - Self.gap * CGFloat(pieces.count - 1)).map { w in
            defer { x += w + Self.gap }
            return NSRect(x: x, y: 0, width: w, height: bounds.height)
        }
    }
    override func layout() {
        super.layout()
        for (b, r) in zip(buttons, places) { b.frame = r }
    }
    override func mouseDown(with e: NSEvent) { if e.clickCount == 2, pieces.count == 1 { pressed?(0, true, false) } }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 74) }

    /// In proportion, but a tiny partition stays readable at the expense of the others.
    static func widths(_ sizes: [Double], _ room: Double) -> [Double] {
        let least = min(84, room / Double(sizes.count))
        var tiny: Set<Int> = []
        var before = -1
        func width(_ i: Int) -> Double {
            if tiny.contains(i) { return least }
            return (room - least * Double(tiny.count)) * sizes[i] / sizes.indices.filter { !tiny.contains($0) }.reduce(0) { $0 + sizes[$1] }
        }
        while tiny.count > before {
            before = tiny.count
            for i in sizes.indices where width(i) < least { tiny.insert(i) }
        }
        return sizes.indices.map(width)
    }

    override func draw(_ dirtyRect: NSRect) {
        let places = places
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        for (n, piece) in pieces.enumerated() {
            let r = places[n]
            defer {
                if n == chosen {
                    let edge = NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 9, yRadius: 9)
                    edge.lineWidth = 2
                    NSColor.controlAccentColor.setStroke()
                    edge.stroke()
                }
            }
            func line(_ s: String, _ y: CGFloat, _ font: NSFont, _ color: NSColor = .labelColor) {
                s.draw(
                    in: NSRect(x: r.minX + 12, y: y, width: r.width - 20, height: 18),
                    withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
            }
            let bold = NSFont.systemFont(ofSize: 13, weight: .semibold)
            let small = NSFont.systemFont(ofSize: 12)
            guard case .partition(let i, let p) = piece else {
                let edge = NSBezierPath(roundedRect: r.insetBy(dx: 0.75, dy: 0.75), xRadius: 10, yRadius: 10)
                edge.lineWidth = 1.5
                edge.setLineDash([5, 4], count: 2, phase: 0)
                NSColor.tertiaryLabelColor.setStroke()
                edge.stroke()
                let fits = L("Free space").size(withAttributes: [.font: small]).width < r.width - 20
                if fits { line(L("Free space"), 19, small, .secondaryLabelColor) }
                line(bytes(piece.size), fits ? 37 : 28, small, .secondaryLabelColor)
                continue
            }
            let c = Self.color(i, p)
            func fill(_ r: NSRect, _ radius: CGFloat, _ alpha: CGFloat) {
                c.withAlphaComponent(alpha).setFill()
                NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
            }
            fill(r, 10, 0.16)
            let top: CGFloat = p.used == nil ? 19 : 10  // no strip below: the text goes to the middle
            line(p.name, top, bold)
            let size = bytes(p.size)
            let full = "\(size), \(p.isDisguised ? L("protected by BitLocker") : p.format?.name ?? L("unrecognized format"))"
            line(full.size(withAttributes: [.font: small]).width < r.width - 20 ? full : size, top + 18, small)
            guard let used = p.used else { continue }
            let track = NSRect(x: r.minX + 12, y: 54, width: r.width - 24, height: 8)
            fill(track, 4, 0.22)
            if used > 0 {
                fill(NSRect(x: track.minX, y: track.minY, width: max(8, track.width * Double(used) / Double(p.size)), height: 8), 4, 1)
            }
        }
    }
}

final class PieceButton: ActionButton {
    var twice: () -> Void = {}, isChosen = false
    override func mouseDown(with e: NSEvent) {
        guard isEnabled else { return }
        if e.clickCount == 2 { twice() } else { run() }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { twice = {} }
    }
}

final class ActionItem: NSMenuItem {
    var run: () -> Void
    init(_ title: String, danger: Bool = false, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        if danger { image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)?.withSymbolConfiguration(.init(paletteColors: [.systemRed])) }
    }
    required init(coder: NSCoder) { fatalError() }
    @objc func fire() { run() }
}

/// What is done seldom: a menu under one button, with a line between the groups.
final class MoreButton: NSPopUpButton {
    init(_ groups: [[ActionItem]]) {
        super.init(frame: .zero, pullsDown: true)
        controlSize = .large
        addItem(withTitle: L("More"))
        for (n, g) in groups.enumerated() {
            if n > 0 { menu!.addItem(.separator()) }
            g.forEach(menu!.addItem)
        }
        keepSize(self)
    }
    required init?(coder: NSCoder) { fatalError() }
    var items: [ActionItem] { menu!.items.compactMap { $0 as? ActionItem } }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { items.forEach { $0.run = {} } }
    }
}

/// Files let go anywhere on the page go to the partition it shows.
final class DropPage: NSView {
    var drop: (([String]) -> Void)? { didSet { registerForDraggedTypes(drop == nil ? [] : [.fileURL]) } }
    private var isOver = false { didSet { needsDisplay = true } }
    private func paths(_ s: NSDraggingInfo) -> [String] {
        (s.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).map(\.path)
    }
    /// Over another partition in the strip nothing is taken: the files would go to the chosen one, not to that.
    private func takes(_ s: NSDraggingInfo) -> Bool {
        let under = superview.flatMap { hitTest($0.convert(s.draggingLocation, from: nil)) } as? PieceButton
        return drop != nil && under?.isChosen != false && !paths(s).isEmpty
    }
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { draggingUpdated(s) }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation {
        let may = takes(s)
        if may != isOver { isOver = may }
        return may ? .copy : []
    }
    override func draggingExited(_: NSDraggingInfo?) { isOver = false }
    override func draggingEnded(_: NSDraggingInfo) { isOver = false }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        guard let drop, takes(s) else { return false }
        let all = paths(s)
        // Finder waits for the answer, and the page changes.
        DispatchQueue.main.async { drop(all) }
        return true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard isOver else { return }
        let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 8), xRadius: 12, yRadius: 12)
        edge.lineWidth = 3
        NSColor.controlAccentColor.setStroke()
        edge.stroke()
    }
}

/// A page longer than the window starts from its top.
final class Flipped: NSView { override var isFlipped: Bool { true } }

final class NameField: NSTextField, NSTextFieldDelegate {
    var changed: () -> Void = {}
    func controlTextDidChange(_ n: Notification) { changed() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { changed = {} }
    }
}

/// How large a partition has to be: a slider and a number, whichever is handier.
final class SizeField: NSView {
    private let most: Int64, least: Int64, slider = NSSlider(), number = NameField(string: "")
    private(set) var size: Int64?  // nil: what is typed is not a size that fits
    var changed: () -> Void = {}

    init(_ most: Int64, least: Int64 = Gap.least, now: Int64? = nil) {
        (self.most, self.least) = (most, least)
        size = now ?? most
        super.init(frame: .zero)
        slider.minValue = Double(least)
        slider.maxValue = Double(most)
        slider.doubleValue = Double(now ?? most)
        slider.isEnabled = most > least
        slider.target = self
        slider.action = #selector(moved)
        slider.setAccessibilityLabel(L("Size"))
        number.controlSize = .large
        number.font = .systemFont(ofSize: 13)
        number.alignment = .right
        number.delegate = number
        number.changed = { [unowned self] in typed() }
        number.setAccessibilityLabel(L("Size in gigabytes"))
        number.widthAnchor.constraint(equalToConstant: 90).isActive = true
        let unit = label(L("GB of \(bytes(most))"), 13)
        keepSize(unit)
        pin(row([slider, number, unit]), to: self, NSEdgeInsets())
        write()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { changed = {} }
    }

    @objc private func moved() {
        // Whole gigabytes where there are enough of them: nobody needs 119.87.
        let unit: Double = most > 20_000_000_000 ? 1_000_000_000 : 100_000_000
        let v = slider.doubleValue
        size = v >= slider.maxValue ? most : fit(Int64((v / unit).rounded() * unit))
        write()
        changed()
    }
    private func typed() {
        let n = Double(number.stringValue.replacingOccurrences(of: ",", with: ".").filter { !$0.isWhitespace })
        // «All of it» as it was written here is all of it, though the number is rounded.
        let v = n.map { $0 == Double(shown(most)) ? most : Int64(max(0, min($0, 1e6)) * 1e9) }
        size = v.flatMap { $0 >= least && $0 <= most ? fit($0) : nil }
        if let size { slider.doubleValue = Double(size) }
        changed()
    }
    private func fit(_ n: Int64) -> Int64 { min(most, max(least, n) / Gap.step * Gap.step) }
    private func shown(_ n: Int64) -> String { String(format: most > 20_000_000_000 ? "%.1f" : "%.2f", Double(n) / 1e9) }
    private func write() {
        number.stringValue = shown(size ?? most).replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".")
    }
}

/// A click anywhere in the row chooses it, not only on the small circle.
final class ClickableRow: NSView {
    private let run: () -> Void
    init(_ content: NSView, _ run: @escaping () -> Void) {
        self.run = run
        super.init(frame: .zero)
        pin(content, to: self, NSEdgeInsets())
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseDown(with event: NSEvent) { run() }
}
