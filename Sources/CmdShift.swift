// CmdShift: switch keyboard input source with a modifier-only shortcut.
// Copyright © 2026 Dimitris Vavatsioulas
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Carbon
import IOKit.hidsystem
import Security
import ServiceManagement

enum Trigger: Int, CaseIterable {
    case command = 4, option = 3, control = 2, fn = 1

    var title: String {
        switch self {
        case .fn: "⇧ Shift + Fn"
        case .control: "⇧ Shift + ⌃ Control"
        case .option: "⇧ Shift + ⌥ Option"
        case .command: "⇧ Shift + ⌘ Command"
        }
    }

    var flags: CGEventFlags {
        switch self {
        case .fn: [.maskShift, .maskSecondaryFn]
        case .control: [.maskShift, .maskControl]
        case .option: [.maskShift, .maskAlternate]
        case .command: [.maskShift, .maskCommand]
        }
    }
}

enum Method: Int, CaseIterable {
    /// Selects the next source through the Text Input Sources API. Needs no extra permission.
    case direct = 1
    /// Presses macOS's own "Select next source in Input menu" shortcut. Needs Accessibility;
    /// shows the system language pop-up.
    case systemShortcut = 0

    var title: String { self == .direct ? "Direct (Recommended)" : "Via macOS Shortcut" }
}

/// macOS turns Caps Lock off ~7-20 ms after the input source changes. Watch for that every 2 ms
/// and turn it straight back on, so the light barely blinks.
enum CapsLock {
    private static let queue = DispatchQueue(label: "CmdShift.capslock", qos: .userInteractive)
    nonisolated(unsafe) private static var watch: DispatchSourceTimer? // only touched on `queue`
    private static let connection: io_connect_t = {
        var connection: io_connect_t = 0
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connection)
        IOObjectRelease(service)
        return connection
    }()

    static var isOn: Bool {
        var state = false
        IOHIDGetModifierLockState(connection, Int32(kIOHIDCapsLockState), &state)
        return state
    }

    /// Runs `change`; if Caps Lock was on, restores it the moment macOS turns it off (within 300 ms).
    static func preserve(_ change: () -> Void) {
        let wasOn = isOn
        change()
        guard wasOn else { return }
        queue.async {
            watch?.cancel()
            let deadline = DispatchTime.now() + .milliseconds(300)
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(2), leeway: .nanoseconds(0))
            timer.setEventHandler {
                if !isOn {
                    IOHIDSetModifierLockState(connection, Int32(kIOHIDCapsLockState), true)
                    timer.cancel() // macOS clears it once per switch
                } else if DispatchTime.now() > deadline {
                    timer.cancel()
                }
            }
            watch = timer
            timer.resume()
        }
    }
}

enum InputSource {
    static func selectNext(using method: Method, keepCapsLock: Bool) {
        if method == .systemShortcut, AXIsProcessTrusted(), let hotkey = systemHotkey() {
            press(hotkey, keepCapsLock: keepCapsLock)
        } else {
            selectNextDirectly()
        }
    }

    /// "Select next source in Input menu" (symbolic hotkey 61), or "previous" (60) as a fallback.
    static func systemHotkey() -> (key: CGKeyCode, flags: CGEventFlags)? {
        let all = CFPreferencesCopyValue("AppleSymbolicHotKeys" as CFString, "com.apple.symbolichotkeys" as CFString,
                                         kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String: Any]
        for id in ["61", "60"] {
            guard let entry = all?[id] as? [String: Any], entry["enabled"] as? Bool == true,
                  let params = (entry["value"] as? [String: Any])?["parameters"] as? [Int], params.count == 3,
                  let key = CGKeyCode(exactly: params[1]), key != 0xFFFF, // 0xFFFF: no key assigned
                  let flags = UInt64(exactly: params[2]) else { continue }
            return (key, CGEventFlags(rawValue: flags))
        }
        return all == nil ? (49, [.maskControl, .maskAlternate]) : nil // untouched prefs: macOS default
    }

    private static func press(_ hotkey: (key: CGKeyCode, flags: CGEventFlags), keepCapsLock: Bool) {
        let source = CGEventSource(stateID: .hidSystemState)
        // Keep Caps Lock as it is, so switching never toggles it off.
        let capsLock = keepCapsLock ? CGEventSource.flagsState(.combinedSessionState).intersection(.maskAlphaShift) : []
        let flags = hotkey.flags.union(capsLock)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: hotkey.key, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    private static func selectNextDirectly() {
        let filter = [
            kTISPropertyInputSourceIsEnabled: true,
            kTISPropertyInputSourceIsSelectCapable: true,
            kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource!,
        ] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource],
              !list.isEmpty else { return }
        let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        let index = list.firstIndex { CFEqual($0, current) }.map { $0 + 1 } ?? 0
        TISSelectInputSource(list[index % list.count])
    }
}

/// Watches modifier changes; fires when the trigger combo is pressed and released on its own.
/// The tap only listens to modifier changes, so the app sleeps while you type, click or scroll.
@MainActor
final class KeyWatcher {
    var trigger: Trigger
    var method: Method
    var keepCapsLock: Bool
    private var tap: CFMachPort?
    private var armed = false
    private var dirty = false
    private var inputCountAtArm: [UInt32] = []
    private static let modifiers: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn]

    init(trigger: Trigger, method: Method, keepCapsLock: Bool) {
        self.trigger = trigger; self.method = method; self.keepCapsLock = keepCapsLock
    }

    /// Installs the listen-only tap; does nothing if it is running or Input Monitoring is missing.
    func start() {
        guard tap == nil, CGPreflightListenEventAccess(), let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: 1 << CGEventType.flagsChanged.rawValue,
            callback: { _, type, event, context in
                // The tap's source is on the main run loop, so this always runs on the main thread.
                let flags = event.flags
                if let context {
                    MainActor.assumeIsolated {
                        Unmanaged<KeyWatcher>.fromOpaque(context).takeUnretainedValue().handle(type, flags)
                    }
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque() // the watcher lives as long as the app
        ) else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        tap = port
    }

    func stop() {
        guard let tap else { return }
        CFMachPortInvalidate(tap)
        self.tap = nil
        armed = false
    }

    /// System-wide counts of keys, clicks and scrolls; any change while armed means the combo was used for something else.
    private static func inputCount() -> [UInt32] {
        [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
            .map { CGEventSource.counterForEventType(.combinedSessionState, eventType: $0) }
    }

    private func handle(_ type: CGEventType, _ flags: CGEventFlags) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .flagsChanged:
            let pressed = flags.intersection(Self.modifiers)
            if pressed == trigger.flags {
                if !armed { armed = true; dirty = false; inputCountAtArm = Self.inputCount() }
            } else if armed {
                // An extra modifier spoils the combo; it fires once every key is released cleanly.
                if !pressed.isSubset(of: trigger.flags) { dirty = true }
                guard pressed.isEmpty else { return }
                armed = false
                if !dirty, Self.inputCount() == inputCountAtArm {
                    let method = method, keep = keepCapsLock
                    DispatchQueue.main.async {
                        if keep {
                            CapsLock.preserve { InputSource.selectNext(using: method, keepCapsLock: true) }
                        } else {
                            InputSource.selectNext(using: method, keepCapsLock: false)
                        }
                    }
                }
            }
        default:
            break
        }
    }
}

/// Finds a newer GitHub release and, once the user agrees, installs it in place if it is signed by the
/// same developer. Files downloaded by the app carry no quarantine flag, and the stable signature keeps
/// macOS permissions, so an update needs no "Open Anyway" and no permissions granted again.
enum Updater {
    enum Check: Sendable { case upToDate, available(String, URL), failed(String) }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    static let homepage = URL(string: "https://github.com/dvavatsioulas/CmdShift")!
    private static let maxDownload = 20 << 20 // bytes; the real download is about 100 KB

    private static var feed: URL {
        #if TESTFEED // test builds only: lets a local server stand in for GitHub
        if let test = UserDefaults.standard.string(forKey: "updateFeed").flatMap(URL.init(string:)) { return test }
        #endif
        return URL(string: "https://api.github.com/repos/dvavatsioulas/CmdShift/releases/latest")!
    }

    /// No cookies, nothing cached on disk, always a fresh answer.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForResource = 120
        return URLSession(configuration: configuration)
    }()

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    private static func isNewer(_ other: String) -> Bool { other.compare(version, options: .numeric) == .orderedDescending }

    /// Release downloads must come from GitHub over HTTPS.
    private static func isTrusted(_ url: URL) -> Bool {
        #if TESTFEED
        return true
        #else
        return url.scheme == "https" && url.host == "github.com"
        #endif
    }

    /// Looks for a newer release; `done` runs on the main queue.
    static func check(_ done: @escaping @MainActor @Sendable (Check) -> Void) {
        let finish = onMain(done)
        var request = URLRequest(url: feed)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        session.dataTask(with: request) { data, response, error in
            if (response as? HTTPURLResponse)?.statusCode == 404 {
                return finish(.failed("CmdShift has no public release on GitHub yet."))
            }
            guard let data, let release = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let tag = release["tag_name"] as? String else {
                return finish(.failed(error?.localizedDescription ?? "No published release was found."))
            }
            let latest = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            guard isNewer(latest) else { return finish(.upToDate) }
            let assets = release["assets"] as? [[String: Any]] ?? []
            guard let asset = assets.first(where: { ($0["name"] as? String)?.hasSuffix(".zip") == true }),
                  let url = (asset["browser_download_url"] as? String).flatMap(URL.init(string:)), isTrusted(url),
                  let size = asset["size"] as? Int, size <= maxDownload else {
                return finish(.failed("Release \(latest) has no valid app attached."))
            }
            finish(.available(latest, url))
        }.resume()
    }

    /// Downloads and installs a release found by `check`; `done` gets nil on success or the reason it failed.
    static func install(from url: URL, _ done: @escaping @MainActor @Sendable (String?) -> Void) {
        let finish = onMain(done)
        session.downloadTask(with: url) { file, _, error in
            do {
                guard let file else { throw Failure(error?.localizedDescription ?? "The download failed.") }
                try install(zip: file)
                finish(nil)
            } catch {
                finish(error.localizedDescription)
            }
        }.resume()
    }

    private static func onMain<T: Sendable>(_ done: @escaping @MainActor @Sendable (T) -> Void) -> @Sendable (T) -> Void {
        { value in DispatchQueue.main.async { MainActor.assumeIsolated { done(value) } } }
    }

    /// Starts the freshly installed copy once this one has quit.
    @MainActor
    static func relaunch() {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "/bin/sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? shell.run()
        NSApp.terminate(nil)
    }

    private static func install(zip: URL) throws {
        let files = FileManager.default
        let work = files.temporaryDirectory.appendingPathComponent("CmdShift-update-\(UUID().uuidString)")
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }
        try tool("/usr/bin/ditto", "-x", "-k", zip.path, work.path)
        let update = work.appendingPathComponent("CmdShift.app")
        guard (try? update.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == false else {
            throw Failure("The download does not contain CmdShift.")
        }
        try verifySignature(of: update)
        // The signed app itself must be newer, so an old genuine release can't be replayed as an "update".
        guard let bundled = Bundle(url: update)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              isNewer(bundled) else { throw Failure("The download is not newer than this version.") }
        try? tool("/usr/bin/xattr", "-dr", "com.apple.quarantine", update.path)
        _ = try files.replaceItemAt(Bundle.main.bundleURL, withItemAt: update)
    }

    /// The update must satisfy this app's own designated requirement: same bundle ID, same certificate.
    private static func verifySignature(of app: URL) throws {
        var me: SecCode?, mine: SecStaticCode?, requirement: SecRequirement?, candidate: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &mine) == errSecSuccess, let mine,
              SecCodeCopyDesignatedRequirement(mine, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(app as CFURL, [], &candidate) == errSecSuccess, let candidate,
              SecStaticCodeCheckValidity(
                  candidate, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode),
                  requirement) == errSecSuccess
        else { throw Failure("The update is not signed by the CmdShift developer, so it was not installed.") }
    }

    private static func tool(_ path: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure("\(path) failed while installing the update.") }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let defaults = UserDefaults.standard
    private lazy var watcher = KeyWatcher(trigger: Trigger(rawValue: defaults.integer(forKey: "trigger")) ?? .command,
                                          method: (defaults.object(forKey: "method") as? Int).flatMap(Method.init) ?? .direct,
                                          keepCapsLock: defaults.object(forKey: "keepCapsLock") as? Bool ?? true)
    private var statusItem: NSStatusItem?
    private var permissionTimer: Timer?
    private var shownReady: Bool?
    private var updating = false

    /// True when every permission the chosen method needs is granted.
    private var ready: Bool { CGPreflightListenEventAccess() && (watcher.method == .direct || AXIsProcessTrusted()) }

    func applicationDidFinishLaunching(_: Notification) {
        if !CGPreflightListenEventAccess() { CGRequestListenEventAccess() }
        if watcher.method == .systemShortcut, !AXIsProcessTrusted() { requestAccessibility() }
        if !defaults.bool(forKey: "hideIcon") { showIcon() }
        syncPermission() // also schedules the re-check that starts the tap once permission is granted
        // Look for updates a minute after launch, then once a day.
        let updates = Timer(fire: Date(timeIntervalSinceNow: 60), interval: 86_400, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update(userInitiated: false) }
        }
        updates.tolerance = 30
        RunLoop.main.add(updates, forMode: .common)
    }

    private func update(userInitiated: Bool) {
        guard !updating else { return }
        updating = true
        Updater.check { [weak self] result in
            guard let self else { return }
            switch result {
            case .available(let latest, let url) where confirmUpdate(to: latest):
                Updater.install(from: url) { [weak self] failure in
                    self?.updating = false
                    if let failure { self?.alert("Couldn’t update CmdShift", failure) } else { Updater.relaunch() }
                }
                return
            case .upToDate where userInitiated:
                alert("You’re up to date", "CmdShift \(Updater.version) is the latest version.")
            case .failed(let reason) where userInitiated:
                alert("Couldn’t check for updates", reason)
            default: break
            }
            updating = false
        }
    }

    /// Asks before installing. Return does nothing, so typing can't accept an update by accident.
    private func confirmUpdate(to latest: String) -> Bool {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Update to CmdShift \(latest)?"
        alert.informativeText = "You have version \(Updater.version). CmdShift will restart, and your settings and permissions stay as they are."
        alert.addButton(withTitle: "Update").keyEquivalent = ""
        alert.addButton(withTitle: "Later").keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn
    }

    @objc private func checkForUpdates() { update(userInitiated: true) }

    // Opening the app again (Finder, Spotlight, `open -a`) brings a hidden icon back.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        defaults.set(false, forKey: "hideIcon")
        showIcon()
        return false
    }

    private func syncPermission() {
        if CGPreflightListenEventAccess() { watcher.start() } else { watcher.stop() }
        let ready = ready
        if !ready { showIcon() } // never stay invisible while setup is incomplete
        updateIcon()
        // Poll often only while waiting for a permission; otherwise a rare check catches revocation.
        let interval: TimeInterval = ready ? 30 : 2
        if permissionTimer?.timeInterval != interval {
            permissionTimer?.invalidate()
            permissionTimer = .scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncPermission() }
            }
            permissionTimer?.tolerance = interval / 2
        }
    }

    private func showIcon() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.menu = NSMenu()
        item.menu?.delegate = self
        statusItem = item
        shownReady = nil
        updateIcon()
    }

    private func updateIcon() {
        let ready = ready
        guard ready != shownReady, let button = statusItem?.button else { return }
        shownReady = ready
        // ⌘⇧ as text: the system draws it in the menu bar's own font and colour.
        button.title = ready ? "⌘⇧" : ""
        button.image = ready ? nil : NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "CmdShift needs a permission")
        button.setAccessibilityLabel("CmdShift")
    }

    // Build the menu fresh each time it opens so it always reflects current state.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if !CGPreflightListenEventAccess() {
            menu.addItem(item("⚠︎ Allow Input Monitoring…", #selector(openInputMonitoring)))
        }
        if watcher.method == .systemShortcut {
            if !AXIsProcessTrusted() {
                menu.addItem(item("⚠︎ Allow Accessibility…", #selector(openAccessibility)))
            } else if InputSource.systemHotkey() == nil {
                menu.addItem(item("⚠︎ Turn On “Select next source” Shortcut…", #selector(openShortcuts)))
            }
        }
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        menu.addItem(.sectionHeader(title: "Switch Input Source With"))
        for trigger in Trigger.allCases {
            let entry = item(trigger.title, #selector(selectTrigger))
            entry.tag = trigger.rawValue
            entry.state = trigger == watcher.trigger ? .on : .off
            menu.addItem(entry)
        }
        menu.addItem(.sectionHeader(title: "Switching Method"))
        for method in Method.allCases {
            let entry = item(method.title, #selector(selectMethod))
            entry.tag = method.rawValue
            entry.state = method == watcher.method ? .on : .off
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        let caps = item("Keep Caps Lock On", #selector(toggleCapsLock))
        caps.state = watcher.keepCapsLock ? .on : .off
        caps.toolTip = "macOS turns Caps Lock off when you switch language. Keep this on to turn it straight back on."
        menu.addItem(caps)
        let login = item("Open at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(item("Hide Menu Bar Icon", #selector(hideIcon)))
        menu.addItem(.separator())
        menu.addItem(item("Check for Updates…", #selector(checkForUpdates)))
        menu.addItem(item("About CmdShift", #selector(about)))
        menu.addItem(NSMenuItem(title: "Quit CmdShift", action: #selector(NSApp.terminate), keyEquivalent: "q"))
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func selectTrigger(_ sender: NSMenuItem) {
        guard let trigger = Trigger(rawValue: sender.tag) else { return }
        watcher.trigger = trigger
        defaults.set(trigger.rawValue, forKey: "trigger")
    }

    @objc private func selectMethod(_ sender: NSMenuItem) {
        guard let method = Method(rawValue: sender.tag) else { return }
        watcher.method = method
        defaults.set(method.rawValue, forKey: "method")
        if method == .systemShortcut, !AXIsProcessTrusted() { requestAccessibility() }
        syncPermission()
    }

    @objc private func toggleCapsLock() {
        watcher.keepCapsLock.toggle()
        defaults.set(watcher.keepCapsLock, forKey: "keepCapsLock")
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            alert("Couldn't change Open at Login", error.localizedDescription)
        }
    }

    @objc private func hideIcon() {
        guard alert("Hide the menu bar icon?",
                    "CmdShift keeps running. Open CmdShift again from Applications or Spotlight to bring the icon back.",
                    confirm: "Hide") else { return }
        defaults.set(true, forKey: "hideIcon")
        statusItem.map(NSStatusBar.system.removeStatusItem)
        statusItem = nil
    }

    @objc private func openInputMonitoring() { openSettings("com.apple.preference.security?Privacy_ListenEvent") }
    @objc private func openAccessibility() { openSettings("com.apple.preference.security?Privacy_Accessibility") }
    @objc private func openShortcuts() { openSettings("com.apple.Keyboard-Settings.extension") }

    private func openSettings(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:" + pane)!)
    }

    @objc private func about() {
        NSApp.activate()
        let link = NSAttributedString(string: "github.com/dvavatsioulas/CmdShift", attributes: [
            .link: Updater.homepage, .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
        ])
        let credits = NSMutableAttributedString(attributedString: link)
        credits.setAlignment(.center, range: NSRange(location: 0, length: credits.length))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    // AXIsProcessTrusted is read live; CGPreflightPostEventAccess caches its first answer per process.
    private func requestAccessibility() {
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// Shows a message. With `confirm` it adds a Cancel button and returns whether the user confirmed.
    @discardableResult
    private func alert(_ title: String, _ text: String, confirm: String? = nil) -> Bool {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        if let confirm {
            alert.addButton(withTitle: confirm)
            alert.addButton(withTitle: "Cancel")
        }
        return alert.runModal() == .alertFirstButtonReturn
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
