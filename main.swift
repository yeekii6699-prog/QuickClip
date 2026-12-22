import AppKit
import Carbon.HIToolbox
import ServiceManagement

private final class QuickClip: NSObject, NSApplicationDelegate {
    private var hotKey: EventHotKeyRef?
    private var busy = false
    private var showingPanel = false
    private var picker: Picker?
    private var history: History!
    private var clipboard: Clipboard!
    private var timer: Timer?
    private var failure: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            Unmanaged<QuickClip>.fromOpaque(context).takeUnretainedValue().trigger()
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), nil)
        let id = EventHotKeyID(signature: 0x51434C50, id: 1)
        guard result == noErr,
              RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(optionKey), id,
                                  GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive),
                                  &hotKey) == noErr else {
            alert("无法注册 ⌥V", "请检查其他应用是否占用了这个快捷键，退出冲突的应用后再打开 QuickClip。")
            NSApp.terminate(nil)
            return
        }
        let directory = URL.applicationSupportDirectory.appendingPathComponent("QuickClip", isDirectory: true)
        do { history = try History(directory: directory) }
        catch {
            alert("无法打开本地历史", error.localizedDescription)
            NSApp.terminate(nil)
            return
        }
        clipboard = Clipboard(board: .general, history: history)
        if !AXIsProcessTrusted() { requestPermission() }
        capture()
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            self?.capture()
        }
        timer?.tolerance = 0.05
    }

    private func requestPermission() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    }

    private func alert(_ title: String, _ explanation: String) {
        let dialog = NSAlert()
        dialog.messageText = title
        dialog.informativeText = explanation
        NSApp.activate()
        dialog.runModal()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !showingPanel, !busy else { return false }
        showingPanel = true
        defer { showingPanel = false }
        let dialog = NSAlert()
        let ready = AXIsProcessTrusted()
        dialog.messageText = ready ? "QuickClip 已就绪" : "QuickClip 需要辅助功能权限"
        dialog.informativeText = ready
            ? "按 ⌥V 打开历史，单击或按回车即可粘贴。\n\n最近 50 条保存在本机，按 ⌘⌫ 删除选中项。"
            : "请在「系统设置 → 隐私与安全 → 设备控制和数据访问」允许 QuickClip 将选中项粘贴到原来的应用。"
        if let failure { dialog.informativeText += "\n" + failure }
        dialog.addButton(withTitle: ready ? "完成" : "打开辅助功能设置")
        dialog.addButton(withTitle: "退出 QuickClip")
        if ready { dialog.addButton(withTitle: "打开剪贴板") }
        let blur = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 28), pullsDown: false)
        blur.addItems(withTitles: Backdrop.allCases.map { "玻璃背景 · " + $0.title })
        blur.selectItem(at: Backdrop.current.rawValue)
        dialog.accessoryView = blur
        dialog.showsSuppressionButton = true
        let login = SMAppService.mainApp
        let wasEnabled = login.status == .enabled
        dialog.suppressionButton?.title = "登录时启动"
        dialog.suppressionButton?.state = wasEnabled ? .on : .off
        NSApp.activate()
        let choice = dialog.runModal()
        if let selected = Backdrop(rawValue: blur.indexOfSelectedItem) { Backdrop.current = selected }
        let enabled = dialog.suppressionButton?.state == .on
        if enabled != wasEnabled {
            do {
                if enabled { try login.register() } else { try login.unregister() }
            } catch {
                alert("无法更新登录项", error.localizedDescription)
            }
        }
        if choice == .alertSecondButtonReturn {
            NSApp.terminate(nil)
        } else if choice == .alertThirdButtonReturn {
            NSApp.hide(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.trigger() }
        } else if !ready, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        return false
    }

    private func capture() {
        guard !busy, picker == nil || clipboard.waiting else { return }
        let first = history.entries.first?.id
        do {
            try autoreleasepool { try clipboard.capture() }
            if history.entries.first?.id != first {
                failure = nil
                picker?.refreshAfterDelayedCopy()
            }
        } catch {
            failure = "保存失败：" + error.localizedDescription
            NSSound.beep()
        }
    }

    private func trigger() {
        guard !busy, !showingPanel else { return }
        if let picker { picker.dismiss(); return }
        capture()
        let target = NSWorkspace.shared.frontmostApplication
        let warning: String?
        if NSPasteboard.general.accessBehavior == .alwaysDeny {
            warning = "请在系统设置中允许 QuickClip 读取剪贴板。"
        } else if !AXIsProcessTrusted() {
            warning = "尚未授权自动粘贴，选择后请按 ⌘V。"
        } else {
            warning = failure
        }
        let panel = Picker(history: history, warning: warning)
        picker = panel
        panel.onDismiss = { [weak self] entry in
            guard let self else { return }
            self.picker = nil
            guard let entry else { return }
            self.busy = true
            self.paste(entry, target: target, tries: 0)
        }
        panel.showPicker()
    }

    private func paste(_ entry: Entry, target: NSRunningApplication?, tries: Int) {
        // Let the nonactivating panel release key focus and the user release Option.
        if tries == 0 || CGEventSource.flagsState(.hidSystemState).contains(.maskAlternate) {
            guard tries < 25 else { busy = false; NSSound.beep(); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                self.paste(entry, target: target, tries: tries + 1)
            }
            return
        }
        defer { busy = false }
        guard let target, target.processIdentifier == NSWorkspace.shared.frontmostApplication?.processIdentifier,
              !target.isTerminated, target.processIdentifier != getpid() else { NSSound.beep(); return }
        do {
            guard try clipboard.prepare(entry) else { NSSound.beep(); return }
            try history.promote(entry)
            guard AXIsProcessTrusted() else { return }
            let code = CGKeyCode(kVK_ANSI_V)
            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)
            else { NSSound.beep(); return }
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.postToPid(target.processIdentifier)
            up.postToPid(target.processIdentifier)
        } catch {
            alert("无法处理所选记录", error.localizedDescription)
        }
    }
}

private let delegate = QuickClip()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
