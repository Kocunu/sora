// Copyright 2026 Citra Emulator Project / Azahar Emulator Project
// Licensed under GPLv2 or any later version
// Refer to the misc/licenses/gplv2.txt file included.

import AppKit
import GameController
import QuartzCore
import SwiftUI

enum SpeedBinding {
    static let toggleKey = "sora.input.speedToggle"
    static let holdKey = "sora.input.speedHold"

    // macOS virtual key codes. None overlap the default 3DS bindings.
    static let choices: [(code: Int, name: String)] = [
        (48, "Tab"), (49, "Space"), (8, "C"), (9, "V"), (11, "B"), (45, "N"),
        (46, "M"), (15, "R"), (17, "T"), (32, "U"), (31, "O"), (35, "P"),
        (2, "D"), (3, "F"), (5, "G"), (4, "H"),
        (20, "3"), (21, "4"), (23, "5"), (22, "6"), (26, "7"), (28, "8"),
        (25, "9"), (29, "0"), (122, "F1"), (120, "F2"), (99, "F3"), (118, "F4"),
        (96, "F5"), (97, "F6"), (98, "F7"), (100, "F8"), (101, "F9"), (109, "F10"),
        (103, "F11"), (111, "F12")
    ]

    static func codes(_ defaults: UserDefaults = .standard) -> (toggle: Int, hold: Int) {
        let toggle = defaults.object(forKey: toggleKey) as? Int ?? 48
        let hold = defaults.object(forKey: holdKey) as? Int ?? 49
        guard toggle != hold, choices.contains(where: { $0.code == toggle }),
              choices.contains(where: { $0.code == hold }) else { return (48, 49) }
        return (toggle, hold)
    }
}

struct SpeedKeys {
    private var toggled = false
    private var heldCode: UInt16?
    private var controllerHeld = false
    var unlimited: Bool { toggled || heldCode != nil || controllerHeld }

    mutating func setControllerHeld(_ held: Bool) -> Bool {
        let old = unlimited
        controllerHeld = held
        return old != unlimited
    }

    mutating func toggle() { toggled.toggle() }

    mutating func press(_ code: UInt16, repeating: Bool, defaults: UserDefaults = .standard) -> Bool {
        let mapping = SpeedBinding.codes(defaults)
        switch Int(code) {
        case mapping.toggle: if !repeating { toggle() }
        case mapping.hold: if !repeating { heldCode = code }
        default: return false
        }
        return true
    }

    // Always release the physical key that started the hold, even after remapping.
    mutating func release(_ code: UInt16? = nil) -> Bool {
        guard let heldCode, code == nil || code == heldCode else { return false }
        self.heldCode = nil
        return true
    }
}

/// AppKit host view backed by a flipped `CAMetalLayer` for Metal rendering, keyboard forwarding,
/// mouse-activity HUD wakeups, and 3DS touchscreen input.
@MainActor
final class FujiMetalNSView: NSView {
    var onReadyForLayer: ((FujiMetalNSView, CAMetalLayer, UInt32, UInt32, Float) -> Void)?
    var onMouseActivity: (() -> Void)?

    private var speed = SpeedKeys()
    weak var session: GameSessionStore?
    private var keysDown = Set<UInt16>()
    private var touching = false
    private var polling: Timer?
    private var edgeReady = false
    private var previousSticks: [ObjectIdentifier: Int] = [:]
    private var pollCount = 0
    private var connectedName: String?
    private var trackingMenu = false

    private var hasInputFocus: Bool {
        guard let window else { return false }
        return !trackingMenu && window.isKeyWindow && window.firstResponder === self
            && window.attachedSheet == nil && NSApp.isActive
    }

    private func releaseInputs() {
        FujiCoreController.shared().setGuestInputEnabled(false)
        releaseSpace()
        let core = FujiCoreController.shared()
        for code in keysDown { core.keyUp(withKeyCode: code) }
        keysDown.removeAll()
        if touching { core.touchEnded() }
        touching = false
        previousSticks.removeAll()
    }

    @objc private func menuTracking(_ note: Notification) {
        trackingMenu = note.name == NSMenu.didBeginTrackingNotification
        if trackingMenu { releaseInputs() }
    }

    // Controller holds are independent of Space and the persistent speed toggle.
    private func controllerHold(_ held: Bool) {
        if speed.setControllerHeld(held) {
            FujiCoreController.shared().updateSpeedOverride(speed.unlimited)
        }
    }
    private func pollControllers() {
        let core = FujiCoreController.shared()
        core.setGuestInputEnabled(hasInputFocus)
        guard hasInputFocus, core.isRunning(), core.preferGamepadInput else {
            edgeReady = false
            controllerHold(false)
            previousSticks.removeAll()
            return
        }
        pollCount += 1
        if pollCount >= 30 {
            pollCount = 0
            let name = core.connectedGamepadName()
            if name != connectedName {
                connectedName = name
                core.reloadControlBindings()
            }
        }
        let left = StickAction.saved("L3")
        let right = StickAction.saved("R3")
        let backLeft = StickAction.saved("edgeLeft", fallback: .speedHold)
        let backRight = StickAction.saved("edgeRight", fallback: .speed)
        let paused = core.isPaused()
        var held = false
        var action = StickAction.off
        func sample(_ mask: Int, _ binding: StickAction, _ down: Int, _ pressed: Int) {
            if binding == .speedHold {
                held = held || (down & mask != 0 && !paused)
            } else if pressed & mask != 0 && action == .off && (!paused || binding == .pause) {
                action = binding
            }
        }
        let edge = SoraReadEdgePaddles(true)
        // Discard pending taps from sheets, inactive windows or a previous game.
        let taps = edgeReady ? (edge >> 2) & 3 : 0
        edgeReady = edge & 256 != 0
        sample(1, backLeft, edge, taps)
        sample(2, backRight, edge, taps)
        var states: [ObjectIdentifier: Int] = [:]
        if left != .off || right != .off {
            for controller in GCController.controllers() {
                guard let pad = controller.extendedGamepad else { continue }
                let id = ObjectIdentifier(controller)
                let bits = (pad.leftThumbstickButton?.isPressed == true ? 1 : 0)
                         | (pad.rightThumbstickButton?.isPressed == true ? 2 : 0)
                states[id] = bits
                let pressed = bits & ~(previousSticks[id] ?? bits)
                sample(1, left, bits, pressed)
                sample(2, right, bits, pressed)
            }
        }
        previousSticks = states
        controllerHold(held)
        perform(action)
    }

    func toggleFastForward() { perform(.speed) }

    private func perform(_ action: StickAction) {
        switch action {
        case .off, .speedHold: break
        case .pause: session?.togglePause()
        case .speed:
            speed.toggle()
            FujiCoreController.shared().updateSpeedOverride(speed.unlimited)
        case .screenshot: session?.captureScreenshot()
        case .fullscreen: window?.toggleFullScreen(nil)
        case .swap: NotificationCenter.default.post(name: Notification.Name("SoraSwap"), object: nil)
        case .save: NotificationCenter.default.post(name: Notification.Name("SoraQuickSave"), object: nil)
        case .load: NotificationCenter.default.post(name: Notification.Name("SoraQuickLoad"), object: nil)
        }
    }

    func resetSpeed() {
        let active = speed.unlimited
        speed = SpeedKeys()
        if active { FujiCoreController.shared().updateSpeedOverride(false) }
    }

    func releaseSpace() {
        edgeReady = false
        controllerHold(false)
        if speed.release() {
            FujiCoreController.shared().updateSpeedOverride(speed.unlimited)
        }
    }

    override func resignFirstResponder() -> Bool {
        releaseInputs()
        return super.resignFirstResponder()
    }

    @objc private func windowLostFocus(_ notification: Notification) {
        if notification.object as? NSWindow === window { releaseInputs() }
    }

    private var trackingArea: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        NotificationCenter.default.addObserver(self, selector: #selector(windowLostFocus(_:)),
            name: NSWindow.didResignKeyNotification, object: nil)
        for name in [NSMenu.didBeginTrackingNotification, NSMenu.didEndTrackingNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(menuTracking(_:)), name: name, object: nil)
        }
        wantsLayer = true
        layer = makeBackingLayer()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func makeBackingLayer() -> CALayer {
        let metalLayer = CAMetalLayer()
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        metalLayer.backgroundColor = NSColor.black.cgColor
        metalLayer.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        return metalLayer
    }

    var metalLayer: CAMetalLayer? {
        layer as? CAMetalLayer
    }

    func currentPixelMetrics() -> (width: UInt32, height: UInt32, scale: Float) {
        let backingScale = max(
            window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0,
            1.0
        )
        let pixelW = max(UInt32((bounds.width * backingScale).rounded()), 1)
        let pixelH = max(UInt32((bounds.height * backingScale).rounded()), 1)
        return (pixelW, pixelH, Float(backingScale))
    }

    private func syncLayerGeometry() {
        let metrics = currentPixelMetrics()
        if let metalLayer {
            metalLayer.contentsScale = CGFloat(metrics.scale)
            metalLayer.drawableSize = CGSize(width: CGFloat(metrics.width), height: CGFloat(metrics.height))
        }
        FujiCoreController.shared().updateDrawableSize(
            withPixelWidth: metrics.width,
            pixelHeight: metrics.height,
            backingScale: metrics.scale
        )
    }

    private func notifyReadyIfPossible() {
        guard window != nil, let metalLayer, bounds.width >= 2, bounds.height >= 2 else {
            return
        }
        let metrics = currentPixelMetrics()
        onReadyForLayer?(self, metalLayer, metrics.width, metrics.height, metrics.scale)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        polling?.invalidate()
        polling = nil
        if newWindow !== window {
            releaseInputs()
            resetSpeed()
        }
        if newWindow == nil && window != nil {
            FujiCoreController.shared().detachSurface()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        connectedName = FujiCoreController.shared().connectedGamepadName()
        polling = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollControllers() }
        }
        syncLayerGeometry()
        notifyReadyIfPossible()
        DispatchQueue.main.async { [weak self] in
            guard let self, let currentWindow = self.window, currentWindow.attachedSheet == nil else {
                return
            }
            currentWindow.makeFirstResponder(self)
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        syncLayerGeometry()
        notifyReadyIfPossible()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        syncLayerGeometry()
        notifyReadyIfPossible()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.activeInKeyWindow, .mouseMoved, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        onMouseActivity?()
    }

    private func handleSpeedKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, hasInputFocus, !keysDown.contains(event.keyCode),
              event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        else { return false }
        let core = FujiCoreController.shared()
        guard core.isRunning(), !core.isPaused(),
              speed.press(event.keyCode, repeating: event.isARepeat) else { return false }
        core.updateSpeedOverride(speed.unlimited)
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Allow menu bar Command shortcuts (`Cmd+O`, `Cmd+P`, `Cmd+.`, `Cmd+Q`, `Cmd+,`) to dispatch normally.
        if event.modifierFlags.contains(.command) {
            return super.performKeyEquivalent(with: event)
        }
        // Consume Tab before keyboard focus traversal.
        return handleSpeedKey(event)
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            super.keyDown(with: event)
            return
        }
        if handleSpeedKey(event) { return }
        // Modified shortcuts and paused input must never fall through to guest keys.
        let mapping = SpeedBinding.codes()
        if event.keyCode == mapping.toggle || event.keyCode == mapping.hold {
            super.keyDown(with: event)
            return
        }
        if hasInputFocus, !event.isARepeat, keysDown.insert(event.keyCode).inserted {
            FujiCoreController.shared().keyDown(withKeyCode: event.keyCode)
        }
    }

    override func keyUp(with event: NSEvent) {
        if speed.release(event.keyCode) {
            FujiCoreController.shared().updateSpeedOverride(speed.unlimited)
            return
        }
        if keysDown.remove(event.keyCode) != nil {
            FujiCoreController.shared().keyUp(withKeyCode: event.keyCode)
        }
    }

    override func flagsChanged(with event: NSEvent) {
        guard hasInputFocus else { return }
        if event.modifierFlags.contains(.command) {
            releaseInputs()
            return
        }
        let code: UInt16
        let flag: NSEvent.ModifierFlags
        switch event.keyCode {
        case 0x38, 0x3C: code = 0x38; flag = .shift
        case 0x3A, 0x3D: code = event.keyCode; flag = .option
        case 0x3B, 0x3E: code = event.keyCode; flag = .control
        default: return
        }
        if event.modifierFlags.contains(flag), !keysDown.contains(code) {
            keysDown.insert(code)
            FujiCoreController.shared().keyDown(withKeyCode: code)
        } else if keysDown.remove(code) != nil {
            FujiCoreController.shared().keyUp(withKeyCode: code)
        }
    }

    private func framebufferPixelPoint(for event: NSEvent) -> (x: UInt32, y: UInt32) {
        let localPoint = convert(event.locationInWindow, from: nil)
        let metrics = currentPixelMetrics()
        let clampedX = min(max(localPoint.x, 0), bounds.width)
        let clampedY = min(max(localPoint.y, 0), bounds.height)
        let px = UInt32((clampedX * CGFloat(metrics.scale)).rounded(.down))
        let py = UInt32((clampedY * CGFloat(metrics.scale)).rounded(.down))
        return (min(px, max(metrics.width, 1) - 1), min(py, max(metrics.height, 1) - 1))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard hasInputFocus else { return }
        touching = true
        let pt = framebufferPixelPoint(for: event)
        FujiCoreController.shared().touchBegan(atPixelX: pt.x, pixelY: pt.y)
    }

    override func mouseDragged(with event: NSEvent) {
        guard touching, hasInputFocus else { return }
        let pt = framebufferPixelPoint(for: event)
        FujiCoreController.shared().touchMoved(atPixelX: pt.x, pixelY: pt.y)
    }

    override func mouseUp(with event: NSEvent) {
        guard touching else { return }
        touching = false
        FujiCoreController.shared().touchEnded()
    }
}

struct MetalGameRepresentable: NSViewRepresentable {
    let game: FujiGameMetadata
    @ObservedObject var gameSession: GameSessionStore

    func makeNSView(context: Context) -> FujiMetalNSView {
        let view = FujiMetalNSView(frame: .zero)
        gameSession.registerMetalHostView(view)
        bindCallbacks(on: view)
        return view
    }

    func updateNSView(_ nsView: FujiMetalNSView, context: Context) {
        gameSession.registerMetalHostView(nsView)
        bindCallbacks(on: nsView)
    }

    private func bindCallbacks(on view: FujiMetalNSView) {
        view.session = gameSession
        view.onReadyForLayer = { hostView, metalLayer, width, height, scale in
            gameSession.startEngineIfNeeded(
                for: game,
                metalLayer: metalLayer,
                pixelWidth: width,
                pixelHeight: height,
                backingScale: scale,
                hostView: hostView
            )
        }
        view.onMouseActivity = {
            gameSession.notifyMouseActivity()
        }
    }
}
