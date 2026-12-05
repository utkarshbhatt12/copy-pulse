import Cocoa
import IOKit.hid
import ServiceManagement
import os

private let log = Logger(subsystem: "com.utkarsh.copypulse", category: "clipboard")

// MARK: - Metrics

private enum Metrics {
    static let height: CGFloat = 34
    static let cornerRadius: CGFloat = 12
    static let horizontalPadding: CGFloat = 14
    static let iconSide: CGFloat = 14
    static let iconGap: CGFloat = 6
    static let labelFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
    /// Transparent margin around the pill so its drop shadow has room to draw.
    static let shadowPadding: CGFloat = 12
    static let visibleDuration: TimeInterval = 0.95
}

// MARK: - Pill view

/// Floating "Copied" pill. Uses the system glass material on macOS 26+ and a
/// popover-material blur before that, so it follows the current appearance
/// (light/dark) and the user's accent colour instead of hard-coded colours.
private final class PillView: NSView {
    static let useGlass: Bool = {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { return true }
        #endif
        return false
    }()

    /// Non-zero only on the fallback path, where the drop shadow is ours.
    static var shadowPadding: CGFloat { useGlass ? 0 : Metrics.shadowPadding }

    static func iconWidth(forSymbol name: String) -> CGFloat {
        let natural = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.size
            ?? NSSize(width: Metrics.iconSide, height: Metrics.iconSide)
        guard natural.height > 0 else { return Metrics.iconSide }
        // Match the height, keep the symbol's own aspect ratio.
        return ceil(Metrics.iconSide * natural.width / natural.height)
    }

    static func windowSize(
        forText text: String,
        symbolName: String = "checkmark.circle.fill"
    ) -> NSSize {
        let textWidth = (text as NSString).size(withAttributes: [.font: Metrics.labelFont]).width
        let pillWidth = Metrics.horizontalPadding * 2 + iconWidth(forSymbol: symbolName)
            + Metrics.iconGap + ceil(textWidth)
        let pad = shadowPadding
        return NSSize(width: pillWidth + pad * 2, height: Metrics.height + pad * 2)
    }

    /// Carries the spring/settle transforms. Deliberately a subview rather than
    /// the window's content view, so AppKit's window geometry is never touched.
    var animationLayer: CALayer? { host.layer }

    private let host = NSView()
    private let backgroundView: NSView
    private let contentView = NSView()
    private let iconView = NSImageView()
    private let labelView = NSTextField(labelWithString: "Copied")
    private var symbolName = "checkmark.circle.fill"

    init() {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), Self.useGlass {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = Metrics.cornerRadius
            backgroundView = glass
        } else {
            let effect = NSVisualEffectView()
            effect.material = .popover
            effect.blendingMode = .behindWindow
            effect.state = .active
            backgroundView = effect
        }
        #else
        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        backgroundView = effect
        #endif

        super.init(frame: .zero)

        wantsLayer = true

        host.wantsLayer = true
        host.addSubview(backgroundView)
        addSubview(host)

        labelView.font = Metrics.labelFont
        labelView.textColor = .labelColor
        labelView.drawsBackground = false
        labelView.isBordered = false

        iconView.image = NSImage(
            systemSymbolName: "checkmark.circle.fill",
            accessibilityDescription: "Copied"
        )?.withSymbolConfiguration(
            NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        )
        iconView.contentTintColor = .controlAccentColor
        iconView.imageScaling = .scaleProportionallyUpOrDown

        contentView.addSubview(iconView)
        contentView.addSubview(labelView)
        contentView.wantsLayer = true

        #if compiler(>=6.2)
        if #available(macOS 26.0, *), let glass = backgroundView as? NSGlassEffectView {
            glass.contentView = contentView
        } else {
            backgroundView.addSubview(contentView)
            backgroundView.wantsLayer = true
            if let layer = backgroundView.layer {
                layer.cornerRadius = Metrics.cornerRadius
                layer.cornerCurve = .continuous
                layer.masksToBounds = true
                layer.borderWidth = 1
            }
        }
        #else
        backgroundView.addSubview(contentView)
        backgroundView.wantsLayer = true
        if let layer = backgroundView.layer {
            layer.cornerRadius = Metrics.cornerRadius
            layer.cornerCurve = .continuous
            layer.masksToBounds = true
            layer.borderWidth = 1
        }
        #endif

        updateChrome()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func set(text: String, symbolName: String) {
        self.symbolName = symbolName
        labelView.stringValue = text
        iconView.image = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: text
        )?.withSymbolConfiguration(
            NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        )
        needsLayout = true
    }

    override func layout() {
        super.layout()

        host.frame = bounds

        let inset = Self.shadowPadding
        backgroundView.frame = bounds.insetBy(dx: inset, dy: inset)
        contentView.frame = backgroundView.bounds

        let content = contentView.bounds
        let iconWidth = Self.iconWidth(forSymbol: symbolName)
        iconView.frame = NSRect(
            x: Metrics.horizontalPadding,
            y: content.midY - Metrics.iconSide / 2,
            width: iconWidth,
            height: Metrics.iconSide
        )
        labelView.sizeToFit()
        labelView.setFrameOrigin(
            NSPoint(
                x: iconView.frame.maxX + Metrics.iconGap,
                y: content.midY - labelView.frame.height / 2
            )
        )

        if let layer = host.layer {
            // Scale animations should grow from the pill's centre without an
            // implicit Core Animation slide when resizing between "Copied" and "Cut".
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            layer.position = CGPoint(x: host.frame.midX, y: host.frame.midY)
            CATransaction.commit()
        }
        updateChrome()
    }

    private func updateChrome() {
        guard let layer = host.layer else { return }

        if Self.useGlass {
            // Glass draws its own lighting and edge treatment.
            layer.shadowOpacity = 0
            return
        }

        let inset = Self.shadowPadding
        let pillRect = bounds.insetBy(dx: inset, dy: inset)
        guard pillRect.width > 0, pillRect.height > 0 else { return }

        let radius = min(Metrics.cornerRadius, pillRect.height / 2)
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = 0.20
        layer.shadowRadius = 12
        layer.shadowOffset = CGSize(width: 0, height: -2)
        layer.shadowPath = CGPath(
            roundedRect: pillRect,
            cornerWidth: radius,
            cornerHeight: radius,
            transform: nil
        )

        effectiveAppearance.performAsCurrentDrawingAppearance {
            backgroundView.layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateChrome()
    }
}

// MARK: - Overlay panel

private final class HUDPanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false // glass / pill draws its own, so it follows the rounded shape
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        ignoresMouseEvents = true
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class HUDController {
    private let panel = HUDPanel()
    private let pill = PillView()
    private var generation = 0
    private var hideWorkItem: DispatchWorkItem?

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    init() {
        // Sizing the panel before handing it the content view avoids laying the
        // pill out at a zero/undefined size.
        panel.setFrame(NSRect(origin: .zero, size: PillView.windowSize(forText: "Copied")), display: false)
        panel.contentView = pill
    }

    func flash(text: String, symbolName: String, near point: NSPoint) {
        generation += 1
        let currentGeneration = generation
        hideWorkItem?.cancel()

        let alreadyVisible = panel.isVisible

        let size = PillView.windowSize(forText: text, symbolName: symbolName)
        pill.set(text: text, symbolName: symbolName)
        position(near: point, size: size)
        pill.layoutSubtreeIfNeeded()

        if alreadyVisible {
            // Another copy landed while the pill is on screen: keep the window
            // and just nudge it, so quick repeated copies don't flicker.
            resetPillTransform()
            playPulse()
            animatePanelAlpha(to: 1, duration: 0.08)
        } else {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            playEntrance()
        }

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == currentGeneration else { return }
            self.dismiss(currentGeneration: currentGeneration)
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Metrics.visibleDuration,
            execute: work
        )
    }

    private func dismiss(currentGeneration: Int) {
        if reduceMotion {
            animatePanelAlpha(to: 0, duration: 0.16) { [weak self] in
                guard let self, self.generation == currentGeneration else { return }
                self.panel.orderOut(nil)
            }
            return
        }

        // A small sink combined with the fade reads as the pill settling away.
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.18)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeIn))
        pill.animationLayer?.transform = CATransform3DConcat(
            CATransform3DMakeTranslation(0, -2, 0),
            CATransform3DMakeScale(0.98, 0.98, 1)
        )
        CATransaction.commit()

        animatePanelAlpha(to: 0, duration: 0.18) { [weak self] in
            guard let self, self.generation == currentGeneration else { return }
            self.panel.orderOut(nil)
            self.resetPillTransform()
        }
    }

    private func playEntrance() {
        guard let layer = pill.animationLayer else { return }
        resetPillTransform()

        if reduceMotion {
            animatePanelAlpha(to: 1, duration: 0.12)
            return
        }

        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = NSValue(caTransform3D: CATransform3DConcat(
            CATransform3DMakeTranslation(0, -4, 0),
            CATransform3DMakeScale(0.94, 0.94, 1)
        ))
        spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        spring.mass = 1
        spring.stiffness = 330
        spring.damping = 26
        spring.duration = spring.settlingDuration
        layer.add(spring, forKey: "entrance")

        animatePanelAlpha(to: 1, duration: 0.16)
    }

    private func playPulse() {
        guard let layer = pill.animationLayer, !reduceMotion else { return }

        let pulse = CAKeyframeAnimation(keyPath: "transform.scale")
        pulse.values = [1.0, 0.965, 1.0]
        pulse.keyTimes = [0, 0.45, 1]
        pulse.duration = 0.22
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(pulse, forKey: "pulse")
    }

    private func resetPillTransform() {
        guard let layer = pill.animationLayer else { return }
        layer.removeAllAnimations()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DIdentity
        CATransaction.commit()
    }

    private func animatePanelAlpha(to alpha: CGFloat, duration: TimeInterval, completion: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: alpha > 0.5 ? .easeOut : .easeIn)
            panel.animator().alphaValue = alpha
        }, completionHandler: completion)
    }

    private func position(near point: NSPoint, size: NSSize) {
        guard let screen = screen(for: point) else {
            return
        }
        let visible = screen.visibleFrame
        let pad = PillView.shadowPadding
        let margin: CGFloat = 6

        // The pill (not its shadow padding) sits below-right of the pointer.
        var origin = NSPoint(
            x: point.x + 12 - pad,
            y: point.y - 8 - (size.height - pad * 2) - pad
        )
        if origin.x + size.width > visible.maxX - margin {
            origin.x = point.x - 12 - size.width + pad
        }
        if origin.y < visible.minY + margin {
            origin.y = point.y + 8 - pad
        }
        origin.x = min(max(origin.x, visible.minX + margin), visible.maxX - size.width - margin)
        origin.y = min(max(origin.y, visible.minY + margin), visible.maxY - size.height - margin)

        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    /// Matches the screen containing `point` using inclusive bounds so a pointer
    /// parked on the top/right edge of a secondary display never falls back to
    /// the primary screen.
    private func screen(for point: NSPoint) -> NSScreen? {
        if let hit = NSScreen.screens.first(where: { screen in
            let f = screen.frame
            return point.x >= f.minX && point.x <= f.maxX
                && point.y >= f.minY && point.y <= f.maxY
        }) {
            return hit
        }
        return NSScreen.screens.min(by: { a, b in
            Self.distanceSquared(from: point, to: a.frame)
                < Self.distanceSquared(from: point, to: b.frame)
        }) ?? NSScreen.main
    }

    private static func distanceSquared(from point: NSPoint, to rect: NSRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return dx * dx + dy * dy
    }
}

// MARK: - Cut detection

/// ⌘X writes the same pasteboard data as ⌘C, so the only way to tell them
/// apart is to watch the key press. That needs Input Monitoring permission;
/// without it this stays dormant and every change is reported as a copy.
private final class CutDetector {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var lastCutAt = Date.distantPast

    private(set) var isActive = false

    static var hasAccess: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    @discardableResult
    static func requestAccess() -> Bool {
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }

    func start() -> Bool {
        guard !isActive else { return true }

        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: cutEventCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.tap = tap
        self.source = source
        isActive = true
        log.info("cut detection active")
        return true
    }

    func stop() {
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        source = nil
        tap = nil
        isActive = false
    }

    func noteCut() {
        lastCutAt = Date()
    }

    /// True once if a ⌘X was seen recently, then the mark is cleared so a
    /// following copy is not misreported.
    func consumeRecentCut(within interval: TimeInterval = 0.6) -> Bool {
        guard Date().timeIntervalSince(lastCutAt) <= interval else { return false }
        lastCutAt = .distantPast
        return true
    }

    func reenable() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: true)
    }
}

private let cutEventCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let detector = Unmanaged<CutDetector>.fromOpaque(userInfo).takeUnretainedValue()

    switch type {
    case .keyDown:
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        let commandOnly = flags.contains(.maskCommand)
            && !flags.contains(.maskShift)
            && !flags.contains(.maskAlternate)
            && !flags.contains(.maskControl)
        // 7 is the X key on ANSI layouts.
        if keyCode == 7, commandOnly, !isRepeat {
            detector.noteCut()
        }
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
        detector.reenable()
    default:
        break
    }

    return Unmanaged.passUnretained(event)
}

// MARK: - Clipboard watcher

/// Polls only `changeCount`, never the pasteboard contents, so no privacy
/// prompt is involved and clipboard data never leaves the pasteboard.
private final class ClipboardWatcher {
    /// Standard nspasteboard.org markers set by snippet expanders and launchers
    /// (Raycast, Alfred, Espanso, TextExpander, etc.) when temporarily swapping
    /// the clipboard. Checked via metadata types only — contents are never read.
    private static let ignoredTypes: Set<NSPasteboard.PasteboardType> = [
        NSPasteboard.PasteboardType("org.nspasteboard.TransientType"),
        NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType")
    ]

    var onChange: (() -> Void)?

    private var lastChangeCount = NSPasteboard.general.changeCount
    private var timer: Timer?

    func start() {
        let timer = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
            self?.poll()
        }
        timer.tolerance = 0.03
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func poll() {
        let pasteboard = NSPasteboard.general
        let count = pasteboard.changeCount
        guard count != lastChangeCount else { return }
        lastChangeCount = count

        // Some apps momentarily clear the pasteboard before writing to it.
        // Only report changes that actually left something behind.
        guard let items = pasteboard.pasteboardItems,
              items.contains(where: { !$0.types.isEmpty }) else { return }

        // Skip transient / auto-generated writes so snippet expanders don't
        // trigger phantom "Copied" flashes.
        if let pbTypes = pasteboard.types, !Self.ignoredTypes.isDisjoint(with: pbTypes) {
            return
        }
        if items.contains(where: { !Self.ignoredTypes.isDisjoint(with: $0.types) }) {
            return
        }

        onChange?()
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let hud = HUDController()
    private let watcher = ClipboardWatcher()
    private let cutDetector = CutDetector()
    private let defaults = UserDefaults.standard
    private var statusItem: NSStatusItem?
    private var cutMenuItem: NSMenuItem?
    private var launchAtLoginMenuItem: NSMenuItem?
    private var activity: NSObjectProtocol?
    private var isPaused = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Keeps timers from being throttled by App Nap while we are a background app.
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "Watching the clipboard for copy events"
        )

        setUpStatusItem()

        if defaults.bool(forKey: "detectCut"), CutDetector.hasAccess, cutDetector.start() {
            syncCutMenu()
        }
        syncLoginMenu()

        watcher.onChange = { [weak self] in self?.handleClipboardChange() }
        watcher.start()

        log.info("CopyPulse started")
        log.info("input monitoring granted: \(CutDetector.hasAccess, privacy: .public), cut detection: \(self.cutDetector.isActive, privacy: .public)")
    }

    func applicationWillTerminate(_ notification: Notification) {
        watcher.stop()
        cutDetector.stop()
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        syncCutMenu()
        syncLoginMenu()
    }

    private func handleClipboardChange() {
        guard !isPaused else { return }
        let point = NSEvent.mouseLocation
        let isCut = cutDetector.consumeRecentCut()
        log.info("clipboard change detected at \(point.x, privacy: .public),\(point.y, privacy: .public) cut=\(isCut, privacy: .public)")
        hud.flash(
            text: isCut ? "Cut" : "Copied",
            symbolName: isCut ? "scissors" : "checkmark.circle.fill",
            near: point
        )
    }

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "CopyPulse")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "CopyPulse — visual feedback when you copy"
        }

        let menu = NSMenu()
        menu.delegate = self

        let toggle = NSMenuItem(title: "Pause feedback", action: #selector(togglePause), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)

        let test = NSMenuItem(title: "Show test feedback", action: #selector(showTest), keyEquivalent: "")
        test.target = self
        menu.addItem(test)

        let cut = NSMenuItem(title: "Enable “Cut” for ⌘X…", action: #selector(toggleCutDetection), keyEquivalent: "")
        cut.target = self
        cut.toolTip = "Needs Input Monitoring. Without it, every clipboard change shows “Copied”."
        menu.addItem(cut)
        cutMenuItem = cut

        let login = NSMenuItem(title: "Start at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        login.target = self
        menu.addItem(login)
        launchAtLoginMenuItem = login

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit CopyPulse", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        item.menu = menu
        statusItem = item
    }

    @objc private func togglePause(_ sender: NSMenuItem) {
        isPaused.toggle()
        sender.title = isPaused ? "Resume feedback" : "Pause feedback"
        statusItem?.button?.appearsDisabled = isPaused
        log.info("feedback \(self.isPaused ? "paused" : "resumed", privacy: .public)")
    }

    @objc private func showTest() {
        hud.flash(text: "Copied", symbolName: "checkmark.circle.fill", near: NSEvent.mouseLocation)
    }

    @objc private func toggleLaunchAtLogin(_ sender: NSMenuItem) {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled:
                try service.unregister()
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
            }
        } catch {
            log.error("failed to update login item: \(error.localizedDescription, privacy: .public)")
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Could not update Start at Login"
            alert.informativeText = """
            Make sure CopyPulse.app is in /Applications or ~/Applications, then try again.

            (\(error.localizedDescription))
            """
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
        syncLoginMenu()
    }

    @objc private func toggleCutDetection(_ sender: NSMenuItem) {
        if cutDetector.isActive {
            cutDetector.stop()
            defaults.set(false, forKey: "detectCut")
            syncCutMenu()
            return
        }

        if !CutDetector.hasAccess {
            // Registers CopyPulse in TCC's Input Monitoring list so it appears
            // immediately when the user opens System Settings.
            _ = CutDetector.requestAccess()
        }

        if CutDetector.hasAccess, cutDetector.start() {
            defaults.set(true, forKey: "detectCut")
            syncCutMenu()
            return
        }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Input Monitoring permission needed"
        alert.informativeText = """
        CopyPulse needs Input Monitoring to see the ⌘X shortcut. Turn it on for \
        CopyPulse in System Settings › Privacy & Security › Input Monitoring, then \
        quit and reopen CopyPulse.

        Until then, every clipboard change is labelled “Copied”.
        """
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Not Now")
        if alert.runModal() == .alertFirstButtonReturn {
            defaults.set(true, forKey: "detectCut")
            openInputMonitoringSettings()
        } else {
            defaults.set(false, forKey: "detectCut")
        }
        syncCutMenu()
    }

    private func openInputMonitoringSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!
        NSWorkspace.shared.open(url)
    }

    private func syncCutMenu() {
        guard let item = cutMenuItem else { return }
        item.state = cutDetector.isActive ? .on : .off
        item.title = cutDetector.isActive ? "Show “Cut” for ⌘X" : "Enable “Cut” for ⌘X…"
    }

    private func syncLoginMenu() {
        guard let item = launchAtLoginMenuItem else { return }
        let status = SMAppService.mainApp.status
        item.state = (status == .enabled) ? .on : .off
        item.title = (status == .requiresApproval) ? "Start at Login (Approve…)" : "Start at Login"
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()
