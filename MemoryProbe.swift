import AppKit

// Separate process and private pasteboard: the real clipboard is never changed.

@main
enum MemoryProbe {
    @MainActor
    static func main() throws {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { do { try FileManager.default.removeItem(at: dir) } catch { print(error) } }
        let history = try History(directory: dir)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let clipboard = Clipboard(board: board, history: history)
        func report(_ stage: String) {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / 4)
            let result = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            precondition(result == KERN_SUCCESS)
            print(stage, "footprint in KiB", info.phys_footprint / 1024)
        }
        report("start")
        var total = 0
        for number in 1...50 {
            try autoreleasepool {
                let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024,
                    bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                bitmap.bitmapData!.initialize(repeating: UInt8(number), count: bitmap.bytesPerPlane)
                let bytes = bitmap.tiffRepresentation(using: .none, factor: 1)!
                total += bytes.count
                board.clearContents()
                precondition(board.setData(bytes, forType: .tiff))
                try clipboard.capture()
                let stamp = board.changeCount
                let ready = try clipboard.prepare(history.entries[0])
                precondition(ready && board.changeCount == stamp && history.entries.count == number)
            }
            if number == 1 || number % 10 == 0 { report("after " + String(number)) }
        }
        print("total stored KiB", total / 1024)
        for iteration in 1...20 {
            autoreleasepool {
                let panel = Picker(history: history, warning: nil)
                panel.alphaValue = 0
                panel.showPicker()
                panel.contentView!.layoutSubtreeIfNeeded()
                panel.displayIfNeeded()
                if [1, 5, 10, 20].contains(iteration) { report("picker " + String(iteration)) }
                panel.dismiss()
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.06))
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3))
        report("dismissed")
    }
}
