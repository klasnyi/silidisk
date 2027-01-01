import AppKit

final class Delegate: NSObject, NSApplicationDelegate {
    let browser: Browser
    lazy var watcher = DiskWatcher { [browser] in browser.update($0) }
    init(_ browser: Browser) { self.browser = browser }
    func applicationDidFinishLaunching(_ n: Notification) {
        _ = watcher
        DispatchQueue.global(qos: .utility).async { Browser.sweep() }
        let sleep = NSWorkspace.shared.notificationCenter
        sleep.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { [browser] _ in browser.fallAsleep() }
        sleep.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [browser] _ in browser.wakeUp() }
    }
    /// Copying files brings no event about the disk, so the numbers are read again when the person comes back.
    func applicationDidBecomeActive(_ n: Notification) { watcher.refresh() }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply { browser.leave { a.reply(toApplicationShouldTerminate: $0) } }
}

let app = NSApplication.shared
let (window, browser) = makeWindow(NSWindow.self, realDisks(), .real)
let delegate = Delegate(browser)
app.mainMenu = makeMenu()
app.delegate = delegate
app.setActivationPolicy(.regular)
window.center()
window.makeKeyAndOrderFront(nil)
app.activate()
app.run()
