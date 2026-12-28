import AppKit
import UniformTypeIdentifiers

/// Keys as in Finder: Return is for the button «Done» of the page, so a folder is opened with ⌘↓, and files go with ⌘⌫.
final class FilesTable: NSTableView {
    var enter: () -> Void = {}, remove: () -> Void = {}
    override func keyDown(with e: NSEvent) {
        switch (e.keyCode, e.modifierFlags.contains(.command)) {
        case (125, true): enter()
        case (51, true): remove()
        default: super.keyDown(with: e)
        }
    }
}

extension FilesPage: NSTableViewDataSource, NSTableViewDelegate, NSFilePromiseProviderDelegate {
    func numberOfRows(in _: NSTableView) -> Int { look.things.count }
    func tableViewSelectionDidChange(_: Notification) { selectionChanged() }

    func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row i: Int) -> NSView? {
        let thing = look.things[i]
        let cell = NSTableCellView()
        let content: NSView
        switch column?.identifier.rawValue {
        case "name":
            let icon = NSImageView(image: NSWorkspace.shared.icon(for: thing.isFolder ? .folder : UTType(filenameExtension: (thing.name as NSString).pathExtension) ?? .data))
            icon.widthAnchor.constraint(equalToConstant: 16).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 16).isActive = true
            content = Silidisk.row([icon, label(shown(thing.name), 13, .regular, thing.why == nil ? .labelColor : .secondaryLabelColor)], spacing: 6)
        case "changed":
            content = label(Date(timeIntervalSince1970: Double(thing.changed) / 1e9).formatted(Date.FormatStyle(date: .numeric, time: .omitted, locale: locale)), 12, .regular, .secondaryLabelColor)
        default:
            let size = label(thing.isFolder ? "—" : bytes(thing.size), 12, .regular, .secondaryLabelColor)
            size.alignment = .right
            content = size
        }
        content.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2), content.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            content.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    // From Finder.
    func tableView(_ t: NSTableView, validateDrop info: NSDraggingInfo, proposedRow i: Int, proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
        guard info.draggingSource as? NSTableView !== t, carrier == nil, files.onlyRead == nil, look.whole else { return [] }
        // On a folder, into it; anywhere else, beside the others.
        let into = op == .on && look.things.indices.contains(i) && look.things[i].isFolder && look.things[i].why == nil
        t.setDropRow(into ? i : -1, dropOperation: .on)
        return .copy
    }
    func tableView(_ t: NSTableView, acceptDrop info: NSDraggingInfo, row i: Int, dropOperation _: NSTableView.DropOperation) -> Bool {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        let to = i >= 0 ? look.things[i] : folder
        // Finder waits for the answer, and the page changes.
        DispatchQueue.main.async { [self] in put(urls.map(\.path), to) }
        return true
    }

    // To Finder: it gets a promise, and the file comes when it is let go.
    func tableView(_: NSTableView, pasteboardWriterForRow i: Int) -> NSPasteboardWriting? {
        let thing = look.things[i]
        guard thing.why == nil, carrier == nil else { return nil }
        let type = thing.isFolder ? UTType.folder : UTType(filenameExtension: (thing.name as NSString).pathExtension) ?? .data
        let p = NSFilePromiseProvider(fileType: type.identifier, delegate: self)
        p.userInfo = thing
        return p
    }
    /// With «/» instead of «:», as Finder shows it, it takes nothing and says nothing.
    func filePromiseProvider(_ p: NSFilePromiseProvider, fileNameForType _: String) -> String { (p.userInfo as! Thing).name }
    func operationQueue(for _: NSFilePromiseProvider) -> OperationQueue { promises }
    func filePromiseProvider(_ p: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler done: @escaping (Error?) -> Void) {
        var thing = p.userInfo as! Thing
        thing.name = url.lastPathComponent  // Finder has given it a free name
        DispatchQueue.main.async { [self] in
            guard browser.filesPage === self else { return done(CocoaError(.userCancelled)) }
            // Why it has not come is said by the page itself.
            take([thing], url.deletingLastPathComponent().path) { error in
                done(error == nil && access(url.path, F_OK) == 0 ? nil : CocoaError(.userCancelled))
            }
        }
    }
}
