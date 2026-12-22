import AppKit
import Carbon.HIToolbox
import ImageIO

enum Backdrop: Int, CaseIterable {
    case menu, light, hud

    static var current: Backdrop {
        get { Backdrop(rawValue: UserDefaults.standard.integer(forKey: "backgroundBlur")) ?? .menu }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "backgroundBlur") }
    }

    var title: String {
        switch self {
        case .menu: return "菜单模糊"
        case .light: return "轻模糊"
        case .hud: return "浮窗模糊"
        }
    }
}

final class Picker: NSPanel, NSTableViewDataSource, NSTableViewDelegate {
    var onDismiss: ((Entry?) -> Void)?
    override var canBecomeKey: Bool { true }
    private let history: History
    private let table = NSTableView()
    private let count = NSTextField(labelWithString: "")
    private let empty = NSTextField(labelWithString: "复制文本、图片或文件后，会显示在这里")
    private let dateFormat = DateFormatter()
    private var dismissed = false

    init(history: History, warning: String?, backdrop: Backdrop = .current) {
        self.history = history
        let width: CGFloat = 454
        let listHeight = CGFloat(min(8, max(2, history.entries.count))) * 42
        let frame = NSRect(x: 0, y: 0, width: width, height: listHeight + 96)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = "QuickClip"
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        level = .popUpMenu
        hasShadow = true
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        animationBehavior = .none
        dateFormat.dateFormat = "HH:mm"

        // Let WindowServer blur the desktop before drawing the glass and list.
        let blur = NSVisualEffectView(frame: frame)
        blur.blendingMode = .behindWindow
        blur.material = backdrop == .hud ? .hudWindow : .menu
        blur.state = .active
        blur.maskImage = GlassContent.mask

        let glass = NSGlassEffectView(frame: blur.bounds)
        glass.autoresizingMask = [.width, .height]
        glass.style = .clear
        glass.cornerRadius = GlassContent.radius
        let body = GlassContent(frame: glass.bounds)
        body.autoresizingMask = [.width, .height]
        glass.contentView = body
        if backdrop == .light {
            // Fade only the blur layer, keeping the text and glass at full opacity.
            let container = NSView(frame: frame)
            blur.alphaValue = 0.65
            container.addSubview(blur)
            container.addSubview(glass)
            contentView = container
        } else {
            contentView = blur
            blur.addSubview(glass)
        }

        let icon = NSImageView(frame: NSRect(x: 22, y: frame.height - 37, width: 20, height: 22))
        icon.image = NSImage(systemSymbolName: "doc.on.clipboard.fill", accessibilityDescription: nil)
        icon.contentTintColor = .controlAccentColor
        body.addSubview(icon)
        let title = NSTextField(labelWithString: "剪贴板")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.frame = NSRect(x: 49, y: frame.height - 36, width: 85, height: 20)
        body.addSubview(title)
        count.frame = NSRect(x: width - 134, y: frame.height - 35, width: 110, height: 18)
        count.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        count.textColor = .secondaryLabelColor
        count.alignment = .right
        body.addSubview(count)

        let scroll = NSScrollView(frame: NSRect(x: 10, y: 44, width: width - 20, height: listHeight))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        table.style = .plain
        table.backgroundColor = .clear
        table.headerView = nil
        table.focusRingType = .none
        table.intercellSpacing = .zero
        table.rowHeight = 42
        table.frame = NSRect(origin: .zero, size: scroll.contentSize)
        let column = NSTableColumn(identifier: .init("item"))
        column.width = table.bounds.width
        table.addTableColumn(column)
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(clicked)
        scroll.documentView = table
        body.addSubview(scroll)
        empty.alignment = .center
        empty.textColor = .secondaryLabelColor
        empty.frame = NSRect(x: 10, y: 34 + listHeight / 2, width: width - 20, height: 20)
        body.addSubview(empty)

        let line = NSBox(frame: NSRect(x: 22, y: 38, width: width - 44, height: 1))
        line.boxType = .separator
        body.addSubview(line)
        let help = NSTextField(labelWithString: warning ?? "↑ ↓  选择        ↩  粘贴        ⌘⌫  删除        ⎋  关闭")
        help.font = .systemFont(ofSize: 12, weight: .medium)
        help.alignment = .center
        help.textColor = warning == nil ? .secondaryLabelColor : .systemOrange
        help.frame = NSRect(x: 18, y: 11, width: width - 36, height: 17)
        body.addSubview(help)
        refresh(0)
    }

    func showPicker() {
        let mouse = NSEvent.mouseLocation
        if let bounds = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame {
            setFrameOrigin(NSPoint(x: bounds.midX - frame.width / 2, y: bounds.midY - frame.height / 2))
        }
        makeKeyAndOrderFront(nil)
        makeFirstResponder(table)
    }

    func dismiss(_ entry: Entry? = nil) {
        guard !dismissed else { return }
        dismissed = true
        orderOut(nil)
        onDismiss?(entry)
    }

    override func resignKey() {
        super.resignKey()
        dismiss()
    }

    private func refresh(_ row: Int) {
        count.stringValue = "\(history.entries.count) / 50"
        empty.isHidden = !history.entries.isEmpty
        table.reloadData()
        select(row)
    }

    private func select(_ row: Int) {
        guard !history.entries.isEmpty else { return }
        let index = max(0, min(row, history.entries.count - 1))
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        table.scrollRowToVisible(index)
    }

    func refreshAfterDelayedCopy() {
        refresh(0)
    }

    @objc private func clicked() {
        choose(table.clickedRow)
    }

    func choose(_ row: Int) {
        guard history.entries.indices.contains(row) else { return }
        dismiss(history.entries[row])
    }

    override func sendEvent(_ event: NSEvent) {
        guard event.type == .keyDown else { super.sendEvent(event); return }
        let row = table.selectedRow
        switch Int(event.keyCode) {
        case kVK_UpArrow: select(row - 1)
        case kVK_DownArrow: select(row + 1)
        case kVK_Return, kVK_ANSI_KeypadEnter: choose(row)
        case kVK_Escape: dismiss()
        case kVK_Delete where event.modifierFlags.contains(.command) && !event.isARepeat:
            guard history.entries.indices.contains(row) else { return }
            do { try history.remove(history.entries[row]) }
            catch { dismiss(); NSApp.presentError(error); return }
            refresh(row)
        default: super.sendEvent(event)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { history.entries.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        HighlightRow()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = history.entries[row]
        let cell = NSTableCellView()
        let icon = NSImageView(frame: NSRect(x: 12, y: 9, width: 24, height: 24))
        icon.imageScaling = .scaleProportionallyUpOrDown
        if let url = history.previewURL(item) {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceThumbnailMaxPixelSize: 64,
                                            kCGImageSourceCreateThumbnailWithTransform: true]
            let readOptions = [kCGImageSourceShouldCache: false] as CFDictionary
            if let source = CGImageSourceCreateWithURL(url as CFURL, readOptions),
               let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                icon.image = NSImage(cgImage: image, size: .zero)
            } else { icon.image = NSImage(systemSymbolName: "photo", accessibilityDescription: "图像") }
        } else if item.kind == .files {
            icon.image = NSImage(systemSymbolName: "folder", accessibilityDescription: "文件")
        } else {
            icon.image = NSImage(systemSymbolName: "text.alignleft", accessibilityDescription: "文本")
        }
        let title = NSTextField(labelWithString: item.title.isEmpty ? "空白文本" : item.title)
        title.frame = NSRect(x: 46, y: 11, width: tableView.bounds.width - 114, height: 20)
        title.font = .systemFont(ofSize: 14)
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 1
        let time = NSTextField(labelWithString: dateFormat.string(from: item.date))
        time.frame = NSRect(x: tableView.bounds.width - 65, y: 13, width: 50, height: 16)
        time.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        time.textColor = .secondaryLabelColor
        time.alignment = .right
        cell.addSubview(icon)
        cell.addSubview(title)
        cell.addSubview(time)
        cell.imageView = icon
        cell.textField = title
        return cell
    }
}

private final class GlassContent: NSView {
    static let radius: CGFloat = 24
    static let mask: NSImage = {
        let r = radius
        let image = NSImage(size: NSSize(width: 2*r + 1, height: 2*r + 1), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        return image
    }()

    override func draw(_ dirtyRect: NSRect) {
        let radius = Self.radius - 0.5
        let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                xRadius: radius, yRadius: radius)
        edge.addClip()
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let base = dark ? NSColor.black : .white
        base.withAlphaComponent(0.26).setFill()
        bounds.fill()
        NSGradient(colors: [NSColor.white.withAlphaComponent(0.17), .clear, .clear,
                            NSColor.white.withAlphaComponent(0.06)])?.draw(in: bounds, angle: -66)
        NSColor.white.withAlphaComponent(0.36).setStroke()
        edge.stroke()
    }
}

private final class HighlightRow: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override func drawSelection(in dirtyRect: NSRect) {
        let opacity: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.4 : 0.24
        NSColor.controlAccentColor.withAlphaComponent(opacity).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 14, yRadius: 14).fill()
    }
}
