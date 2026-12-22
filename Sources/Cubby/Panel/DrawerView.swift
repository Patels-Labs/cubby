import AppKit
import NightKit

/// The glass drawer: pinboard rail on the left; title, search, card list and hints on the right.
/// Reads from the store and performs every clip/pinboard action (pasting itself is `onPaste`, owned by the controller).
final class DrawerView: NSView {
    enum ListID: Equatable { case history, board(Int64) }

    let search = SearchField()
    let list = ClipList()
    var onPaste: ([Clip], Bool) -> Void = { _, _ in }
    var onPasteText: (String) -> Void = { _ in }
    var onPreview: () -> Void = {}
    var onSelectionChange: () -> Void = {}
    var onNewText: () -> Void = {}
    var onSettings: () -> Void = {}
    var store = Store.shared

    private let rail = NSStackView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private let moreButton = IconButton(symbol: "ellipsis", tip: "More")
    private let filterButton = IconButton(symbol: "line.3.horizontal.decrease", tip: "Filters (⌘F)")
    private let tray = FilterTray()
    private var listUnderSearch: NSLayoutConstraint!
    private var listUnderTray: NSLayoutConstraint!
    private(set) var filter = Filter()
    private let hints = HintBar()
    private let empty = EmptyState()
    private var railButtons: [(ListID, RailButton)] = []
    private var editor: InlineEditor?
    private var undo: (() -> Void)?

    private(set) var current: ListID = .history
    private(set) var pinboards: [Pinboard] = []
    private var query = ""

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true // the controller slides this layer in and out

        // One sheet of glass. The rail sits on the clear glass; the page beside it (title, search, clips) is frosted
        // further so it reads as the solid part, with no divider between them (design system §7, Settings window).
        let glass = GlassView(frame: .zero, radius: Theme.radius, tint: NSColor.windowBackgroundColor.withAlphaComponent(0.2))
        glass.autoresizingMask = [.width, .height]
        let page = PageBackground()
        rail.orientation = .vertical
        rail.spacing = 6
        rail.alignment = .centerX

        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        countLabel.font = .systemFont(ofSize: 12)
        countLabel.textColor = .tertiaryLabelColor
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let titleRow = NSStackView(views: [titleLabel, countLabel, spacer,
                                           filterButton, moreButton])
        titleRow.spacing = 8
        titleRow.alignment = .firstBaseline
        titleRow.setCustomSpacing(6, after: titleLabel)
        moreButton.target = self
        moreButton.action = #selector(moreClicked)
        filterButton.target = self
        filterButton.action = #selector(filterClicked)

        let gear = IconButton(symbol: "gearshape", tip: "Settings (⌘,)")
        gear.target = self
        gear.action = #selector(gearClicked)
        tray.isHidden = true
        addSubview(glass)
        glass.content.addSubview(lensHost)
        lensHost.addSubview(lens)
        lens.wantsLayer = true
        LayerLens.style(lens.layer!, radius: 10)
        lens.isHidden = true
        for v in [page, rail, gear, titleRow, search, tray, list, hints, empty] {
            v.translatesAutoresizingMaskIntoConstraints = false
            glass.content.addSubview(v)
        }
        lensHost.translatesAutoresizingMaskIntoConstraints = false
        let p = Theme.padding, railW = Theme.railWidth
        NSLayoutConstraint.activate([
            lensHost.leadingAnchor.constraint(equalTo: leadingAnchor), lensHost.trailingAnchor.constraint(equalTo: trailingAnchor),
            lensHost.topAnchor.constraint(equalTo: topAnchor), lensHost.bottomAnchor.constraint(equalTo: bottomAnchor),
            page.leadingAnchor.constraint(equalTo: leadingAnchor, constant: railW), page.trailingAnchor.constraint(equalTo: trailingAnchor),
            page.topAnchor.constraint(equalTo: topAnchor), page.bottomAnchor.constraint(equalTo: bottomAnchor),
            rail.centerXAnchor.constraint(equalTo: leadingAnchor, constant: railW / 2), rail.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            gear.centerXAnchor.constraint(equalTo: rail.centerXAnchor), gear.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),

            titleRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: railW + p + 2),
            titleRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -p + 4),
            titleRow.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            search.leadingAnchor.constraint(equalTo: leadingAnchor, constant: railW + 12),
            search.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            search.topAnchor.constraint(equalTo: titleRow.bottomAnchor, constant: 10),
            list.leadingAnchor.constraint(equalTo: leadingAnchor, constant: railW),
            list.trailingAnchor.constraint(equalTo: trailingAnchor),
            tray.leadingAnchor.constraint(equalTo: search.leadingAnchor, constant: 2),
            tray.trailingAnchor.constraint(equalTo: search.trailingAnchor, constant: -2),
            tray.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 2),
            list.bottomAnchor.constraint(equalTo: hints.topAnchor, constant: -4),
            hints.leadingAnchor.constraint(equalTo: leadingAnchor, constant: railW + p + 2),
            hints.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -p),
            hints.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            hints.heightAnchor.constraint(equalToConstant: Theme.hintHeight),
            empty.centerXAnchor.constraint(equalTo: list.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: list.centerYAnchor, constant: -20),
        ])
        listUnderSearch = list.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 4)
        listUnderTray = list.topAnchor.constraint(equalTo: tray.bottomAnchor, constant: 2)
        listUnderSearch.isActive = true
        tray.onChange = { [weak self] f in self?.setFilter(f) }
        hints.set(keys: [("↩", "Paste"), ("⇧↩", "Plain"), ("Space", "Preview"), ("⇥", "Lists")], trailing: "")
        search.onChange = { [weak self] q in self?.searchChanged(q) }
        search.onBackspaceEmpty = { [weak self] in self?.removeLastFilter() }
        search.onMoveDown = { [weak self] in self?.focusList() }

        let t = list.table
        t.onTab = { [weak self] back in self?.cycleList(back: back) }
        t.onActivate = { [weak self] plain in self?.paste(plain: plain) }
        t.onQuick = { [weak self] n, plain in
            guard let self, self.list.clips.indices.contains(n - 1) else { return }
            self.onPaste([self.list.clips[n - 1]], plain)
        }
        t.onCopy = { [weak self] in self?.copy(self?.list.selectedClips ?? []) }
        t.onDelete = { [weak self] in self?.delete(self?.list.selectedClips ?? []) }
        t.onUndo = { [weak self] in self?.performUndo() }
        t.onNewPinboard = { [weak self] in self?.newPinboard(pinning: []) }
        t.onFind = { [weak self] in self?.filterClicked() }
        t.onPreview = { [weak self] in self?.onPreview() }
        t.onNewText = { [weak self] in self?.onNewText() }
        t.onMerge = { [weak self] in self?.merge(self?.list.selectedClips ?? [], .lines) }
        list.onSelectionChange = { [weak self] in self?.onSelectionChange() }
        list.menuProvider = { [weak self] clips in self?.clipMenu(clips) ?? NSMenu() }
        list.onCardAction = { [weak self] clip, action, view in self?.cardAction(clip, action, view) }
        list.onReorder = { [weak self] ids in
            guard let self, case .board(let b) = self.current else { return }
            self.store.reorder(board: b, ids)
        }
        NotificationCenter.default.addObserver(forName: Store.changed, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.window?.isVisible == true else { return }
            self.reload(keepSelection: true)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        placeLens(animated: false)
    }

    // MARK: the rail's lens

    private let lensHost = NSView()  // under the rail buttons, over the glass
    private let lens = NSView()
    private var lensTarget: ListID?

    /// The lens sits under the selected rail entry and glides to a new one (motion.glide), stretching up to 8% along
    /// its travel. Reduce Motion: it fades across instead.
    private func placeLens(animated: Bool) {
        guard let button = railButtons.first(where: { $0.0 == current })?.1, button.superview != nil else { lens.isHidden = true; return }
        let target = button.convert(button.bounds, to: lensHost)
        let from = lens.layer?.presentation()?.frame ?? lens.frame
        let moving = animated && !lens.isHidden && from.origin != target.origin && lensTarget != current
        lensTarget = current
        lens.isHidden = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lens.frame = target
        CATransaction.commit()
        guard moving, let l = lens.layer else { return }
        if Motion.isReduced {
            let f = CABasicAnimation(keyPath: "opacity")
            f.fromValue = 0
            f.duration = 0.15
            l.add(f, forKey: "fade")
            return
        }
        let slide = Motion.glide.layer("position")
        slide.fromValue = NSValue(point: from.origin)
        slide.toValue = NSValue(point: target.origin)
        l.add(slide, forKey: "glide")
        let stretch = CAKeyframeAnimation(keyPath: "bounds.size.height")
        stretch.values = [from.height, target.height * 1.08, target.height]
        stretch.keyTimes = [0, 0.35, 1]
        stretch.duration = Motion.glide.spec.duration
        stretch.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        l.add(stretch, forKey: "stretch")
    }

    /// The drawer's frame on screen (for the toast), valid even while hidden.
    var screenRect: NSRect { window?.convertToScreen(convert(bounds, to: nil)) ?? .zero }

    func toast(_ text: String, undo: (() -> Void)? = nil) {
        self.undo = undo
        Toast.shared.show(text, action: undo.map { u in ("Undo", { [weak self] in self?.undo = nil; u() }) }, in: screenRect)
    }

    func focusList() { window?.makeFirstResponder(list.table) }

    func select(_ id: ListID) {
        current = id
        reload(keepSelection: false)
    }

    /// ⇥ / ⇧⇥ walk History → each pinboard → back around.
    func cycleList(back: Bool) {
        let ids = railButtons.map(\.0)
        guard let i = ids.firstIndex(of: current), !ids.isEmpty else { return }
        select(ids[(i + (back ? ids.count - 1 : 1)) % ids.count])
    }

    /// The app the drawer was opened over (for pinboards that follow apps).
    private(set) var frontApp: String?

    func resetForShow(frontApp: String? = nil) {
        self.frontApp = frontApp
        dismissColors()
        current = frontApp.flatMap(store.board(forApp:)).map { .board($0) } ?? .history
        endEditing(commit: true)
        search.field.stringValue = ""
        query = ""
        filter = Filter()
        showTray(false)
        updateChips()
        reload(keepSelection: false)
        focusList()
    }

    func reload(keepSelection: Bool) {
        let boards = store.pinboards()
        if boards != pinboards || railButtons.isEmpty { pinboards = boards; buildRail() }
        var boardID: Int64?
        if case .board(let id) = current {
            if boards.contains(where: { $0.id == id }) { boardID = id } else { current = .history }
        }
        for (lid, b) in railButtons { b.selected = lid == current }
        layoutSubtreeIfNeeded()
        placeLens(animated: true)

        let shown = store.search(query, filter: filter, board: boardID)
        filterButton.contentTintColor = filter.isEmpty ? .secondaryLabelColor : Ink.adaptive
        if !tray.isHidden { tray.update(filter, apps: store.topApps()) }
        let name = boardID.flatMap { id in boards.first { $0.id == id }?.name } ?? "History"
        titleLabel.stringValue = name
        countLabel.stringValue = "\(shown.count) clip\(shown.count == 1 ? "" : "s")"
        if let id = boardID, let app = frontApp, boards.first(where: { $0.id == id })?.apps.contains(app) == true {
            countLabel.stringValue += " · for \(AppInfo.name(app))"
        }
        list.show(shown, grouped: boardID == nil, keepSelection: keepSelection, reorderable: boardID != nil && query.isEmpty && filter.isEmpty)
        empty.isHidden = !shown.isEmpty
        if !query.isEmpty || !filter.isEmpty {
            let what = query.trimmingCharacters(in: .whitespaces)
            empty.set(symbol: "magnifyingglass", title: "Nothing found",
                      subtitle: what.isEmpty ? "No clips match these filters." : "No clips match “\(what)”.")
        } else if boardID == nil {
            empty.set(symbol: "list.clipboard", title: "Nothing copied yet", subtitle: "Copy text, images, links or files and they'll show up here.")
        } else {
            empty.set(symbol: "pin", title: "\(name) is empty", subtitle: "Pin clips here from their card, or drag them onto this pinboard in the rail.")
        }
    }

    private func buildRail() {
        rail.arrangedSubviews.forEach { $0.removeFromSuperview() }
        railButtons = [(.history, RailButton(symbol: "clock", tip: "History"))]
        for b in pinboards {
            let button = RailButton(board: b)
            button.menu = boardMenu(b)
            button.onDrop = { [weak self] ids in self?.pin(ids: ids, to: b) }
            railButtons.append((.board(b.id), button))
        }
        for (id, b) in railButtons {
            b.onClick = { [weak self] in self?.select(id) }
            rail.addArrangedSubview(b)
            if id == .history { rail.setCustomSpacing(14, after: b) } // space, not a line, sets History apart
        }
        let add = RailButton(symbol: "plus", tip: "New Pinboard (⇧⌘N)", isAdd: true)
        add.onClick = { [weak self] in self?.newPinboard(pinning: []) }
        rail.addArrangedSubview(add)
    }

    // MARK: search + filters

    private func searchChanged(_ text: String) {
        let p = SearchTokens.peel(text, apps: store.topApps(limit: 50), boards: pinboards)
        if !p.kinds.isEmpty || !p.apps.isEmpty || p.board != nil {
            filter.kinds.formUnion(p.kinds)
            filter.apps.formUnion(p.apps)
            if let b = p.board { current = .board(b) }
            search.field.stringValue = p.text
            updateChips()
        }
        query = p.text
        reload(keepSelection: false)
    }

    private func setFilter(_ f: Filter) {
        filter = f
        updateChips()
        reload(keepSelection: false)
    }

    private func removeLastFilter() {
        if filter.date != nil { filter.date = nil } else if let a = filter.apps.sorted().last { filter.apps.remove(a) } else if let k = filter.kinds.max(by: { $0.rawValue < $1.rawValue }) { filter.kinds.remove(k) }
        setFilter(filter)
    }

    private func updateChips() {
        let apps = store.topApps(limit: 50)
        var chips: [(title: String, remove: () -> Void)] = []
        for k in filter.kinds.sorted(by: { $0.rawValue < $1.rawValue }) {
            chips.append((k.label, { [weak self] in guard let self else { return }; self.filter.kinds.remove(k); self.setFilter(self.filter) }))
        }
        for a in filter.apps.sorted() {
            chips.append((apps.first { $0.bundleID == a }?.name ?? a, { [weak self] in guard let self else { return }; self.filter.apps.remove(a); self.setFilter(self.filter) }))
        }
        if let d = filter.date {
            chips.append((d.label, { [weak self] in guard let self else { return }; self.filter.date = nil; self.setFilter(self.filter) }))
        }
        search.setChips(chips)
    }

    private func showTray(_ on: Bool) {
        tray.isHidden = !on
        listUnderSearch.isActive = !on
        listUnderTray.isActive = on
        if on { tray.update(filter, apps: store.topApps()) }
    }

    @objc private func filterClicked() { showTray(tray.isHidden) }
    @objc private func gearClicked() { onSettings() }

    // MARK: clip actions

    private func paste(plain: Bool) {
        let clips = list.selectedClips
        if !clips.isEmpty { onPaste(clips, plain) }
    }

    private func copy(_ clips: [Clip]) {
        guard !clips.isEmpty, PasteboardWriter.write(clips, plain: false, store: store) else { return }
        list.glint(clips.map(\.id))
        toast(clips.count == 1 ? "Copied" : "Copied \(clips.count) clips")
    }

    private func delete(_ clips: [Clip]) {
        guard !clips.isEmpty else { return }
        let ids = clips.map(\.id)
        store.delete(ids)
        reload(keepSelection: true)
        toast(clips.count == 1 ? "Deleted" : "Deleted \(clips.count) clips") { [weak self] in self?.store.restore(ids) }
    }

    /// Joins the text of several clips (in drawer order) into a new clip at the top of History, selected.
    private func merge(_ clips: [Clip], _ style: MergeStyle) {
        guard clips.count > 1 else { return toast("Select two or more clips to merge") }
        var parts: [String] = []
        for c in clips {
            switch c.kind {
            case .text: if let s = store.payload(c.id).flatMap(Classifier.string) ?? c.text { parts.append(s) }
            case .link, .color: if let s = c.text { parts.append(s) }
            default: break
            }
        }
        let skipped = clips.count - parts.count
        guard parts.count > 1 else { return toast("Only text, links and colours can be merged") }
        let text = style.join(parts)
        let items = [PayloadItem(types: ["public.utf8-plain-text"], data: ["public.utf8-plain-text": Data(text.utf8)])]
        let isNew = !store.exists(checksum: Classifier.analyze(items).checksum)
        guard let id = ClipboardWatcher.ingest(items, bundleID: Bundle.main.bundleIdentifier, appName: "Cubby", date: Date(),
                                               store: store, latePreviews: false) else { return }
        if case .board = current { select(.history) }
        reload(keepSelection: false)
        list.select(id: id)
        let note = "Merged \(parts.count)" + (skipped > 0 ? " · skipped \(skipped)" : "")
        toast(note, undo: isNew ? { [weak self] in self?.store.delete([id]) } : nil)
    }

    private func markSecret(_ clips: [Clip], _ secret: Bool) {
        let ids = clips.map(\.id)
        store.setSecret(ids, secret)
        reload(keepSelection: true)
        let n = clips.count == 1 ? "" : " (\(clips.count))"
        let when = Settings.secretLifetime.map { " · deletes in \(Int($0 / 60)) min" } ?? ""
        toast(secret ? "Marked as secret\(n)\(when)" : "No longer secret\(n)") { [weak self] in
            guard let self else { return }
            for c in clips { self.store.setSecret([c.id], c.sensitive) } // back to how each one was
        }
    }

    private func pin(_ clips: [Clip], to board: Pinboard) { pin(ids: clips.map(\.id), to: board) }

    private func pin(ids: [Int64], to board: Pinboard) {
        guard !ids.isEmpty else { return }
        store.pin(ids, to: board.id)
        toast("Pinned to \(board.name)")
    }

    private func unpin(_ clips: [Clip]) {
        let pinned = clips.filter { $0.pinboard != nil }
        guard !pinned.isEmpty else { return }
        store.unpin(pinned.map(\.id))
        toast("Unpinned") { [weak self] in
            guard let self else { return }
            for c in pinned { if let b = c.pinboard { self.store.pin([c.id], to: b.id) } }
        }
    }

    private func performUndo() {
        guard let u = undo else { return NSSound.beep() }
        undo = nil
        u()
        toast("Undone")
    }

    private func cardAction(_ clip: Clip, _ action: CardView.Action, _ view: NSView) {
        switch action {
        case .copy: copy([clip])
        case .pin: pinMenu([clip]).popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 4), in: view)
        case .more: clipMenu([clip]).popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 4), in: view)
        }
    }

    // MARK: menus

    private func clipMenu(_ clips: [Clip]) -> NSMenu {
        let m = NSMenu()
        m.addItem(ActionItem("Paste", key: "\r") { [weak self] in self?.onPaste(clips, false) })
        m.addItem(ActionItem("Paste as Plain Text", key: "\r", mods: .shift) { [weak self] in self?.onPaste(clips, true) })
        m.addItem(ActionItem("Copy", key: "c", mods: .command) { [weak self] in self?.copy(clips) })
        if clips.count == 1, let original = clips[0].preview.originalURL {
            m.addItem(ActionItem("Paste Original Link") { [weak self] in self?.onPasteText(original) })
        }
        if clips.count > 1 {
            let merge = NSMenuItem(title: "Merge", action: nil, keyEquivalent: "")
            merge.submenu = NSMenu()
            for style in MergeStyle.allCases {
                let item = ActionItem(style.title, key: style == .lines ? "m" : "") { [weak self] in self?.merge(clips, style) }
                merge.submenu?.addItem(item)
            }
            m.addItem(merge)
        }
        m.addItem(.separator())
        let pin = NSMenuItem(title: "Pin to", action: nil, keyEquivalent: "")
        pin.submenu = pinMenu(clips)
        m.addItem(pin)
        if clips.contains(where: { $0.pinboard != nil }) { m.addItem(ActionItem("Unpin") { [weak self] in self?.unpin(clips) }) }
        if clips.count == 1 { m.addItem(ActionItem("Rename…") { [weak self] in self?.beginRename(clips[0]) }) }
        let allSecret = clips.allSatisfy(\.sensitive)
        m.addItem(ActionItem(allSecret ? "Mark as Not Secret" : "Mark as Secret") { [weak self] in self?.markSecret(clips, !allSecret) })
        m.addItem(.separator())
        m.addItem(ActionItem("Delete", key: "\u{8}", mods: []) { [weak self] in self?.delete(clips) })
        return m
    }

    private func pinMenu(_ clips: [Clip]) -> NSMenu {
        let m = NSMenu()
        for b in pinboards {
            let pinnedHere = clips.allSatisfy { $0.pinboard?.id == b.id }
            // The ticked board toggles: choosing it again unpins.
            let item = ActionItem(b.name) { [weak self] in pinnedHere ? self?.unpin(clips) : self?.pin(clips, to: b) }
            item.state = pinnedHere ? .on : .off
            m.addItem(item)
        }
        if !pinboards.isEmpty { m.addItem(.separator()) }
        m.addItem(ActionItem("New Pinboard…") { [weak self] in self?.newPinboard(pinning: clips) })
        if clips.contains(where: { $0.pinboard != nil }) { m.addItem(ActionItem("Unpin") { [weak self] in self?.unpin(clips) }) }
        return m
    }

    private func boardMenu(_ b: Pinboard) -> NSMenu {
        let m = NSMenu()
        m.addItem(ActionItem("Rename…") { [weak self] in self?.select(.board(b.id)); self?.beginRenameBoard(b) })
        m.addItem(ActionItem("Color…") { [weak self] in self?.showColors(for: b) })
        m.addItem(followMenu(b))
        m.addItem(ActionItem("Move Up") { [weak self] in self?.store.movePinboard(b.id, by: -1); self?.reload(keepSelection: true) })
        m.addItem(ActionItem("Move Down") { [weak self] in self?.store.movePinboard(b.id, by: 1); self?.reload(keepSelection: true) })
        m.addItem(.separator())
        m.addItem(ActionItem("Delete Pinboard") { [weak self] in
            guard let self else { return }
            self.store.deletePinboard(b.id)
            self.reload(keepSelection: false)
            self.toast("Deleted “\(b.name)”") { [weak self] in self?.store.restorePinboard(b.id) }
        })
        return m
    }

    /// "Show for App ▸": the app you were just in, running apps, and the apps already bound (✓, click to remove).
    private func followMenu(_ b: Pinboard) -> NSMenuItem {
        let item = NSMenuItem(title: "Show for App", action: nil, keyEquivalent: "")
        let m = NSMenu()
        func toggle(_ id: String) -> ActionItem {
            let bound = b.apps.contains(id)
            let i = ActionItem(AppInfo.name(id)) { [weak self] in
                guard let self else { return }
                if bound { self.store.unbindApp(id) } else { self.store.bindApp(id, to: b.id) }
                self.reload(keepSelection: true)
                self.toast(bound ? "\(b.name) no longer follows \(AppInfo.name(id))" : "\(b.name) opens for \(AppInfo.name(id))")
            }
            i.state = bound ? .on : .off
            return i
        }
        if let front = frontApp { m.addItem(toggle(front)) }
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil && $0.bundleIdentifier != Bundle.main.bundleIdentifier
                && $0.bundleIdentifier != frontApp && !b.apps.contains($0.bundleIdentifier!) }
            .compactMap(\.bundleIdentifier)
            .sorted { AppInfo.name($0).localizedCaseInsensitiveCompare(AppInfo.name($1)) == .orderedAscending }
        if !running.isEmpty {
            let r = NSMenuItem(title: "Running Apps", action: nil, keyEquivalent: "")
            r.submenu = NSMenu()
            running.forEach { r.submenu?.addItem(toggle($0)) }
            m.addItem(r)
        }
        let others = b.apps.filter { $0 != frontApp }
        if !others.isEmpty {
            m.addItem(.separator())
            others.forEach { m.addItem(toggle($0)) }
        }
        item.submenu = m
        return item
    }

    @objc private func moreClicked() {
        let m: NSMenu
        if case .board(let id) = current, let b = pinboards.first(where: { $0.id == id }) { m = boardMenu(b) } else {
            m = NSMenu()
            m.addItem(ActionItem("New Pinboard", key: "n", mods: [.command, .shift]) { [weak self] in self?.newPinboard(pinning: []) })
            m.addItem(ActionItem("New Text Clip…", key: "n") { [weak self] in self?.onNewText() })
            m.addItem(.separator())
            m.addItem(ActionItem("Settings…", key: ",") { [weak self] in self?.onSettings() })
        }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: moreButton.bounds.height + 4), in: moreButton)
    }

    // MARK: pinboard colour

    private var swatchBar: SwatchBar?
    private var swatchMonitor: Any?

    /// The colour choices spring out of the pinboard's rail tile (scale.appear, motion.bouncy).
    private func showColors(for b: Pinboard) {
        dismissColors()
        guard let tile = railButtons.first(where: { $0.0 == .board(b.id) })?.1 else { return }
        let bar = SwatchBar(colors: Store.swatches, current: b.rgb) { [weak self] rgb in
            self?.store.recolorPinboard(b.id, rgb: rgb)
            self?.reload(keepSelection: true)
            self?.dismissColors()
        }
        let r = tile.convert(tile.bounds, to: self)
        bar.setFrameOrigin(NSPoint(x: r.maxX + 6, y: r.midY - bar.frame.height / 2))
        addSubview(bar)
        bar.springIn(from: 0.94, dx: -10, dy: 0, motion: .bouncy)
        swatchBar = bar
        swatchMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
            if let bar = self?.swatchBar, !bar.bounds.contains(bar.convert(e.locationInWindow, from: nil)) { self?.dismissColors() }
            return e
        }
    }

    func demoRename() { if let c = list.clips.first { list.select(id: c.id); beginRename(c) } }
    func demoColors() { if let b = pinboards.first { showColors(for: b) } }
    func demoReorder() {
        guard let b = pinboards.first else { return }
        select(.board(b.id))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [list] in if let last = list.clips.last { list.move([last.id], toRow: 0) } }
    }
    func demoFilters() { filter.kinds = [.link]; updateChips(); showTray(true); reload(keepSelection: false) }

    /// Esc closes the colour choices first. Returns whether there was something to close.
    @discardableResult func dismissColors() -> Bool {
        if let m = swatchMonitor { NSEvent.removeMonitor(m) }
        swatchMonitor = nil
        guard let bar = swatchBar else { return false }
        swatchBar = nil
        bar.springOut(to: 0.97)
        NSAnimationContext.runAnimationGroup({ $0.duration = Motion.quick.spec.duration; bar.animator().alphaValue = 0 }) { bar.removeFromSuperview() }
        return true
    }

    // MARK: pinboards + inline rename

    private func newPinboard(pinning clips: [Clip]) {
        let b = store.createPinboard()
        if !clips.isEmpty { store.pin(clips.map(\.id), to: b.id) }
        select(.board(b.id))
        beginRenameBoard(b)
    }

    private func beginRenameBoard(_ b: Pinboard) {
        let r = titleLabel.convert(titleLabel.bounds, to: self)
        let frame = NSRect(x: r.minX - 10, y: r.midY - 15, width: bounds.width - r.minX - 80, height: 30)
        beginEditing(frame: frame, text: b.name, placeholder: "Pinboard name", font: titleLabel.font!) { [weak self] name in
            guard let self, let name else { return }
            self.store.renamePinboard(b.id, to: name)
            self.reload(keepSelection: true)
        }
    }

    private func beginRename(_ c: Clip) {
        guard let row = list.row(of: c.id) else { return }
        list.table.scrollRowToVisible(row)
        let r = list.table.convert(list.table.rect(ofRow: row), to: self)
        let frame = NSRect(x: r.minX + 18, y: r.maxY - Theme.cardGap - CardView.bodyTop - 23, width: r.width - 36, height: 28) // inside the card
        beginEditing(frame: frame, text: c.customTitle ?? "", placeholder: "Name this clip", font: CardView.titleFont) { [weak self] title in
            guard let self, let title else { return }
            self.store.rename(c.id, to: title)
            self.reload(keepSelection: true)
        }
    }

    private func beginEditing(frame: NSRect, text: String, placeholder: String, font: NSFont, done: @escaping (String?) -> Void) {
        endEditing(commit: true)
        let e = InlineEditor(frame: frame)
        e.stringValue = text
        e.placeholderString = placeholder
        e.font = font
        e.onDone = { [weak self, weak e] value in
            guard let self, let e, self.editor === e else { return }
            self.editor = nil
            e.removeFromSuperview()
            done(value)
            self.focusList()
        }
        addSubview(e)
        editor = e
        window?.makeFirstResponder(e)
        e.currentEditor()?.selectAll(nil)
    }

    private func endEditing(commit: Bool) { editor?.finish(commit: commit) }
}

/// Menu item that runs a closure.
final class ActionItem: NSMenuItem {
    private let handler: () -> Void
    init(_ title: String, key: String = "", mods: NSEvent.ModifierFlags = .command, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        keyEquivalentModifierMask = mods
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { handler() }
}

/// Text field laid over a card title or the pinboard name: a quiet capsule, no bezel or focus ring.
/// ↩ or clicking away commits, Esc cancels.
final class InlineEditor: NSTextField, NSTextFieldDelegate {
    override class var cellClass: AnyClass? { get { CenteredFieldCell.self } set {} }
    var onDone: (String?) -> Void = { _ in }
    private var finished = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBezeled = false
        drawsBackground = false
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = frame.height / 2
        layer?.borderWidth = 0.5
        delegate = self
        viewDidChangeEffectiveAppearance()
    }

    // Opaque, so the card text under it doesn't show through while you type.
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.15).cgColor
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func finish(commit: Bool) {
        guard !finished else { return }
        finished = true
        onDone(commit ? stringValue : nil)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(insertNewline(_:)): finish(commit: true)
        case #selector(cancelOperation(_:)): finish(commit: false)
        default: return false
        }
        return true
    }

    func controlTextDidEndEditing(_ obj: Notification) { finish(commit: true) }
}

/// The page beside the rail: frostier than the clear glass the rail sits on, rounded on the drawer's right corners.
final class PageBackground: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = Theme.radius
        layer?.cornerCurve = .continuous
        layer?.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.45).cgColor }
}

/// A rail entry: History (symbol), a pinboard (colour tile with its initial, and a drop target for cards), or "+".
final class RailButton: NSView {
    var onClick: () -> Void = {}
    var onDrop: (([Int64]) -> Void)? { didSet { registerForDraggedTypes(onDrop == nil ? [] : [ClipList.clipType]) } }
    var selected = false { didSet { if selected != oldValue { needsDisplay = true; tint() } } }
    private var hover = false { didSet { if hover != oldValue { needsDisplay = true } } }
    private let glyph = NSImageView()
    private var isAdd = false

    /// The selected glyph takes ink; that is the lens's only colour.
    private func tint() { glyph.contentTintColor = isAdd ? .tertiaryLabelColor : selected ? Ink.adaptive : .secondaryLabelColor }

    init(symbol: String, tip: String, isAdd: Bool = false) {
        super.init(frame: .zero)
        setup(tip: tip)
        glyph.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        glyph.symbolConfiguration = .init(pointSize: isAdd ? 13 : 15, weight: .medium)
        self.isAdd = isAdd
        center(glyph)
        tint()
    }

    init(board: Pinboard) {
        super.init(frame: .zero)
        setup(tip: board.name)
        let tile = NSTextField(labelWithString: String(board.name.prefix(1)).uppercased())
        tile.font = .systemFont(ofSize: 12, weight: .bold)
        tile.textColor = .white
        tile.alignment = .center
        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = board.color.cgColor
        box.layer?.cornerRadius = 7
        box.layer?.cornerCurve = .continuous
        tile.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(tile)
        NSLayoutConstraint.activate([
            box.widthAnchor.constraint(equalToConstant: 22), box.heightAnchor.constraint(equalToConstant: 22),
            tile.centerXAnchor.constraint(equalTo: box.centerXAnchor), tile.centerYAnchor.constraint(equalTo: box.centerYAnchor),
        ])
        center(box)
        if let app = board.apps.first, let icon = AppInfo.icon(app, size: 14) { // follows an app: small badge on the tile
            let badge = NSImageView(image: icon)
            badge.translatesAutoresizingMaskIntoConstraints = false
            addSubview(badge)
            NSLayoutConstraint.activate([
                badge.widthAnchor.constraint(equalToConstant: 14), badge.heightAnchor.constraint(equalToConstant: 14),
                badge.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: 5),
                badge.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: 5),
            ])
            toolTip = "\(board.name) · opens for " + board.apps.map(AppInfo.name).joined(separator: ", ")
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setup(tip: String) {
        toolTip = tip
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        widthAnchor.constraint(equalToConstant: 36).isActive = true
        heightAnchor.constraint(equalToConstant: 36).isActive = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    private func center(_ v: NSView) {
        v.translatesAutoresizingMaskIntoConstraints = false
        addSubview(v)
        NSLayoutConstraint.activate([v.centerXAnchor.constraint(equalTo: centerXAnchor), v.centerYAnchor.constraint(equalTo: centerYAnchor)])
    }

    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    // Selects on mouse down, as native sidebars do. ⌃-click still opens the pinboard's menu.
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { return super.mouseDown(with: event) }
        onClick()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        // Hover is a 6% fill; the selected entry has the lens under it instead (owned by the drawer).
        layer?.backgroundColor = hover && !selected ? Theme.chipFill.cgColor : .clear
        layer?.borderWidth = dragging ? 1.5 : 0
        layer?.borderColor = Ink.ink.nsColor().cgColor
        animateHover()
    }

    private func animateHover() {
        guard let l = layer else { return }
        let a = Motion.snap.layer("backgroundColor")
        l.add(a, forKey: "hover")
    }

    // Drag a card onto a pinboard tile to pin it.
    private var dragging = false
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { dragging = true; hover = true; return .copy }
    override func draggingExited(_ sender: NSDraggingInfo?) { dragging = false; hover = false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dragging = false; hover = false
        let ids = ClipList.clipIDs(sender.draggingPasteboard)
        guard !ids.isEmpty else { return false }
        onDrop?(ids)
        return true
    }
}
