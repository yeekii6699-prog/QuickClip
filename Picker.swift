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
    private let backdrop: Backdrop
    private let table = NSTableView()
    private let count = NSTextField(labelWithString: "")
    private let empty = NSTextField(labelWithString: "复制文本、图片或文件后，会显示在这里")
    private let dateFormat = DateFormatter()
    private var dismissed = false
    private var imagePreviewTimer: Timer?
    private var imagePreviewPanel: ImagePreviewPanel?

    init(history: History, warning: String?, backdrop: Backdrop = .current) {
        self.history = history
        self.backdrop = backdrop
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
        let blur = GlassContent.background(frame: frame, backdrop: backdrop, mask: GlassContent.mask)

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
        hideImagePreview()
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

    private func hover(_ row: Int) {
        guard history.entries.indices.contains(row), table.selectedRow != row else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }

    private func scheduleImagePreview(for item: Entry, rowView: HighlightRow) {
        hideImagePreview()
        guard item.kind != .text else { return }

        let timer = Timer(timeInterval: 0.7, repeats: false) { [weak self, weak rowView] _ in
            guard let self, !self.dismissed, let rowView, rowView.window === self,
                  let visible = self.screen?.visibleFrame,
                  let url = self.history.previewURL(item),
                  let source = CGImageSourceCreateWithURL(url as CFURL,
                                                          [kCGImageSourceShouldCache: false] as CFDictionary)
            else { return }
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceThumbnailMaxPixelSize: 720,
                                            kCGImageSourceCreateThumbnailWithTransform: true]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return }
            let rowFrame = self.convertToScreen(rowView.convert(rowView.visibleRect, to: nil))
            guard rowFrame.contains(NSEvent.mouseLocation),
                  let panel = ImagePreviewPanel(image: cgImage, picker: self.frame, rowY: rowFrame.midY,
                                                visible: visible, backdrop: self.backdrop) else { return }
            self.imagePreviewPanel = panel
            panel.showPreview()
        }
        imagePreviewTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func hideImagePreview() {
        imagePreviewTimer?.invalidate()
        imagePreviewTimer = nil
        imagePreviewPanel?.hidePreview()
        imagePreviewPanel = nil
    }

    func refreshAfterDelayedCopy() {
        hideImagePreview()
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
        if event.type == .keyDown || event.type == .scrollWheel { hideImagePreview() }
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
        let item = history.entries[row]
        let rowView = HighlightRow()
        rowView.onHover = { [weak self] in self?.hover(row) }
        rowView.onMouseMove = { [weak self, weak rowView] in
            guard let rowView else { return }
            self?.scheduleImagePreview(for: item, rowView: rowView)
        }
        rowView.onMouseExit = { [weak self] in self?.hideImagePreview() }
        return rowView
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
        let isImage = item.kind == .png || item.kind == .jpeg || item.kind == .tiff
        let title = NSTextField(labelWithString: isImage ? "图像" : (item.title.isEmpty ? "空白文本" : item.title))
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
    var outline: NSBezierPath?

    static func background(frame: NSRect, backdrop: Backdrop, mask: NSImage) -> NSVisualEffectView {
        let blur = NSVisualEffectView(frame: frame)
        blur.blendingMode = .behindWindow
        blur.material = backdrop == .hud ? .hudWindow : .menu
        blur.state = .active
        blur.maskImage = mask
        if backdrop == .light { blur.alphaValue = 0.65 }
        return blur
    }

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
        let edge = outline ?? NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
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
    var onHover: (() -> Void)?
    var onMouseMove: (() -> Void)?
    var onMouseExit: (() -> Void)?
    private var hoverTrackingArea: NSTrackingArea?

    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func updateTrackingAreas() {
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        super.updateTrackingAreas()
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHover?()
        onMouseMove?()
    }
    override func mouseMoved(with event: NSEvent) {
        onHover?()
        onMouseMove?()
    }
    override func mouseExited(with event: NSEvent) { onMouseExit?() }

    override func drawSelection(in dirtyRect: NSRect) {
        let opacity: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.4 : 0.24
        NSColor.controlAccentColor.withAlphaComponent(opacity).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 14, yRadius: 14).fill()
    }
}

private final class ImagePreviewPanel: NSPanel {
    private let hiddenFrame: NSRect

    init?(image: CGImage, picker: NSRect, rowY: CGFloat, visible: NSRect, backdrop: Backdrop) {
        // Measure the gap from the outside of the picker, including the arrow in the panel width.
        let tipX = picker.minX - 5
        let arrow: CGFloat = 10
        let padding: CGFloat = 8
        let available = tipX - visible.minX - 8 - arrow
        let heightLimit = 2 * min(rowY - visible.minY, visible.maxY - rowY) - 16
        guard available >= 44, heightLimit >= 52 else { return nil }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let scale = min((min(260, available) - 2 * padding) / w,
                        (min(200, heightLimit) - 2 * padding) / h)
        let width = max(44, ceil(w * scale) + 2 * padding)
        let height = max(52, ceil(h * scale) + 2 * padding)
        let frame = NSRect(x: tipX - width - arrow, y: round(rowY - height / 2),
                           width: width + arrow, height: height)
        // Keep the tip clear of the picker even at the start of the slide.
        let slide: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 4
        hiddenFrame = frame.offsetBy(dx: slide, dy: 0)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        animationBehavior = .none
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]

        // The blur mask and the glass rim share one continuous outline, including the tip.
        let bounds = NSRect(origin: .zero, size: frame.size)
        let body = NSRect(x: 0, y: 0, width: width, height: height)
        let path = Self.bubble(in: body.insetBy(dx: 0.5, dy: 0.5), arrow: arrow)
        let mask = NSImage(size: bounds.size, flipped: false) { _ in
            NSColor.black.setFill()
            path.fill()
            return true
        }
        let container = NSView(frame: bounds)
        container.addSubview(GlassContent.background(frame: bounds, backdrop: backdrop, mask: mask))
        let glass = GlassContent(frame: bounds)
        glass.outline = path
        container.addSubview(glass)
        let imageView = NSImageView(frame: body.insetBy(dx: padding, dy: padding))
        imageView.image = NSImage(cgImage: image, size: .zero)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        glass.addSubview(imageView)
        contentView = container
    }

    func showPreview() {
        let visibleFrame = frame
        alphaValue = 0
        setFrame(hiddenFrame, display: false)
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().setFrame(visibleFrame, display: true)
            animator().alphaValue = 1
        }
    }

    func hidePreview() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().setFrame(hiddenFrame, display: true)
            animator().alphaValue = 0
        } completionHandler: {
            self.orderOut(nil)
        }
    }

    private static func bubble(in rect: NSRect, arrow: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        let x = rect.maxX, y = rect.midY
        let base = NSPoint(x: x, y: y - arrow)
        let tip = NSPoint(x: x + arrow, y: y)
        let top = NSPoint(x: x, y: y + arrow)
        let bottomRight = NSPoint(x: x, y: rect.minY)
        let topRight = NSPoint(x: x, y: rect.maxY)
        let topLeft = NSPoint(x: rect.minX, y: rect.maxY)
        let bottomLeft = NSPoint(x: rect.minX, y: rect.minY)
        path.move(to: NSPoint(x: rect.midX, y: rect.minY))
        path.appendArc(from: bottomRight, to: base, radius: 13)
        path.appendArc(from: base, to: tip, radius: 4)
        path.appendArc(from: tip, to: top, radius: 2)
        path.appendArc(from: top, to: topRight, radius: 4)
        path.appendArc(from: topRight, to: topLeft, radius: 13)
        path.appendArc(from: topLeft, to: bottomLeft, radius: 13)
        path.appendArc(from: bottomLeft, to: bottomRight, radius: 13)
        path.close()
        return path
    }
}
