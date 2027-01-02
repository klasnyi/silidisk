import AppKit

/// All disks: external ones first, the built-in one apart and under a lock.
final class Sidebar: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private enum Row {
        case header(String)
        case disk(Disk)
        case kept(Kept)
        case nothing
    }
    private var rows: [Row] = []
    let table = NSTableView()
    var locked = false
    var picked: (Disk) -> Void = { _ in }, pickedKept: (Kept) -> Void = { _ in }

    override func loadView() {
        table.addTableColumn(NSTableColumn())
        table.headerView = nil
        table.style = .sourceList
        table.floatsGroupRows = false
        table.dataSource = self
        table.delegate = self
        table.allowsEmptySelection = true
        table.setAccessibilityLabel(L("Disks"))
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        view = scroll
    }

    func update(_ disks: [Disk], _ waiting: [Kept], selected: Disk?) {
        let external = disks.filter { $0.kind != .builtIn }
        rows =
            [.header(L("External"))] + (external.isEmpty ? [.nothing] : external.map(Row.disk)) + [.header(L("Built-in"))]
            + disks.filter { $0.kind == .builtIn }.map(Row.disk) + (waiting.isEmpty ? [] : [.header(L("Files on this Mac"))] + waiting.map(Row.kept))
        table.delegate = nil
        table.reloadData()
        table.delegate = self
        table.reloadData()
        let i = rows.firstIndex { if case .disk(let d) = $0 { d.id == selected?.id } else { false } }
        silent = true
        table.selectRowIndexes(i.map { [$0] } ?? [], byExtendingSelection: false)
        silent = false
    }
    private var silent = false

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ t: NSTableView, isGroupRow row: Int) -> Bool { if case .header = rows[row] { true } else { false } }
    func tableView(_ t: NSTableView, shouldSelectRow row: Int) -> Bool { !locked && isItem(row) }
    func tableView(_ t: NSTableView, heightOfRow row: Int) -> CGFloat { isItem(row) ? 46 : 28 }
    private func isItem(_ row: Int) -> Bool {
        switch rows[row] {
        case .disk, .kept: true
        case .header, .nothing: false
        }
    }
    func tableViewSelectionDidChange(_ n: Notification) {
        guard !silent, rows.indices.contains(table.selectedRow) else { return }
        switch rows[table.selectedRow] {
        case .disk(let d): picked(d)
        case .kept(let k): pickedKept(k)
        case .header, .nothing: break
        }
    }

    func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row i: Int) -> NSView? {
        let cell = NSTableCellView()
        let content: NSView
        switch rows[i] {
        case .header(let s): content = label(s, 11, .semibold, .secondaryLabelColor)
        case .nothing: content = label(L("No disks connected"), 13, .regular, .secondaryLabelColor)
        case .kept(let k):
            let lines = NSStackView(views: [label(k.name, 13, .medium), label(k.isReadable ? "\(bytes(k.bytes)), " + L("waiting for the disk") : L("the record can’t be read"), 11)])
            lines.orientation = .vertical
            lines.alignment = .leading
            lines.spacing = 1
            content = row([symbol("tray.full", 17, width: 26), lines, spacer()], spacing: 8)
        case .disk(let d):
            let format =
                d.partitions.isEmpty
                ? L("no partitions")
                : d.partitions.count > 1 ? L("\(d.partitions.count) partitions") : d.partitions[0].isDisguised ? L("protected by BitLocker") : d.partitions[0].format?.name ?? L("unrecognized")
            let lines = NSStackView(views: [label(d.name, 13, .medium), label("\(bytes(d.size)), \(format)", 11)])
            lines.orientation = .vertical
            lines.alignment = .leading
            lines.spacing = 1
            let r = row([symbol(d.kind.symbol, 17, width: 26), lines, spacer()], spacing: 8)
            if d.locked {
                let lock = symbol("lock.fill", 11)
                lock.setAccessibilityLabel(L("view only"))
                r.addArrangedSubview(lock)
            }
            content = r
        }
        content.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            content.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            content.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}
