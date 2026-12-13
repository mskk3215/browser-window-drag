import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import ScriptingBridge

private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
        return nil
    }
    return value
}

private func elementAttribute(_ element: AXUIElement, _ name: String) -> AXUIElement? {
    guard let value = attribute(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return (value as! AXUIElement)
}

private func accessibilityFrame(of element: AXUIElement) -> CGRect? {
    guard let position = attribute(element, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
          let size = attribute(element, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
    var origin = CGPoint.zero
    var dimensions = CGSize.zero
    guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
          AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
    return CGRect(origin: origin, size: dimensions)
}

private var chromePID: pid_t? {
    NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first?.processIdentifier
}

private let dragStartDistance: CGFloat = 10

private final class Drag {
    let window: AXUIElement
    let frame: CGRect
    let pid: pid_t
    private let pointerStart: CGPoint
    private var started = false
    // Resolved, used and updated only on the serial movement queue.
    private lazy var chromeWindow = scriptedWindow(for: self)

    init(window: AXUIElement, frame: CGRect, pid: pid_t, pointerStart: CGPoint) {
        self.window = window
        self.frame = frame
        self.pid = pid
        self.pointerStart = pointerStart
    }

    func position(for pointer: CGPoint) -> CGPoint? {
        let dx = pointer.x - pointerStart.x
        let dy = pointer.y - pointerStart.y
        // Match Chromium's tab-drag start distance in logical points.
        guard started || hypot(dx, dy) > dragStartDistance else { return nil }
        started = true
        return CGPoint(x: frame.minX + dx, y: frame.minY + dy)
    }

    func move(to position: CGPoint?) {
        let window = chromeWindow // Prepare the route on mouse down.
        guard var position else { return }
        if let window {
            window.setValue(NSValue(rect: CGRect(origin: position, size: frame.size)), forKey: "bounds")
            if window.lastError() == nil { return }
            chromeWindow = nil
        }
        guard let value = AXValueCreate(.cgPoint, &position) else { return }
        AXUIElementSetAttributeValue(self.window, kAXPositionAttribute as CFString, value)
    }
}

private func scriptedWindow(for drag: Drag) -> SBObject? {
    guard let chrome = SBApplication(processIdentifier: drag.pid) else { return nil }
    chrome.sendMode = AESendMode(kAEWaitReply | kAENeverInteract)
    chrome.timeout = 4 // Apple Event timeout in 1/60-second ticks.

    let bounds = NSSelectorFromString("bounds")
    guard chrome.responds(to: NSSelectorFromString("windows")),
          let windows = chrome.value(forKey: "windows") as? SBElementArray,
          let first = windows.firstObject as? SBObject, first.responds(to: bounds),
          let frames = windows.value(forKey: "bounds") as? [NSValue] else { return nil }

    let matches = frames.indices.filter { frames[$0].rectValue == drag.frame }
    guard matches.count == 1, let index = matches.first, index < windows.count,
          let candidate = windows.object(at: index) as? SBObject, candidate.responds(to: NSSelectorFromString("id")),
          let id = (candidate.value(forKey: "id") as? String).flatMap(Int32.init),
          let window = windows.object(withID: NSNumber(value: id)) as? SBObject,
          window.responds(to: bounds), window.responds(to: NSSelectorFromString("setBounds:")),
          (window.value(forKey: "bounds") as? NSValue)?.rectValue == drag.frame else { return nil }
    return window
}

private final class WindowMover {
    private let lock = NSLock()
    private var pending: (drag: Drag, position: CGPoint?)?
    private let source = DispatchSource.makeUserDataAddSource(
        queue: DispatchQueue(label: "ChromeWindowDrag.move", qos: .userInteractive)
    )

    init() {
        source.setEventHandler { [weak self] in self?.moveLatest() }
        source.activate()
    }

    func submit(_ drag: Drag, position: CGPoint? = nil) {
        lock.withLock { pending = (drag, position) }
        source.add(data: 1)
    }

    private func moveLatest() {
        let move = lock.withLock {
            defer { pending = nil }
            return pending
        }
        if let move { move.drag.move(to: move.position) }
    }
}

private final class ChromeDrag: NSObject, NSApplicationDelegate {
    private let system = AXUIElementCreateSystemWide()
    private let mover = WindowMover()
    private let hitTestQueue = DispatchQueue(label: "ChromeWindowDrag.hit-test", qos: .userInteractive)
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let permissionItem = NSMenuItem(
        title: "アクセシビリティを許可…", action: #selector(requestAccessibilityPermission), keyEquivalent: ""
    )
    private let titleBarHeight: CGFloat = 46
    private let resizeBorder: CGFloat = 5
    private let tabTopMargin: Range<CGFloat> = 3..<6
    private var tap: CFMachPort?
    private var permissionTimer: Timer?
    private var drag: Drag?
    private var hitTestInFlight = false
    private var pendingPress: CGPoint?

    func applicationDidFinishLaunching(_ notification: Notification) {
        status.button?.image = NSImage(systemSymbolName: "macwindow", accessibilityDescription: "Browser Window Drag")
        status.button?.toolTip = "Browser Window Drag"
        let menu = NSMenu()
        menu.autoenablesItems = false
        permissionItem.target = self
        menu.addItem(permissionItem)
        menu.addItem(
            withTitle: "Chromeの操作を許可…", action: #selector(requestChromePermission), keyEquivalent: ""
        ).target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
        status.menu = menu
        startIfPermitted()
    }

    @objc private func requestChromePermission() {
        guard let chromePID else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let target = NSAppleEventDescriptor(processIdentifier: chromePID)
            if let address = target.aeDesc {
                AEDeterminePermissionToAutomateTarget(address, typeWildCard, typeWildCard, true)
            }
        }
    }

    @objc private func requestAccessibilityPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(settings)
        }
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.startIfPermitted()
        }
    }

    private func startIfPermitted() {
        guard tap == nil else { return }
        guard AXIsProcessTrusted() else { return }
        AXUIElementSetMessagingTimeout(system, 0.05)
        // Warm up both queries before the first time-limited hit test.
        _ = onscreenWindows()
        if let cursor = CGEvent(source: nil) { _ = hitElement(at: cursor.location) }

        let events: [CGEventType] = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        let mask = events.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, info in
                guard let info else { return Unmanaged.passUnretained(event) }
                return Unmanaged<ChromeDrag>.fromOpaque(info).takeUnretainedValue().handle(type, event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            permissionItem.title = "マウス操作を有効にできません。再試行…"
            return
        }
        self.tap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        permissionItem.title = "Chromeの上端の空白をドラッグ"
        permissionItem.isEnabled = false
        permissionTimer?.invalidate()
        permissionTimer = nil
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            pendingPress = nil
            drag = nil
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .leftMouseDown:
            pendingPress = nil
            drag = nil
            let flags = event.flags.intersection([.maskAlternate, .maskControl, .maskCommand, .maskShift])
            let clicks = event.getIntegerValueField(.mouseEventClickState)
            if flags.isEmpty && clicks == 1 { prepareDrag(at: event.location) }
        case .leftMouseDragged:
            let point = event.location
            if let start = pendingPress, hypot(point.x - start.x, point.y - start.y) > dragStartDistance {
                pendingPress = nil
            }
            guard let drag, let position = drag.position(for: point) else { break }
            mover.submit(drag, position: position)
            return nil
        case .leftMouseUp:
            pendingPress = nil
            drag = nil
        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }

    private func prepareDrag(at point: CGPoint) {
        guard !hitTestInFlight else { return }
        pendingPress = point
        hitTestInFlight = true
        let deadline = DispatchTime.now() + .milliseconds(30)
        // Window and Accessibility queries must not delay delivery of the click.
        hitTestQueue.async { [weak self] in
            let candidate = self?.beginDrag(at: point, deadline: deadline)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.hitTestInFlight = false
                guard self.pendingPress != nil else { return }
                self.pendingPress = nil
                guard DispatchTime.now() < deadline, let candidate else { return }
                self.drag = candidate
                self.mover.submit(candidate)
            }
        }
    }

    private func onscreenWindows() -> [[String: Any]]? {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    }

    // Find the visible Chrome window before asking Accessibility to hit-test.
    private func chromeTitleBar(at point: CGPoint) -> pid_t? {
        guard let chromePID, let windows = onscreenWindows() else { return nil }
        for window in windows {
            guard window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  frame.contains(point) else { continue }
            guard window[kCGWindowOwnerPID as String] as? pid_t == chromePID,
                  (tabTopMargin.lowerBound..<titleBarHeight).contains(point.y - frame.minY),
                  point.x >= frame.minX + resizeBorder,
                  point.x < frame.maxX - resizeBorder else { return nil }
            return chromePID
        }
        return nil
    }

    private func hitElement(at point: CGPoint) -> AXUIElement? {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success else { return nil }
        return hit
    }

    private func beginDrag(at point: CGPoint, deadline: DispatchTime) -> Drag? {
        guard DispatchTime.now() < deadline, let chromePID = chromeTitleBar(at: point),
              DispatchTime.now() < deadline, let hit = hitElement(at: point) else { return nil }
        var pid: pid_t = 0
        guard DispatchTime.now() < deadline,
              AXUIElementGetPid(hit, &pid) == .success, pid == chromePID,
              attribute(hit, kAXRoleAttribute) as? String == kAXGroupRole,
              let window = elementAttribute(hit, kAXWindowAttribute) else { return nil }
        guard attribute(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
              attribute(window, "AXFullScreen") as? Bool == false,
              let frame = accessibilityFrame(of: window),
              DispatchTime.now() < deadline,
              isTabStripGap(hit, at: point, windowTop: frame.minY, deadline: deadline) ||
              (DispatchTime.now() < deadline && isTrafficLightGap(at: point, in: window, frame: frame)) else { return nil }
        var settable = DarwinBoolean(false)
        guard DispatchTime.now() < deadline,
              AXUIElementIsAttributeSettable(window, kAXPositionAttribute as CFString, &settable) == .success,
              settable.boolValue else { return nil }
        return Drag(window: window, frame: frame, pid: chromePID, pointerStart: point)
    }

    private func isTabStripGap(_ hit: AXUIElement, at point: CGPoint, windowTop: CGFloat, deadline: DispatchTime) -> Bool {
        guard let children = attribute(hit, kAXChildrenAttribute) as? [AXUIElement], children.isEmpty,
              let frame = accessibilityFrame(of: hit),
              frame.minY == windowTop, (30...titleBarHeight).contains(frame.height), frame.contains(point),
              let parent = elementAttribute(hit, kAXParentAttribute),
              let siblings = attribute(parent, kAXChildrenAttribute) as? [AXUIElement],
              let last = siblings.last, CFEqual(last, hit), siblings.count >= 2 else { return false }
        let neighbor = siblings[siblings.count - 2]
        let role = attribute(neighbor, kAXRoleAttribute) as? String
        let distanceFromTop = point.y - windowTop
        if role == kAXButtonRole { return distanceFromTop >= resizeBorder }

        // Stay between the window resize edge and the tab click target.
        guard tabTopMargin.contains(distanceFromTop), role == kAXTabGroupRole,
              let tabs = attribute(neighbor, kAXChildrenAttribute) as? [AXUIElement] else { return false }
        var foundTab = false
        for tab in tabs {
            guard DispatchTime.now() < deadline, let bounds = accessibilityFrame(of: tab) else { return false }
            guard bounds.contains(point) else { continue }
            guard !foundTab,
                  attribute(tab, kAXRoleAttribute) as? String == kAXRadioButtonRole,
                  attribute(tab, kAXSelectedAttribute) as? Bool == false else { return false }
            foundTab = true
        }
        return foundTab
    }

    private func isTrafficLightGap(at point: CGPoint, in window: AXUIElement, frame: CGRect) -> Bool {
        guard point.x < frame.midX, point.y - frame.minY >= resizeBorder,
              let zoom = elementAttribute(window, kAXZoomButtonAttribute).flatMap(accessibilityFrame),
              zoom.maxX < frame.midX, point.x < zoom.maxX, !zoom.contains(point) else { return false }
        // The native window buttons are vertically centered in the title bar.
        let bottom = zoom.midY + (zoom.midY - frame.minY)
        guard point.y < bottom else { return false }
        return [kAXCloseButtonAttribute, kAXMinimizeButtonAttribute].allSatisfy { attribute in
            guard let button = elementAttribute(window, attribute).flatMap(accessibilityFrame) else { return false }
            return !button.contains(point)
        }
    }
}

let application = NSApplication.shared
private let chromeDrag = ChromeDrag()
application.setActivationPolicy(.accessory)
application.delegate = chromeDrag
application.run()
