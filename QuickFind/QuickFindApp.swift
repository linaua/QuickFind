import SwiftUI
import AppKit
import Combine

extension Notification.Name {
    static let hideQuickFind = Notification.Name("QuickFind.hide")
}

struct AppInfo: Identifiable {
    let id   = UUID()
    let name : String
    let url  : URL
    let icon : NSImage
}

final class ContentViewModel: ObservableObject {
    @Published var searchText    : String    = ""
    @Published var filteredApps  : [AppInfo] = []
    @Published var selectedIndex : Int       = 0
    @Published var isLoading     : Bool      = true

    let focusTrigger = PassthroughSubject<Void, Never>()

    private var allApps      : [AppInfo]          = []
    private var cancellables : Set<AnyCancellable> = []

    init() {
        loadApps()
        $searchText
            .debounce(for: .milliseconds(60), scheduler: RunLoop.main)
            .sink { [weak self] text in self?.filter(text) }
            .store(in: &cancellables)
    }

    private func loadApps() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let apps = Self.discoverApps()
            DispatchQueue.main.async {
                self?.allApps   = apps
                self?.isLoading = false
            }
        }
    }

    private static func discoverApps() -> [AppInfo] {
        let workspace = NSWorkspace.shared
        let fm        = FileManager.default
        var seen      = Set<String>()
        var result    = [AppInfo]()

        let roots = [
            "/Applications",
            "/System/Applications",
            "/System/Applications/Utilities",
            NSHomeDirectory() + "/Applications",
            "/System/Library/CoreServices"
        ]

        func add(path: String) {
            guard path.hasSuffix(".app") else { return }
            let name = URL(fileURLWithPath: path)
                .deletingPathExtension()
                .lastPathComponent
            guard !seen.contains(name) else { return }
            seen.insert(name)
            let icon = workspace.icon(forFile: path)
            icon.size = NSSize(width: 40, height: 40)
            result.append(AppInfo(name: name, url: URL(fileURLWithPath: path), icon: icon))
        }

        for root in roots {
            guard let items = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for item in items {
                let full = "\(root)/\(item)"
                add(path: full)
                var isDir: ObjCBool = false
                fm.fileExists(atPath: full, isDirectory: &isDir)
                if isDir.boolValue, !item.hasSuffix(".app"),
                   let sub = try? fm.contentsOfDirectory(atPath: full) {
                    sub.forEach { add(path: "\(full)/\($0)") }
                }
            }
        }

        return result.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    private func filter(_ query: String) {
        guard !query.isEmpty else {
            filteredApps  = []
            selectedIndex = 0
            return
        }
        let q = query.lowercased()
        typealias Hit = (app: AppInfo, score: Int)
        let hits: [Hit] = allApps.compactMap { app in
            let name = app.name.lowercased()
            if name == q         { return (app, 1000) }
            if name.hasPrefix(q) { return (app, 800)  }
            let words = name.components(separatedBy: CharacterSet(charactersIn: " -."))
            if words.contains(where: { $0.hasPrefix(q) }) { return (app, 600) }
            if name.contains(q)  { return (app, 400)  }
            var idx = name.startIndex
            for ch in q {
                guard let pos = name[idx...].firstIndex(of: ch) else { return nil }
                idx = name.index(after: pos)
            }
            return (app, q.count)
        }
        filteredApps  = hits.sorted { $0.score > $1.score }.prefix(10).map { $0.app }
        selectedIndex = 0
        // ← ДОДАЙ ЦЕЙ РЯДОК
        print("🔍 query='\(q)' allApps=\(allApps.count) filteredApps=\(filteredApps.count)")
    }

    func openSelected() {
        guard selectedIndex < filteredApps.count else { return }
        launch(filteredApps[selectedIndex])
    }

    func launch(_ app: AppInfo) {
        NSWorkspace.shared.openApplication(
            at: app.url,
            configuration: NSWorkspace.OpenConfiguration()
        ) { _, error in
            if let err = error { print("Launch error: \(err)") }
        }
        NotificationCenter.default.post(name: .hideQuickFind, object: nil)
    }

    func selectNext()     { if selectedIndex < filteredApps.count - 1 { selectedIndex += 1 } }
    func selectPrevious() { if selectedIndex > 0 { selectedIndex -= 1 } }
    func reset()          { searchText = ""; selectedIndex = 0 }
}

@main
struct QuickFindApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    var body: some Scene {
        Settings { EmptyView() }
    }
}

// MARK: - Draggable Panel
final class DraggablePanel: NSPanel {
    private var dragStart: NSPoint?

    override var canBecomeKey: Bool  { true }
    override var canBecomeMain: Bool { true }

    override func mouseDown(with event: NSEvent) {
        let loc = event.locationInWindow
        let contentHeight = contentView?.frame.height ?? 0
        let contentRect = NSRect(x: 44, y: 44, width: frame.width - 88, height: contentHeight - 88)
        if !contentRect.contains(loc) {
            dragStart = event.locationInWindow
        } else {
            super.mouseDown(with: event)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else {
            super.mouseDragged(with: event)
            return
        }
        let current = event.locationInWindow
        let dx = current.x - start.x
        let dy = current.y - start.y
        setFrameOrigin(NSPoint(x: frame.origin.x + dx, y: frame.origin.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        if dragStart != nil {
            dragStart = nil
        } else {
            super.mouseUp(with: event)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {

    private var panel         : DraggablePanel!
    private var statusItem    : NSStatusItem!
    let viewModel             = ContentViewModel()
    private var eventTap      : CFMachPort?
    private var localMonitor  : Any?
    private var retryTimer    : Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        buildPanel()
        buildStatusBar()
        requestAccessibilityAndSetup()
        NotificationCenter.default.addObserver(
            self, selector: #selector(hidePanel),
            name: .hideQuickFind, object: nil
        )
    }

    // MARK: - Accessibility
    private func requestAccessibilityAndSetup() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        AXIsProcessTrustedWithOptions(options as CFDictionary)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            self.trySetupEventTap()
        }
    }

    private func trySetupEventTap() {
        if AXIsProcessTrusted() {
            setupEventTap()
            retryTimer?.invalidate()
            retryTimer = nil
        } else {
            if retryTimer == nil {
                retryTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
                    self?.trySetupEventTap()
                }
            }
        }
    }

    // MARK: - Status Bar
    private func buildStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "magnifyingglass",
                                   accessibilityDescription: "QuickFind")
            button.action = #selector(togglePanel)
            button.target = self
        }
    }

    // MARK: - Panel
    private func buildPanel() {
        panel = DraggablePanel(
            contentRect : NSRect(x: 0, y: 0, width: 680, height: 520),
            styleMask   : [.borderless, .fullSizeContentView, .nonactivatingPanel],
            backing     : .buffered,
            defer       : true
        )

        // ← ВИПРАВЛЕННЯ: створюємо hosting БЕЗ autoresizingMask
        let hosting = NSHostingView(rootView: ContentView(viewModel: viewModel))
        hosting.translatesAutoresizingMaskIntoConstraints = false

        panel.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 680, height: 520))

        if let container = panel.contentView {
            container.addSubview(hosting)
            NSLayoutConstraint.activate([
                hosting.topAnchor.constraint(equalTo: container.topAnchor),
                hosting.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                hosting.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: container.trailingAnchor)
            ])
        }

        panel.backgroundColor    = .clear
        panel.isOpaque           = false
        panel.hasShadow          = false
        panel.isFloatingPanel    = true
        panel.level              = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate  = false
        panel.delegate           = self
    }

    // MARK: - CGEventTap
    private func setupEventTap() {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        eventTap = CGEvent.tapCreate(
            tap:              .cgSessionEventTap,
            place:            .headInsertEventTap,
            options:          .defaultTap,
            eventsOfInterest: mask,
            callback: { _, _, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon = refcon else { return Unmanaged.passRetained(event) }
                let d = Unmanaged<AppDelegate>.fromOpaque(refcon).takeUnretainedValue()
                let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                let flags   = event.flags
                let cmdOnly = flags.contains(.maskCommand)   &&
                             !flags.contains(.maskShift)     &&
                             !flags.contains(.maskAlternate) &&
                             !flags.contains(.maskControl)
                if keyCode == 14 && cmdOnly {
                    DispatchQueue.main.async { d.togglePanel() }
                    return nil
                }
                return Unmanaged.passRetained(event)
            },
            userInfo: selfPtr
        )

        if let tap = eventTap {
            let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            print("✅ Hotkey ⌘E активний")
        } else {
            print("❌ Потрібен дозвіл Accessibility!")
        }
    }

    // MARK: - Toggle
    @objc func togglePanel() {
        panel.isVisible ? hidePanel() : showPanel()
    }

    private func showPanel() {
        guard let screen = NSScreen.main else { return }
        let w: CGFloat = 680, h: CGFloat = 520
        let x = screen.frame.minX + (screen.frame.width - w) / 2
        let y = screen.frame.minY + screen.frame.height * 0.60
        panel.setFrame(NSRect(x: x, y: y, width: w, height: h), display: false)
        viewModel.reset()

        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        installLocalKeyMonitor()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            self.panel.makeKey()
            NSApp.activate(ignoringOtherApps: true)
            self.viewModel.focusTrigger.send()
        }
    }

    @objc func hidePanel() {
        removeLocalKeyMonitor()
        panel.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        hidePanel()
    }

    // MARK: - Local Monitor
    private func installLocalKeyMonitor() {
        guard localMonitor == nil else { return }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self else { return event }
            switch event.keyCode {
            case 125: self.viewModel.selectNext();     return nil
            case 126: self.viewModel.selectPrevious(); return nil
            case 36:  self.viewModel.openSelected();   return nil
            case 53:  self.hidePanel();                return nil
            default:  return event
            }
        }
    }

    private func removeLocalKeyMonitor() {
        if let m = localMonitor {
            NSEvent.removeMonitor(m)
            localMonitor = nil
        }
    }
}
