import AppKit

/// How a page of the window is put together from its parts.
extension Browser {
    func primary(_ b: ActionButton) -> ActionButton {
        b.keyEquivalent = "\r"
        return b
    }

    func heading(_ title: String, _ note: String) -> NSView { column([label(title, 22, .bold), text(note)], spacing: 4) }

    func header(_ d: Disk, _ name: NSView?, _ buttons: [NSView]) -> NSView {
        row(
            [
                symbol(d.kind.symbol, 34, .controlAccentColor, width: 50),
                column([name ?? label(d.name, 22, .bold), label(d.title, 13, .regular, .secondaryLabelColor)], spacing: 2),
            ] + buttons)
    }

    /// A symbol of any size stands level with the first line of the text beside it.
    func firstLine(_ v: NSView) -> NSView {
        v.heightAnchor.constraint(equalToConstant: 16).isActive = true
        return v
    }

    func put(_ v: NSView) {
        pages.view.subviews.forEach { $0.removeFromSuperview() }
        pin(v, to: pages.view, NSEdgeInsets())
    }

    /// The buttons stay in their place, a long page scrolls above them. `last`: what the person has to read before pressing them is never scrolled away.
    func show(_ body: [NSView], last: NSView? = nil, left: [NSView] = [], right: [NSView] = [], drop: (([String]) -> Void)? = nil) {
        let v = DropPage()
        v.drop = drop
        let inside = Flipped()
        let scroll = NSScrollView()
        let buttons = row(left + [spacer()] + right)
        let footer = last.map { column([$0, buttons], spacing: 16) } ?? buttons
        pin(column(body, spacing: 14), to: inside, NSEdgeInsets(top: 18, left: 28, bottom: 14, right: 28))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = inside
        for s in [scroll, footer, inside] { s.translatesAutoresizingMaskIntoConstraints = false }
        v.addSubview(scroll)
        v.addSubview(footer)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: v.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: v.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            inside.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            inside.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            inside.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor),
            footer.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 28),
            footer.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -28),
            footer.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -22),
        ])
        put(v)
    }

    /// One of the views takes all the height that is left.
    func fill(_ body: [NSView]) {
        let v = NSView()
        let c = column(body, spacing: 11)
        c.distribution = .fill
        c.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(c)
        NSLayoutConstraint.activate([
            c.topAnchor.constraint(equalTo: v.safeAreaLayoutGuide.topAnchor, constant: 18), c.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 28),
            c.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -28), c.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -18),
        ])
        put(v)
    }

    func message(_ icon: String, _ color: NSColor, _ title: String, _ note: String?, _ buttons: [NSView], extra: [NSView] = []) {
        var views: [NSView] = [symbol(icon, 52, color), label(title, 20, .bold)]
        if let note {
            let t = text(note)
            t.alignment = .center
            t.widthAnchor.constraint(lessThanOrEqualToConstant: 420).isActive = true
            views.append(t)
        }
        views += extra
        if !buttons.isEmpty { views.append(row(buttons)) }
        let s = NSStackView(views: views)
        let v = NSView()
        s.orientation = .vertical
        s.alignment = .centerX
        s.spacing = 10
        s.setCustomSpacing(18, after: views[0])
        if views.count > 2 { s.setCustomSpacing(20, after: views[note == nil ? 1 : 2]) }
        s.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(s)
        NSLayoutConstraint.activate([
            s.centerXAnchor.constraint(equalTo: v.centerXAnchor),
            s.centerYAnchor.constraint(equalTo: v.safeAreaLayoutGuide.centerYAnchor, constant: -16),
            s.widthAnchor.constraint(lessThanOrEqualTo: v.widthAnchor, constant: -56),
        ])
        put(v)
    }
}
