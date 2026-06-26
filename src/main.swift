import AppKit
import CoreGraphics
import Foundation

struct CodexEvent: Decodable {
    let event: String
    let time: String?
    let matcher: String?
    let tool: String?
    let cwd: String?
    let failed: Bool?
    let toolOutcome: String?

    enum CodingKeys: String, CodingKey {
        case event
        case time
        case matcher
        case tool
        case cwd
        case failed
        case toolOutcome = "tool_outcome"
    }
}

enum PetState: String {
    case idle
    case runningRight = "running-right"
    case runningLeft = "running-left"
    case waving
    case jumping
    case failed
    case waiting
    case running
    case review
}

struct PetStateChange {
    let state: PetState
    let minimumHold: TimeInterval
    let timeout: TimeInterval
}

struct PetOverlayConfig: Decodable {
    let pet: String?
    let petPath: String?
}

final class EventReader {
    private let stateURL: URL
    private var lastSeenIdentity: String?

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        stateURL = home
            .appendingPathComponent("Library")
            .appendingPathComponent("Application Support")
            .appendingPathComponent("CodexPet")
            .appendingPathComponent("state.json")
    }

    func readNewEvent() -> CodexEvent? {
        guard let data = try? Data(contentsOf: stateURL), !data.isEmpty else {
            return nil
        }

        let identity = String(data: data, encoding: .utf8) ?? "\(data.count)"
        guard identity != lastSeenIdentity else {
            return nil
        }
        lastSeenIdentity = identity

        return try? JSONDecoder().decode(CodexEvent.self, from: data)
    }
}

final class TerminalWindowTracker {
    private let terminalBundleIDs: Set<String> = [
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "com.apple.Terminal",
    ]

    private let terminalNames: Set<String> = [
        "iTerm2",
        "Ghostty",
        "Terminal",
    ]

    func frontmostTerminalWindowBounds() -> CGRect? {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return nil
        }

        let bundleID = app.bundleIdentifier ?? ""
        let appName = app.localizedName ?? ""
        guard terminalBundleIDs.contains(bundleID) || terminalNames.contains(appName) else {
            return nil
        }

        let options = CGWindowListOption([.optionOnScreenOnly, .excludeDesktopElements])
        guard let windowInfo = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        for window in windowInfo {
            let ownerPID = window[kCGWindowOwnerPID as String] as? pid_t
            let layer = window[kCGWindowLayer as String] as? Int ?? 0
            let alpha = window[kCGWindowAlpha as String] as? Double ?? 1.0
            guard ownerPID == app.processIdentifier, layer == 0, alpha > 0 else {
                continue
            }
            guard let boundsDict = window[kCGWindowBounds as String] as? [String: CGFloat] else {
                continue
            }
            guard let x = boundsDict["X"],
                  let y = boundsDict["Y"],
                  let width = boundsDict["Width"],
                  let height = boundsDict["Height"],
                  width > 120,
                  height > 80
            else {
                continue
            }

            return convertCGWindowRectToAppKit(CGRect(x: x, y: y, width: width, height: height))
        }

        return nil
    }

    private func convertCGWindowRectToAppKit(_ rect: CGRect) -> CGRect {
        guard let mainFrame = NSScreen.main?.frame else {
            return rect
        }
        return CGRect(
            x: rect.origin.x,
            y: mainFrame.maxY - rect.origin.y - rect.height,
            width: rect.width,
            height: rect.height
        )
    }
}

final class SpriteBank {
    private var framesByName: [String: [NSImage]] = [:]

    init() {
        if !loadConfiguredPet() {
            loadBundledPatchling()
        }
    }

    func frames(for state: PetState) -> [NSImage] {
        switch state {
        case .idle:
            return framesByName["idle"] ?? []
        case .runningRight:
            return framesByName["running-right"] ?? framesByName["running"] ?? framesByName["idle"] ?? []
        case .runningLeft:
            return framesByName["running-left"] ?? framesByName["running-right"] ?? framesByName["running"] ?? framesByName["idle"] ?? []
        case .waving:
            return framesByName["waving"] ?? framesByName["idle"] ?? []
        case .jumping:
            return framesByName["jumping"] ?? framesByName["approval"] ?? framesByName["waving"] ?? framesByName["idle"] ?? []
        case .failed:
            return framesByName["failed"] ?? framesByName["idle"] ?? []
        case .waiting:
            return framesByName["approval"] ?? framesByName["waiting"] ?? framesByName["review"] ?? framesByName["idle"] ?? []
        case .running:
            return framesByName["working"] ?? framesByName["running"] ?? framesByName["review"] ?? framesByName["idle"] ?? []
        case .review:
            return framesByName["review"] ?? framesByName["working"] ?? framesByName["running"] ?? framesByName["idle"] ?? []
        }
    }

    private func loadStrip(named name: String, columns: Int) -> [NSImage] {
        guard columns > 0,
              let url = Bundle.main.url(forResource: name, withExtension: "png"),
              let image = NSImage(contentsOf: url),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else {
            return []
        }

        let frameWidth = cgImage.width / columns
        let frameHeight = cgImage.height
        guard frameWidth > 0, frameHeight > 0 else {
            return []
        }

        return (0..<columns).compactMap { column in
            let crop = CGRect(x: column * frameWidth, y: 0, width: frameWidth, height: frameHeight)
            guard let cropped = cgImage.cropping(to: crop),
                  let transparent = chromaKeyedImage(from: cropped)
            else {
                return nil
            }
            return NSImage(cgImage: transparent, size: NSSize(width: frameWidth, height: frameHeight))
        }
    }

    private func loadConfiguredPet() -> Bool {
        let configURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library")
            .appendingPathComponent("Application Support")
            .appendingPathComponent("CodexPet")
            .appendingPathComponent("config.json")

        guard let data = try? Data(contentsOf: configURL),
              let config = try? JSONDecoder().decode(PetOverlayConfig.self, from: data)
        else {
            return false
        }

        if let petPath = config.petPath, loadPetAtlas(at: URL(fileURLWithPath: petPath)) {
            return true
        }

        if config.pet == "patchling" {
            loadBundledPatchling()
            return true
        }

        return false
    }

    private func loadBundledPatchling() {
        framesByName["idle"] = loadStrip(named: "idle", columns: 6)
        framesByName["waving"] = loadStrip(named: "waving", columns: 6)
        framesByName["running-right"] = loadStrip(named: "running-right", columns: 6)
        framesByName["running-left"] = loadStrip(named: "running-left", columns: 6)
        framesByName["running"] = framesByName["running-right"]
        framesByName["working"] = framesByName["running"]
        framesByName["success"] = framesByName["working"] ?? framesByName["waving"] ?? framesByName["idle"]
    }

    private func loadPetAtlas(at directoryURL: URL) -> Bool {
        let atlasURL = directoryURL.appendingPathComponent("spritesheet.webp")
        guard let image = NSImage(contentsOf: atlasURL),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else {
            return false
        }

        let columns = 8
        let rows = 9
        guard cgImage.width >= columns, cgImage.height >= rows else {
            return false
        }

        framesByName["idle"] = loadAtlasRow(cgImage: cgImage, row: 0, columns: columns, rows: rows, usedColumns: 8)
        framesByName["running-right"] = loadAtlasRow(cgImage: cgImage, row: 1, columns: columns, rows: rows, usedColumns: 8)
        framesByName["running-left"] = loadAtlasRow(cgImage: cgImage, row: 2, columns: columns, rows: rows, usedColumns: 8)
        framesByName["waving"] = loadAtlasRow(cgImage: cgImage, row: 3, columns: columns, rows: rows, usedColumns: 8)
        framesByName["jumping"] = loadAtlasRow(cgImage: cgImage, row: 4, columns: columns, rows: rows, usedColumns: 8)
        framesByName["failed"] = loadAtlasRow(cgImage: cgImage, row: 5, columns: columns, rows: rows, usedColumns: 8)
        framesByName["approval"] = loadAtlasRow(cgImage: cgImage, row: 6, columns: columns, rows: rows, usedColumns: 8)
        framesByName["waiting"] = framesByName["approval"]
        framesByName["working"] = loadAtlasRow(cgImage: cgImage, row: 7, columns: columns, rows: rows, usedColumns: 8)
        framesByName["running"] = framesByName["working"]
        framesByName["review"] = loadAtlasRow(cgImage: cgImage, row: 8, columns: columns, rows: rows, usedColumns: 8)
        framesByName["success"] = framesByName["review"] ?? framesByName["working"] ?? framesByName["idle"]

        return !(framesByName["idle"] ?? []).isEmpty
    }

    private func loadAtlasRow(cgImage: CGImage, row: Int, columns: Int, rows: Int, usedColumns: Int) -> [NSImage] {
        let frameWidth = cgImage.width / columns
        let frameHeight = cgImage.height / rows
        let frameCount = min(max(usedColumns, 0), columns)
        guard frameWidth > 0, frameHeight > 0, frameCount > 0 else {
            return []
        }

        return (0..<frameCount).compactMap { column in
            let crop = CGRect(
                x: column * frameWidth,
                y: row * frameHeight,
                width: frameWidth,
                height: frameHeight
            )
            guard let cropped = cgImage.cropping(to: crop) else {
                return nil
            }
            guard !isFullyTransparent(cropped) else {
                return nil
            }
            return NSImage(cgImage: cropped, size: NSSize(width: frameWidth, height: frameHeight))
        }
    }

    private func isFullyTransparent(_ cgImage: CGImage) -> Bool {
        let width = cgImage.width
        let height = cgImage.height
        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        var data = Data(repeating: 0, count: height * bytesPerRow)

        data.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else {
                return
            }
            let context = CGContext(
                data: baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
            context?.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        }

        return data.withUnsafeBytes { rawBuffer in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            for offset in stride(from: 3, to: bytes.count, by: bytesPerPixel) {
                if bytes[offset] != 0 {
                    return false
                }
            }
            return true
        }
    }

    private func chromaKeyedImage(from cgImage: CGImage) -> CGImage? {
        let width = cgImage.width
        let height = cgImage.height
        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        var data = Data(repeating: 0, count: height * bytesPerRow)

        data.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else {
                return
            }
            let context = CGContext(
                data: baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
            context?.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            for offset in stride(from: 0, to: bytes.count, by: bytesPerPixel) {
                let red = bytes[offset]
                let green = bytes[offset + 1]
                let blue = bytes[offset + 2]
                if red > 210 && green < 80 && blue > 210 {
                    bytes[offset + 3] = 0
                }
            }
        }

        guard let provider = CGDataProvider(data: data as CFData) else {
            return nil
        }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: bytesPerPixel * 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}

final class PetView: NSView {
    private let spriteBank = SpriteBank()
    private var frameIndex = 0
    private var dragStartLocation: NSPoint = .zero
    private var lastDragScreenX: CGFloat = 0
    private var preDragState: PetState = .idle

    var isDragging = false
    var onDragMoved: (() -> Void)?

    var state: PetState = .idle {
        didSet {
            if state != oldValue {
                frameIndex = 0
                needsDisplay = true
            }
        }
    }

    override var isFlipped: Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        dragStartLocation = event.locationInWindow
        lastDragScreenX = NSEvent.mouseLocation.x
        isDragging = true
        preDragState = state
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window = window else { return }
        let screenLoc = NSEvent.mouseLocation
        let newOrigin = NSPoint(
            x: screenLoc.x - dragStartLocation.x,
            y: screenLoc.y - dragStartLocation.y
        )
        window.setFrameOrigin(newOrigin)

        let dx = screenLoc.x - lastDragScreenX
        if abs(dx) > 1 {
            state = dx > 0 ? .runningRight : .runningLeft
        }
        lastDragScreenX = screenLoc.x
        onDragMoved?()
    }

    override func mouseUp(with event: NSEvent) {
        isDragging = false
        state = preDragState
    }

    func advanceFrame() {
        let frameCount = max(spriteBank.frames(for: state).count, 1)
        frameIndex = (frameIndex + 1) % frameCount
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill()

        let frames = spriteBank.frames(for: state)
        guard !frames.isEmpty else {
            drawFallback()
            return
        }

        let image = frames[min(frameIndex, frames.count - 1)]
        let target = aspectFit(imageSize: image.size, in: bounds.insetBy(dx: 8, dy: 8))
        image.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
    }

    private func aspectFit(imageSize: NSSize, in rect: NSRect) -> NSRect {
        guard imageSize.width > 0, imageSize.height > 0 else {
            return rect
        }
        let scale = min(rect.width / imageSize.width, rect.height / imageSize.height)
        let width = imageSize.width * scale
        let height = imageSize.height * scale
        return NSRect(
            x: rect.midX - width / 2,
            y: rect.midY - height / 2,
            width: width,
            height: height
        )
    }

    private func drawFallback() {
        let body = bounds.insetBy(dx: 24, dy: 24)
        NSColor(calibratedRed: 0.06, green: 0.55, blue: 0.62, alpha: 0.94).setFill()
        NSBezierPath(roundedRect: body, xRadius: 34, yRadius: 34).fill()

        NSColor.white.withAlphaComponent(0.94).setFill()
        NSBezierPath(ovalIn: NSRect(x: body.midX - 28, y: body.midY - 14, width: 12, height: 12)).fill()
        NSBezierPath(ovalIn: NSRect(x: body.midX + 16, y: body.midY - 14, width: 12, height: 12)).fill()

        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(ovalIn: NSRect(x: body.midX - 24, y: body.midY - 10, width: 6, height: 6)).fill()
        NSBezierPath(ovalIn: NSRect(x: body.midX + 20, y: body.midY - 10, width: 6, height: 6)).fill()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let overlaySize = NSSize(width: 160, height: 160)

    private let eventReader = EventReader()
    private let windowTracker = TerminalWindowTracker()
    private let petView = PetView(frame: NSRect(origin: .zero, size: overlaySize))
    private var panel: NSPanel?
    private var timer: Timer?
    private var stateHoldUntil = Date.distantPast
    private var stateExpiresAt = Date.distantPast
    private var pendingStateChange: PetStateChange?
    private var turnIsActive = false
    private var lastTerminalBounds: CGRect?
    private var lastTerminalSeenAt = Date.distantPast
    private var userOverridePosition = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        petView.onDragMoved = { [weak self] in
            self?.userOverridePosition = true
        }
        createOverlayWindow()
        timer = Timer.scheduledTimer(
            timeInterval: 0.16,
            target: self,
            selector: #selector(tick),
            userInfo: nil,
            repeats: true
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
    }

    private func createOverlayWindow() {
        let frame = NSRect(origin: NSPoint(x: 200, y: 200), size: Self.overlaySize)
        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.contentView = petView
        self.panel = panel
    }

    @objc private func tick() {
        if !petView.isDragging {
            if let event = eventReader.readNewEvent() {
                handle(event: event)
            } else if let pendingStateChange, Date() >= stateHoldUntil {
                apply(stateChange: pendingStateChange)
                self.pendingStateChange = nil
            } else if Date() >= stateExpiresAt {
                apply(stateChange: PetStateChange(state: .idle, minimumHold: 0, timeout: 8))
            }
        }

        petView.advanceFrame()
        updateWindowPosition()
    }

    private func handle(event: CodexEvent) {
        let stateChange = stateChange(for: event)
        if petView.state == .running,
           stateChange.state != .failed,
           stateChange.state != .waiting,
           Date() < stateHoldUntil
        {
            pendingStateChange = stateChange
            return
        }

        apply(stateChange: stateChange)
    }

    private func apply(stateChange: PetStateChange) {
        let now = Date()
        petView.state = stateChange.state
        stateHoldUntil = now.addingTimeInterval(stateChange.minimumHold)
        stateExpiresAt = now.addingTimeInterval(stateChange.timeout)
    }

    private func stateChange(for event: CodexEvent) -> PetStateChange {
        let state: PetState
        switch event.event {
        case "SessionStart":
            state = .jumping
        case "UserPromptSubmit":
            turnIsActive = true
            state = .running
        case "PreToolUse", "SubagentStart", "PreCompact":
            turnIsActive = true
            state = .running
        case "PermissionRequest":
            turnIsActive = true
            state = .waiting
        case "PostToolUse":
            if event.failed == true || event.toolOutcome == "failed" {
                state = .failed
            } else {
                state = turnIsActive ? .running : .waving
            }
        case "SubagentStop", "PostCompact":
            state = turnIsActive ? .running : .waving
        case "Stop":
            turnIsActive = false
            state = .review
        default:
            turnIsActive = true
            state = .running
        }

        return PetStateChange(
            state: state,
            minimumHold: minimumHold(for: state),
            timeout: timeout(for: state)
        )
    }

    private func minimumHold(for state: PetState) -> TimeInterval {
        switch state {
        case .running:
            return 1.25
        default:
            return 0
        }
    }

    private func timeout(for state: PetState) -> TimeInterval {
        switch state {
        case .idle:
            return 8
        case .failed:
            return 5
        case .waiting:
            return 45
        case .running:
            return 60
        case .jumping, .waving:
            return 2.5
        case .review:
            return 20
        case .runningRight, .runningLeft:
            return 3
        }
    }

    private func updateWindowPosition() {
        guard let panel else {
            return
        }

        if petView.isDragging {
            return
        }

        let now = Date()
        if let currentTerminalBounds = windowTracker.frontmostTerminalWindowBounds() {
            if let old = lastTerminalBounds, old.integral != currentTerminalBounds.integral {
                userOverridePosition = false
            }
            lastTerminalBounds = currentTerminalBounds
            lastTerminalSeenAt = now
        }

        guard let terminalBounds = lastTerminalBounds,
              now.timeIntervalSince(lastTerminalSeenAt) < 1.5
        else {
            if panel.isVisible {
                panel.orderOut(nil)
            }
            return
        }

        if !panel.isVisible {
            panel.orderFrontRegardless()
        }

        if userOverridePosition {
            return
        }

        let size = panel.frame.size
        let x = min(max(terminalBounds.maxX - size.width - 20, terminalBounds.minX + 8), terminalBounds.maxX - size.width)
        let y = min(max(terminalBounds.minY + 24, terminalBounds.minY + 8), terminalBounds.maxY - size.height)
        let nextFrame = NSRect(x: x, y: y, width: size.width, height: size.height)
        if panel.frame.integral != nextFrame.integral {
            panel.setFrame(nextFrame, display: true)
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
