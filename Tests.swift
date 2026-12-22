import AppKit
import Carbon.HIToolbox
import ImageIO
import UniformTypeIdentifiers

@main
enum Tests {
    @MainActor
    static func checkChatImages(_ root: URL) throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let history = try History(directory: root.appendingPathComponent("chat"))
        let clipboard = Clipboard(board: board, history: history)
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 128, pixelsHigh: 96,
            bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.bitmapData!.initialize(repeating: 100, count: bitmap.bytesPerPlane)
        let jpeg = bitmap.representation(using: .jpeg, properties: [:])!
        let png = bitmap.representation(using: .png, properties: [:])!
        let tiff = bitmap.representation(using: .tiff, properties: [:])!
        let url = root.appendingPathComponent("img_v3_example.jpg")
        let ref = Clip(kind: .files, data: Data(url.absoluteString.utf8))
        try jpeg.write(to: url)
        try history.record(ref)
        let legacy = history.entries[0]
        let preview = history.previewURL(legacy)!
        let localhost = url.absoluteString.replacingOccurrences(of: "file:///", with: "file://localhost/")
        let remote = url.absoluteString.replacingOccurrences(of: "file:///", with: "file://remote.invalid/")
        precondition(Clip(kind: .files, data: Data(localhost.utf8)).cachedImageURL == preview)
        precondition(Clip(kind: .files, data: Data(remote.utf8)).cachedImageURL == nil)
        precondition(ref.write(to: board))
        let upgrade = Clipboard(board: board, history: history)
        try upgrade.capture()
        precondition(history.entries.count == 1 && history.entries.first?.id == legacy.id)
        let source = CGImageSourceCreateWithURL(preview as CFURL, nil)!
        precondition(CGImageSourceGetCount(source) == 1)
        let oldReady = try clipboard.prepare(legacy)
        precondition(oldReady && board.data(forType: .init("public.jpeg")) == jpeg)

        // A single temporary image reference must survive deletion of its source.
        precondition(ref.write(to: board))
        try clipboard.capture()
        let saved = history.entries[0]
        precondition(saved.kind == .jpeg && clipboard.currentID == nil)
        try FileManager.default.removeItem(at: url)
        let savedReady = try clipboard.prepare(saved)
        precondition(savedReady && board.data(forType: .init("public.jpeg")) == jpeg)

        // A Qt clipboard can supply both an expired path and usable TIFF bytes.
        board.clearContents()
        precondition(board.setString(url.absoluteString, forType: .fileURL))
        precondition(board.setData(tiff, forType: .tiff))
        try clipboard.capture()
        precondition(history.entries[0].kind == .tiff)
        let before = history.entries.count
        board.clearContents()
        let first = NSPasteboardItem()
        first.setString("caption", forType: .string)
        let second = NSPasteboardItem()
        second.setData(png, forType: .png)
        precondition(board.writeObjects([first, second]))
        try clipboard.capture()
        precondition(history.entries[0].kind == .png && history.entries.count == before + 1)

        // A delayed write can keep the same change count.
        board.clearContents()
        let generation = board.changeCount
        try clipboard.capture()
        precondition(clipboard.waiting && clipboard.currentID == nil)
        precondition(board.setData(tiff, forType: .tiff) && board.changeCount == generation)
        try clipboard.capture()
        precondition(!clipboard.waiting && history.entries[0].kind == .tiff)
        precondition(history.entries.count == before + 1)

        precondition(ref.write(to: board))
        try clipboard.capture()
        precondition(clipboard.waiting)
        try jpeg.write(to: url)
        try clipboard.capture()
        precondition(!clipboard.waiting && history.entries[0].kind == .jpeg)
        board.clearContents()
        precondition(board.setString(url.absoluteString, forType: .fileURL))
        precondition(board.setData(png, forType: .png))
        precondition(board.setData(Data(), forType: .init("com.apple.finder.node")))
        precondition(Clip.read(board)?.kind == .files)
        let multi = Clip(kind: .files, data: Data((url.absoluteString + "\nfile:///tmp/other").utf8))
        precondition(multi.write(to: board) && Clip.read(board)?.data == multi.data)

        board.clearContents()
        let gif = bitmap.representation(using: .gif, properties: [:])!
        precondition(board.setData(gif, forType: .init(UTType.gif.identifier)))
        precondition(board.setString("caption", forType: .string))
        try clipboard.capture()
        let converted = try history.load(history.entries[0])
        precondition(converted.kind == .png && NSImage(data: converted.data)?.size.width == 128)
        board.clearContents()
        let count = history.entries.count
        for _ in 1...10 { try clipboard.capture() }
        precondition(!clipboard.waiting && history.entries.count == count)
        print("Passed: legacy thumbnail, cached image, mixed file/TIFF, second item, delayed data, Finder, GIF")
    }

    @MainActor
    static func checkReuse(_ root: URL) throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let directory = root.appendingPathComponent("reuse")
        let history = try History(directory: directory)
        let clipboard = Clipboard(board: board, history: history)
        let rich = Data(#"{\rtf1\ansi\b Example}"#.utf8)
        board.clearContents()
        precondition(board.setString("Example", forType: .string))
        precondition(board.setData(rich, forType: .rtf))
        let stamp = board.changeCount
        try clipboard.capture()
        let text = history.entries[0]
        let direct = try clipboard.prepare(text)
        precondition(direct && board.changeCount == stamp && board.data(forType: .rtf) == rich)

        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 320, pixelsHigh: 180,
            bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.bitmapData!.initialize(repeating: 145, count: bitmap.bytesPerPlane)
        for (format, kind) in [(NSBitmapImageRep.FileType.png, Kind.png), (.tiff, .tiff), (.jpeg, .jpeg)] {
            let bytes = bitmap.representation(using: format, properties: [:])!
            board.clearContents()
            precondition(board.setData(bytes, forType: kind.type))
            precondition(board.setString("Alt text", forType: .string))
            let generation = board.changeCount
            try clipboard.capture()
            let image = history.entries[0]
            let ready = try clipboard.prepare(image)
            precondition(image.kind == kind && ready && generation == board.changeCount)
            precondition(board.string(forType: .string) == "Alt text")

            // Another copy between timer ticks must invalidate the fast path.
            board.clearContents()
            board.setString("New value", forType: .string)
            let recovered = try clipboard.prepare(image)
            precondition(recovered && board.data(forType: kind.type) == bytes)
            let images = board.readObjects(forClasses: [NSImage.self]) as? [NSImage]
            precondition(images?.first?.representations.first?.pixelsWide == 320)
            precondition(images?.first?.representations.first?.pixelsHigh == 180)
        }
        let restored = try History(directory: directory)
        precondition(restored.entries.count == 4)
        let restarted = Clipboard(board: board, history: restored)
        let loaded = try restarted.prepare(text)
        precondition(loaded && board.string(forType: .string) == "Example")
        try restored.promote(text)
        precondition(restored.entries.first?.id == text.id && restored.entries.count == 4)
        board.clearContents()
        board.setString("Excluded", forType: .string)
        board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        try restarted.capture()
        precondition(restarted.currentID == nil && restored.entries.count == 4)
        print("Passed: direct reuse, original RTF, PNG/TIFF/JPEG decoding, stale generation, restart")
    }

    @MainActor
    static func checkPicker(_ history: History) throws {
        _ = NSApplication.shared
        func key(_ code: Int, in panel: Picker, modifiers: NSEvent.ModifierFlags = []) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                       timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                       characters: "", charactersIgnoringModifiers: "",
                                       isARepeat: false, keyCode: UInt16(code))!
            panel.sendEvent(event)
        }
        var results: [String?] = []
        func picker() -> Picker {
            let window = Picker(history: history, warning: nil, backdrop: .menu)
            window.onDismiss = { results.append($0?.id) }
            return window
        }
        let panel = picker()
        precondition(panel.styleMask.contains(.nonactivatingPanel) && panel.canBecomeKey)
        key(kVK_UpArrow, in: panel)
        key(kVK_DownArrow, in: panel)
        key(kVK_DownArrow, in: panel)
        key(kVK_UpArrow, in: panel)
        key(kVK_Return, in: panel)
        panel.dismiss()
        precondition(results == [history.entries[1].id])
        let click = picker()
        click.choose(-1)
        click.choose(2)
        precondition(results == [history.entries[1].id, history.entries[2].id])
        let cancel = picker()
        key(kVK_Escape, in: cancel)
        precondition(results.count == 3 && results[2] == nil)
        let delete = picker()
        let first = history.entries[0]
        key(kVK_Delete, in: delete, modifiers: .command)
        precondition(!FileManager.default.fileExists(atPath: history.file(first).path))
        key(kVK_Return, in: delete)
        precondition(results[3] == history.entries[0].id)

        // Exercise NSTableView's real single-click action inside this test process.
        let mouse = picker()
        mouse.alphaValue = 0
        mouse.showPicker()
        let blur = mouse.contentView as! NSVisualEffectView
        precondition(blur.blendingMode == .behindWindow && blur.state == .active && blur.maskImage != nil)
        let glass = blur.subviews.compactMap { $0 as? NSGlassEffectView }.first!
        precondition(blur.bounds == glass.frame)
        precondition(blur.material == .menu)
        let hud = Picker(history: history, warning: nil, backdrop: .hud)
        precondition((hud.contentView as? NSVisualEffectView)?.material == .hudWindow)
        let light = Picker(history: history, warning: nil, backdrop: .light)
        let layers = light.contentView!.subviews
        precondition(layers.first is NSVisualEffectView && layers.first!.alphaValue == 0.65)
        precondition(layers.last is NSGlassEffectView && layers.last!.alphaValue == 1)
        precondition(!mouse.isOpaque && glass.style == .clear && glass.cornerRadius == 24)
        let scroll = glass.contentView!.subviews.compactMap { $0 as? NSScrollView }.first!
        let table = scroll.documentView as! NSTableView
        mouse.contentView!.layoutSubtreeIfNeeded()
        precondition(glass.contentView!.frame == glass.bounds && glass.bounds.contains(scroll.frame))
        let rect = table.rect(ofRow: 3)
        let point = table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        let hit = glass.hitTest(glass.convert(point, from: nil))
        precondition(hit == table || hit?.isDescendant(of: table) == true)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: mouse.windowNumber,
                               context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        NSApp.postEvent(event(.leftMouseUp), atStart: true)
        table.mouseDown(with: event(.leftMouseDown))
        precondition(results.count == 5 && results[4] == history.entries[3].id,
                     "click count \(results.count), row \(table.selectedRow), location \(point), window \(mouse.windowNumber)")
        if let output = ProcessInfo.processInfo.environment["QUICKCLIP_TEST_PREVIEW"] {
            // Render only public, synthetic examples for the README.
            let demo = try History(directory: history.file(history.entries[0])
                .deletingLastPathComponent().appendingPathComponent("demo"))
            try demo.record(Clip(kind: .text, data: Data("make benchmark".utf8)))
            try demo.record(Clip(kind: .files, data: Data("file:///tmp/QuickClip.zip".utf8)))
            try demo.record(Clip(kind: .text, data: Data("https://github.com/yeekii6699-prog/QuickClip".utf8)))
            try demo.record(Clip(kind: .text, data: Data("周五下午三点，老地方见。".utf8)))
            let view = Picker(history: demo, warning: nil, backdrop: .menu)
            if let mode = ProcessInfo.processInfo.environment["QUICKCLIP_TEST_APPEARANCE"] {
                view.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
            }
            let content = view.contentView!
            content.layoutSubtreeIfNeeded()
            let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds)!
            content.cacheDisplay(in: content.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
        }
        print("Passed: arrow navigation, return, row selection, escape, delete, no double callback")
    }

    @MainActor
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let history = try History(directory: root)
        func sample(_ n: Int) -> Clip { Clip(kind: .text, data: Data("条目 \(n)".utf8)) }
        for i in 1...53 { try history.record(sample(i)) }
        precondition(history.entries.count == 50 && history.entries.last?.title == "条目 4")
        try history.record(sample(6))
        precondition(history.entries.first?.title == "条目 6" && history.entries.count == 50)
        let long = Clip(kind: .text, data: Data(String(repeating: "多行测试🙂\n", count: 1000).utf8))
        try history.record(long)
        let restored = try History(directory: root)
        let full = try restored.load(restored.entries[0])
        precondition(full.data == long.data && restored.entries.count == 50)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        _ = NSApplication.shared
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 180))
        editor.isRichText = false
        precondition(full.write(to: board))
        precondition(editor.readSelection(from: board, type: .string))
        precondition(editor.string == String(decoding: long.data, as: UTF8.self))
        for clip in [long, Clip(kind: .files, data: Data("file:///tmp/a\nfile:///tmp/b".utf8)),
                     Clip(kind: .png, data: Data([0x89,0x50,0x4e,0x47]))] {
            precondition(clip.write(to: board))
            let back = Clip.read(board)
            precondition(back?.kind == clip.kind && back?.data == clip.data)
        }
        for tag in ["ConcealedType","TransientType","AutoGeneratedType"] {
            board.clearContents()
            board.setString("excluded", forType: .string)
            board.setData(Data(), forType: .init("org.nspasteboard." + tag))
            precondition(Clip.read(board) == nil)
        }
        try restored.remove(restored.entries[0])
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
        precondition(files.filter { $0.hasSuffix(".clip") }.count == 49)
        try checkPicker(restored)
        try checkReuse(root)
        try checkChatImages(root)
        try FileManager.default.removeItem(at: root)
        print("Passed: 50-entry eviction, deduplication, restart, full text, files, image, exclusions, delete")
    }
}
