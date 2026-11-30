#if os(macOS)
import AppKit
import SwiftUI
import Darwin

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: Controller!
    private var item: NSStatusItem!
    private var window: NSWindow?
    private var stopItem: NSMenuItem?
    func applicationDidFinishLaunching(_ notification: Notification) {
        controller = Controller()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        let settings = NSMenuItem(title: "Orb 设置…", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self; menu.addItem(settings)
        let stop = NSMenuItem(title: "立即停用 (⌃⌥⌘Esc)", action: #selector(stopOrb), keyEquivalent: "")
        stop.target = self; menu.addItem(stop); stopItem = stop
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出 Orb", action: #selector(quitOrb), keyEquivalent: "q")
        quit.target = self; menu.addItem(quit)
        item.menu = menu
        controller.onModeChange = { [weak self] in self?.updateIcon() }
        updateIcon(); showSettings()
    }
    private func updateIcon() {
        let running = controller.isRunning
        let icon = NSImage(systemSymbolName: running ? "circle.circle.fill" : "circle.circle", accessibilityDescription: "Orb")
        icon?.isTemplate = true; item.button?.image = icon
        item.button?.toolTip = "Orb · \(controller.mode.rawValue)"
        stopItem?.isEnabled = controller.mode != .idle
    }
    @objc private func showSettings() {
        controller.refreshPermissions()
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 780),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "Orb"; w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: SettingsView(c: controller))
            w.minSize = NSSize(width: 690, height: 680); w.center(); window = w
        }
        NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil)
    }
    @objc private func stopOrb() { controller.stop() }
    @objc private func quitOrb() { NSApp.terminate(nil) }
    func applicationWillTerminate(_ notification: Notification) { controller?.stop() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
if CommandLine.arguments.contains("--diagnose") {
    HIDCatalog.diagnose()
    exit(0)
}
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
#else
import Foundation
print("Orb requires macOS 13 or newer. On Linux, run swift test to exercise OrbCore.")
#endif
