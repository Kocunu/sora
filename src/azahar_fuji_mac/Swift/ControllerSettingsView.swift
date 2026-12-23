// Copyright 2026 Citra Emulator Project / Azahar Emulator Project
// Licensed under GPLv2 or any later version
// Refer to the misc/licenses/gplv2.txt file included.

import AppKit
import Combine
import SwiftUI

@MainActor
private final class ControlCaptureCoordinator: ObservableObject {
    @Published var capturingControlID: String?
    @Published var pulseOn: Bool = false

    struct Conflict: Identifiable {
        let target: FujiControlBinding
        let occupied: FujiControlBinding
        var id: String { target.controlID }
    }

    @Published var conflict: Conflict?
    @Published var speedReserved = false

    private func assign(_ raw: UInt16, to id: String) {
        guard let store = settingsStore,
              let target = store.controlBindings.first(where: { $0.controlID == id }) else {
            stopCapture()
            return
        }
        // Mirror TranslateMacKeyCode in the native bridge.
        let code: UInt16 = raw == 0x3c ? 0x38 : raw == 0x4c ? 0x24 : raw
        stopCapture()
        if code == target.macKeyCode { return }
        if let occupied = store.controlBindings.first(where: { $0.macKeyCode == code }) {
            conflict = Conflict(target: target, occupied: occupied)
        } else {
            store.setKeyboardKeyCode(code, forControlID: id)
        }
    }

    private var keyMonitor: Any?
    private var gamepadPollTimer: Timer?
    private var pulseTimer: Timer?
    private weak var settingsStore: SettingsStore?

    func startCapture(for controlID: String, settingsStore: SettingsStore) {
        stopCapture()

        speedReserved = false
        self.settingsStore = settingsStore
        self.capturingControlID = controlID
        self.pulseOn = true

        settingsStore.beginGamepadCapture()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            let eventType = event.type
            let keyCode = event.keyCode
            let modifierFlags = event.modifierFlags
            let consumed = MainActor.assumeIsolated {
                guard let self else { return false }
                return self.handleKeyEvent(type: eventType, keyCode: keyCode, modifierFlags: modifierFlags)
            }
            return consumed ? nil : event
        }

        gamepadPollTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      let activeID = self.capturingControlID,
                      let store = self.settingsStore else {
                    return
                }
                if store.pollGamepadCapture(forControlID: activeID) {
                    self.stopCapture()
                }
            }
        }

        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        pulseTimer = Timer.scheduledTimer(withTimeInterval: 0.55, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.capturingControlID != nil else { return }
                withAnimation(.easeInOut(duration: 0.45)) {
                    self.pulseOn.toggle()
                }
            }
        }
    }

    func stopCapture() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        gamepadPollTimer?.invalidate()
        gamepadPollTimer = nil
        pulseTimer?.invalidate()
        pulseTimer = nil
        settingsStore?.cancelGamepadCapture()
        speedReserved = false
        capturingControlID = nil
        pulseOn = false
    }

    private func handleKeyEvent(
        type: NSEvent.EventType,
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags
    ) -> Bool {
        guard let activeID = capturingControlID else {
            return false
        }

        if type == .keyDown {
            if modifierFlags.contains(.command) {
                stopCapture()
                return false
            }
            let speed = SpeedBinding.codes()
            if keyCode == speed.toggle || keyCode == speed.hold {
                speedReserved = true
                return true
            }
            if keyCode == 0x35 { // Escape cancels
                stopCapture()
                return true
            }
            assign(keyCode, to: activeID)
            return true
        }

        if type == .flagsChanged {
            let isPressedModifier =
                ((keyCode == 0x38 || keyCode == 0x3C) && modifierFlags.contains(.shift)) ||
                ((keyCode == 0x3A || keyCode == 0x3D) && modifierFlags.contains(.option)) ||
                ((keyCode == 0x3B || keyCode == 0x3E) && modifierFlags.contains(.control))

            if isPressedModifier {
                assign(keyCode, to: activeID)
                return true
            }
        }

        return false
    }
}

private enum ControlGroupKind: CaseIterable, Identifiable, Hashable {
    case face
    case shoulder
    case circlePad
    case dpad
    case system

    var id: Self { self }

    @MainActor
    func title(using l10n: LocalizationStore) -> String {
        switch self {
        case .face: return l10n.strings.controllerGroupFace
        case .shoulder: return l10n.strings.controllerGroupShoulder
        case .circlePad: return l10n.strings.controllerGroupCirclePad
        case .dpad: return l10n.strings.controllerGroupDPad
        case .system: return l10n.strings.controllerGroupSystem
        }
    }

    var controlIDs: [String] {
        switch self {
        case .face:
            return ["button_a", "button_b", "button_x", "button_y"]
        case .shoulder:
            return ["button_l", "button_r", "button_zl", "button_zr"]
        case .circlePad:
            return ["circle_up", "circle_down", "circle_left", "circle_right"]
        case .dpad:
            return ["button_up", "button_down", "button_left", "button_right"]
        case .system:
            return ["button_start", "button_select", "button_home"]
        }
    }
}

private enum ControlVisualMeta {
    static func accentColor(for controlID: String) -> Color {
        .accentColor
    }

    static func shortLabel(for controlID: String) -> String {
        switch controlID {
        case "button_a": return "A"
        case "button_b": return "B"
        case "button_x": return "X"
        case "button_y": return "Y"
        case "button_l": return "L"
        case "button_r": return "R"
        case "button_zl": return "ZL"
        case "button_zr": return "ZR"
        case "button_start": return "START"
        case "button_select": return "SEL"
        case "button_home": return "HOME"
        default: return ""
        }
    }

    static func symbolName(for controlID: String) -> String? {
        switch controlID {
        case "circle_up", "button_up": return "arrow.up"
        case "circle_down", "button_down": return "arrow.down"
        case "circle_left", "button_left": return "arrow.left"
        case "circle_right", "button_right": return "arrow.right"
        case "button_home": return "house.fill"
        default: return nil
        }
    }
}

private struct ThreeDSDiagramView: View {
    let bindingsByID: [String: FujiControlBinding]
    let highlightedControlID: String?
    let capturingControlID: String?
    let preferGamepad: Bool
    let hasConnectedGamepad: Bool
    let onSelectControl: (String) -> Void
    @ObservedObject private var l10n = LocalizationStore.shared

    private var activeBinding: FujiControlBinding? {
        guard let highlightedControlID else { return nil }
        return bindingsByID[highlightedControlID]
    }

    private func isActive(_ id: String) -> Bool {
        highlightedControlID == id
    }

    var body: some View {
        VStack(spacing: 0) {
            // Shoulder triggers + Top Screen Shell
            VStack(spacing: -2) {
                // Shoulder buttons sitting clearly above Top Shell with 2 pt bottom overlap
                HStack(spacing: 0) {
                    HStack(spacing: 6) {
                        shoulderButton(id: "button_zl", label: "ZL", width: 30)
                        shoulderButton(id: "button_l", label: "L", width: 38)
                    }
                    Spacer()
                    HStack(spacing: 6) {
                        shoulderButton(id: "button_r", label: "R", width: 38)
                        shoulderButton(id: "button_zr", label: "ZR", width: 30)
                    }
                }
                .frame(width: 256)
                .zIndex(0)

                // Top Shell
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(white: 0.20), Color(white: 0.14)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 248, height: 74)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(.white.opacity(0.12), lineWidth: 0.8)
                    )
                    .overlay {
                        // Top LCD
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.05, green: 0.07, blue: 0.12), Color(red: 0.08, green: 0.11, blue: 0.18)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 154, height: 58)
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(.white.opacity(0.12), lineWidth: 0.6)
                            )
                            .overlay {
                                topScreenStatusOverlay
                            }
                    }
                    .zIndex(1)
            }
            .padding(.top, 2)

            // Hinge
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(white: 0.25), Color(white: 0.13)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 258, height: 7)
                .overlay(
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .strokeBorder(.white.opacity(0.10), lineWidth: 0.5)
                )

            // Bottom Shell
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(white: 0.18), Color(white: 0.12)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 256, height: 92)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(.white.opacity(0.12), lineWidth: 0.8)
                )
                .overlay {
                    HStack(spacing: 6) {
                        // Left Controls: Circle Pad + D-Pad
                        VStack(spacing: 7) {
                            circlePadView
                            dPadView
                        }
                        .frame(width: 48)

                        // Center: Touch Screen + Select / Home / Start
                        VStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color(red: 0.06, green: 0.08, blue: 0.12))
                                .frame(width: 106, height: 58)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .strokeBorder(.white.opacity(0.10), lineWidth: 0.6)
                                )
                                .overlay {
                                    Text("TOUCH")
                                        .font(.system(size: 8, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.white.opacity(0.18))
                                }

                            HStack(spacing: 4) {
                                systemPill(id: "button_select", label: "SELECT")
                                systemPill(id: "button_home", label: "HOME")
                                systemPill(id: "button_start", label: "START")
                            }
                        }
                        .frame(maxWidth: .infinity)

                        // Right Controls: A / B / X / Y diamond
                        faceButtonsView
                            .frame(width: 48)
                    }
                    .padding(.horizontal, 8)
                }
        }
        .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
    }

    @ViewBuilder
    private var topScreenStatusOverlay: some View {
        if let active = activeBinding {
            let isCapturing = capturingControlID == active.controlID
            let accent = ControlVisualMeta.accentColor(for: active.controlID)
            VStack(spacing: 4) {
                Text(l10n.controlDisplayName(for: active.controlID))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                if isCapturing {
                    Text(l10n.strings.controllerPressKeyPrompt)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(accent.opacity(0.20)))
                } else {
                    HStack(spacing: 5) {
                        Text(active.keyDisplayName)
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.16)))

                        if hasConnectedGamepad && preferGamepad {
                            Text(active.gamepadDisplayName)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.white.opacity(0.85))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(accent.opacity(0.35)))
                        }
                    }
                }
            }
            .padding(.horizontal, 6)
        } else {
            VStack(spacing: 2) {
                Text("NINTENDO 3DS")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.34))
                Text(l10n.strings.controllerClickToBindHint)
                    .font(.system(size: 8.5))
                    .foregroundStyle(.white.opacity(0.24))
            }
        }
    }

    private func shoulderButton(id: String, label: String, width: CGFloat) -> some View {
        let active = isActive(id)
        return Button {
            onSelectControl(id)
        } label: {
            Text(label)
                .font(.system(size: 8.5, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(active ? .white : .white.opacity(0.75))
                .padding(.bottom, 2)
                .frame(width: width, height: 18)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(active ? Color.accentColor : Color(white: 0.24))
                )
                .shadow(color: active ? Color.accentColor.opacity(0.75) : .clear, radius: 5)
        }
        .buttonStyle(.plain)
    }

    private var circlePadView: some View {
        let up = isActive("circle_up")
        let down = isActive("circle_down")
        let left = isActive("circle_left")
        let right = isActive("circle_right")
        let any = up || down || left || right

        return ZStack {
            Circle()
                .fill(Color(white: 0.27))
                .frame(width: 34, height: 34)
                .overlay(
                    Circle()
                        .strokeBorder(any ? Color.accentColor : .white.opacity(0.18), lineWidth: any ? 1.5 : 0.75)
                )
                .shadow(color: any ? Color.accentColor.opacity(0.6) : .clear, radius: 5)

            Circle()
                .fill(Color(white: 0.21))
                .frame(width: 22, height: 22)

            VStack {
                directionDot(id: "circle_up", active: up)
                Spacer()
                directionDot(id: "circle_down", active: down)
            }
            .frame(height: 29)

            HStack {
                directionDot(id: "circle_left", active: left)
                Spacer()
                directionDot(id: "circle_right", active: right)
            }
            .frame(width: 29)
        }
    }

    private func directionDot(id: String, active: Bool) -> some View {
        Button {
            onSelectControl(id)
        } label: {
            Circle()
                .fill(active ? Color.accentColor : Color.white.opacity(0.22))
                .frame(width: active ? 7 : 4, height: active ? 7 : 4)
                .shadow(color: active ? Color.accentColor : .clear, radius: 3)
        }
        .buttonStyle(.plain)
    }

    private var dPadView: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Color(white: 0.24))
                .frame(width: 10, height: 30)
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Color(white: 0.24))
                .frame(width: 30, height: 10)

            VStack(spacing: 10) {
                dPadArm(id: "button_up")
                dPadArm(id: "button_down")
            }
            HStack(spacing: 10) {
                dPadArm(id: "button_left")
                dPadArm(id: "button_right")
            }
        }
        .frame(width: 30, height: 30)
    }

    private func dPadArm(id: String) -> some View {
        let active = isActive(id)
        return Button {
            onSelectControl(id)
        } label: {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(active ? Color.accentColor : Color.white.opacity(0.14))
                .frame(width: 9, height: 9)
                .shadow(color: active ? Color.accentColor.opacity(0.8) : .clear, radius: 4)
        }
        .buttonStyle(.plain)
    }

    private var faceButtonsView: some View {
        ZStack {
            VStack(spacing: 16) {
                faceButton(id: "button_x", label: "X")
                faceButton(id: "button_b", label: "B")
            }
            HStack(spacing: 16) {
                faceButton(id: "button_y", label: "Y")
                faceButton(id: "button_a", label: "A")
            }
        }
        .frame(width: 46, height: 46)
    }

    private func faceButton(id: String, label: String) -> some View {
        let active = isActive(id)
        let color = ControlVisualMeta.accentColor(for: id)
        return Button {
            onSelectControl(id)
        } label: {
            Text(label)
                .font(.system(size: 8.5, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 15, height: 15)
                .background(
                    Circle().fill(active ? color : color.opacity(0.45))
                )
                .overlay(
                    Circle().strokeBorder(.white.opacity(active ? 0.9 : 0.2), lineWidth: active ? 1.2 : 0.5)
                )
                .shadow(color: active ? color.opacity(0.9) : .clear, radius: 6)
                .scaleEffect(active ? 1.15 : 1.0)
        }
        .buttonStyle(.plain)
    }

    private func systemPill(id: String, label: String) -> some View {
        let active = isActive(id)
        return Button {
            onSelectControl(id)
        } label: {
            Text(label)
                .font(.system(size: 6.5, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(active ? .white : .white.opacity(0.65))
                .padding(.horizontal, 5.5)
                .padding(.vertical, 3)
                .frame(minWidth: 34)
                .background(
                    Capsule().fill(active ? Color.accentColor : Color(white: 0.25))
                )
                .shadow(color: active ? Color.accentColor.opacity(0.8) : .clear, radius: 4)
        }
        .buttonStyle(.plain)
    }
}

private struct ControlBindingRow: View {
    let binding: FujiControlBinding
    let showGamepadBadge: Bool
    let isCapturing: Bool
    let pulseOn: Bool
    let onHoverChanged: (Bool) -> Void
    let onTriggerCapture: () -> Void

    @ViewState private var isHovered = false
    @ObservedObject private var l10n = LocalizationStore.shared

    var body: some View {
        HStack(spacing: 10) {
            controlBadge

            Text(l10n.controlDisplayName(for: binding.controlID))
                .font(.body)
                .foregroundStyle(.primary)

            Spacer(minLength: 8)

            if isCapturing {
                Button(action: onTriggerCapture) {
                    Text(l10n.strings.controllerPressKeyEscPrompt)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.accentColor.opacity(0.14))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(
                                    Color.accentColor.opacity(pulseOn ? 0.95 : 0.35),
                                    lineWidth: 1.5
                                )
                        )
                }
                .buttonStyle(.plain)
            } else {
                HStack(spacing: 6) {
                    if showGamepadBadge && binding.gamepadDisplayName != "—" {
                        Button(action: onTriggerCapture) {
                            HStack(spacing: 4) {
                                Image(systemName: "gamecontroller.fill")
                                    .font(.system(size: 10))
                                Text(binding.gamepadDisplayName)
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Capsule().fill(Color.secondary.opacity(0.12))
                            )
                        }
                        .buttonStyle(.plain)
                        .help(l10n.strings.controllerRebindGamepadOrKeyHelp)
                    }

                    Button(action: onTriggerCapture) {
                        Text(binding.keyDisplayName)
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.primary)
                            .frame(minWidth: 34)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color(nsColor: .controlColor))
                                    .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(
                                        isHovered ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.18),
                                        lineWidth: 0.85
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .help(l10n.strings.controllerClickToRebindHelp)
                }
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
            onHoverChanged(hovering)
        }
    }

    @ViewBuilder
    private var controlBadge: some View {
        let color = ControlVisualMeta.accentColor(for: binding.controlID)
        if let symbol = ControlVisualMeta.symbolName(for: binding.controlID) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.secondary.opacity(0.14))
                )
        } else {
            let short = ControlVisualMeta.shortLabel(for: binding.controlID)
            let isFace = ["A", "B", "X", "Y"].contains(short)
            Text(short)
                .font(.system(size: short.count > 2 ? 8.5 : 11, weight: .bold, design: .rounded))
                .foregroundStyle(isFace ? .white : .primary)
                .frame(minWidth: 24, minHeight: 22)
                .padding(.horizontal, short.count > 2 ? 5 : 0)
                .background(
                    RoundedRectangle(cornerRadius: isFace ? 11 : 6, style: .continuous)
                        .fill(isFace ? color : Color.secondary.opacity(0.16))
                )
        }
    }
}

struct ControllerSettingsView: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject private var l10n = LocalizationStore.shared

    @StateObject private var capture = ControlCaptureCoordinator()
    @ViewState private var hoveredControlID: String?

    private var bindingsByID: [String: FujiControlBinding] {
        Dictionary(uniqueKeysWithValues: settingsStore.controlBindings.map { ($0.controlID, $0) })
    }

    @AppStorage("sora.controls.page") private var page = 0
    @ViewState private var confirmReset = false
    private var de: Bool { l10n.resolvedLanguage == .german }

    private var highlightedControlID: String? {
        capture.capturingControlID ?? hoveredControlID
    }

    var body: some View {
        VStack(spacing: 0) {
            // Interactive 3DS Schematic + Controller Status Bar
            VStack(spacing: 10) {
                Picker(de ? "Steuerung" : "Controls", selection: $page) {
                    Text(de ? "Belegung" : "Mapping").tag(0)
                    Text(de ? "Profile & Tastenkürzel" : "Profiles & shortcuts").tag(1)
                    Text(de ? "Erweitert" : "Advanced").tag(2)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .onChange(of: page) { capture.stopCapture() }

                if page == 0 {
                    ThreeDSDiagramView(
                        bindingsByID: bindingsByID,
                        highlightedControlID: highlightedControlID,
                        capturingControlID: capture.capturingControlID,
                        preferGamepad: settingsStore.preferGamepadInput,
                        hasConnectedGamepad: settingsStore.hasConnectedGamepad
                    ) { controlID in
                        toggleCapture(for: controlID)
                    }

                    if capture.speedReserved {
                        Label(de ? "Für den Schnellvorlauf reserviert. Wähle eine andere Taste oder drücke Esc." :
                                   "Reserved for fast-forward. Choose another key or press Esc.",
                              systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange).font(.callout)
                    }
                }
                statusStrip
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.32))

            Divider()

            // Scrollable Grouped Control Sections
            Form {
                if page == 2 {
                    Section(l10n.strings.controllerFeaturesSection) {
                        Toggle(l10n.strings.controllerMotionTitle, isOn: $settingsStore.enableControllerMotion)
                        Toggle(l10n.strings.controllerTouchpadTitle, isOn: $settingsStore.enableDualSenseTouchpad)
                        HStack {
                            Toggle(l10n.strings.controllerHapticsTitle, isOn: $settingsStore.enableControllerHaptics)
                            Spacer()
                            Button(l10n.strings.controllerTestHaptics) {
                                settingsStore.testGamepadHaptics()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(
                                !settingsStore.enableControllerHaptics ||
                                !settingsStore.connectedGamepadSupportsHaptics
                            )
                        }
                    }
                }
                SoraControlProfiles(store: settingsStore, page: page)
                if page == 0 {
                    ForEach(ControlGroupKind.allCases) { group in
                        Section(group.title(using: l10n)) {
                            ForEach(group.controlIDs, id: \.self) { cid in
                                if let binding = bindingsByID[cid] {
                                    ControlBindingRow(
                                        binding: binding,
                                        showGamepadBadge: settingsStore.hasConnectedGamepad && settingsStore.preferGamepadInput,
                                        isCapturing: capture.capturingControlID == cid,
                                        pulseOn: capture.pulseOn,
                                        onHoverChanged: { hovering in
                                            if hovering {
                                                hoveredControlID = cid
                                            } else if hoveredControlID == cid {
                                                hoveredControlID = nil
                                            }
                                        },
                                        onTriggerCapture: {
                                            toggleCapture(for: cid)
                                        }
                                    )
                                }
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
        }
        .alert(item: $capture.conflict) { conflict in
            let a = l10n.controlDisplayName(for: conflict.target.controlID)
            let b = l10n.controlDisplayName(for: conflict.occupied.controlID)
            let key = conflict.occupied.keyDisplayName
            let old = conflict.target.keyDisplayName
            return Alert(
                title: Text(de ? "Taste bereits belegt" : "Key already assigned"),
                message: Text(de ? "„\(key)“ ist mit „\(b)“ belegt. Soll „\(a)“ diese Taste erhalten und „\(b)“ stattdessen „\(old)“ verwenden?" :
                                   "“\(key)” is assigned to “\(b)”. Assign it to “\(a)” and use “\(old)” for “\(b)” instead?"),
                primaryButton: .default(Text(de ? "Tauschen" : "Swap")) {
                    let source = conflict.target, other = conflict.occupied
                    guard bindingsByID[source.controlID]?.macKeyCode == source.macKeyCode,
                          bindingsByID[other.controlID]?.macKeyCode == other.macKeyCode else { return }
                    settingsStore.setKeyboardKeyCode(source.macKeyCode, forControlID: other.controlID)
                    settingsStore.setKeyboardKeyCode(other.macKeyCode, forControlID: source.controlID)
                },
                secondaryButton: .cancel(Text(l10n.strings.cancel))
            )
        }
        .onAppear {
            if !(0...2).contains(page) { page = 0 }
            settingsStore.refreshGamepadStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            capture.stopCapture()
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .default).autoconnect()) { _ in
            if capture.capturingControlID == nil,
               settingsStore.connectedGamepadName != FujiCoreController.shared().connectedGamepadName() {
                settingsStore.refreshGamepadStatus()
            }
        }
        .onDisappear {
            capture.stopCapture()
        }
    }

    private var statusStrip: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(settingsStore.hasConnectedGamepad ? Color.green : Color.secondary.opacity(0.45))
                    .frame(width: 8, height: 8)

                Text(
                    settingsStore.hasConnectedGamepad
                        ? (settingsStore.connectedGamepadName ?? l10n.strings.controllerGamepadDetectedFallback)
                        : l10n.strings.controllerNoGamepad
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(settingsStore.hasConnectedGamepad ? .primary : .secondary)
                .lineLimit(1)

                if settingsStore.hasConnectedGamepad {
                    Text(
                        settingsStore.connectedGamepadIsNative
                            ? l10n.strings.controllerBackendNativeBadge
                            : l10n.strings.controllerBackendSDLBadge
                    )
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(settingsStore.connectedGamepadIsNative ? Color.accentColor : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(
                            (settingsStore.connectedGamepadIsNative ? Color.accentColor : Color.secondary)
                                .opacity(0.14)
                        )
                    )

                    batteryBadge
                }

                Button {
                    settingsStore.refreshGamepadStatus()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help(l10n.strings.controllerRefreshStatusHelp)

                Spacer(minLength: 8)

                if page == 0 {
                    Button(l10n.strings.reset) {
                        capture.stopCapture()
                        confirmReset = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .confirmationDialog(de ? "Alle Tastenbelegungen zurücksetzen?" : "Reset all mappings?",
                                        isPresented: $confirmReset, titleVisibility: .visible) {
                        Button(l10n.strings.reset, role: .destructive) { settingsStore.resetControlBindings() }
                        Button(l10n.strings.cancel, role: .cancel) {}
                    }
                }
            }

            HStack {
                Toggle(l10n.strings.controllerAutoUseGamepad, isOn: $settingsStore.preferGamepadInput)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.caption)

                if settingsStore.hasConnectedGamepad && settingsStore.connectedGamepadIsNative {
                    Spacer(minLength: 8)
                    HStack(spacing: 4) {
                        if settingsStore.connectedGamepadSupportsMotion {
                            capabilityPill("Gyro")
                        }
                        if settingsStore.connectedGamepadSupportsTouchpad {
                            capabilityPill("Touchpad")
                        }
                        if settingsStore.connectedGamepadSupportsHaptics {
                            capabilityPill("Haptics")
                        }
                    }
                } else {
                    Spacer()
                }
            }
        }
    }

    private func capabilityPill(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(Color.secondary.opacity(0.12)))
    }

    private var batteryBadge: some View {
        let level = settingsStore.connectedGamepadBatteryLevel
        let state = settingsStore.connectedGamepadBatteryState
        guard level >= 0 else { return AnyView(EmptyView()) }
        let percent = Int((level * 100.0).rounded())
        let symbol: String
        let color: Color
        if state == 1 {
            symbol = "battery.100.bolt"
            color = .green
        } else if state == 2 {
            symbol = "battery.100"
            color = .green
        } else if percent >= 75 {
            symbol = "battery.100"
            color = .secondary
        } else if percent >= 50 {
            symbol = "battery.75"
            color = .secondary
        } else if percent >= 25 {
            symbol = "battery.50"
            color = .orange
        } else {
            symbol = "battery.25"
            color = .red
        }
        let helpText: String
        if state == 1 {
            helpText = "\(percent)% · \(l10n.strings.controllerBatteryCharging)"
        } else if state == 2 {
            helpText = "\(percent)% · \(l10n.strings.controllerBatteryFull)"
        } else {
            helpText = "\(percent)%"
        }
        return AnyView(
            HStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 10))
                    .foregroundStyle(color)
                Text("\(percent)%")
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .help(helpText)
        )
    }

    private func toggleCapture(for controlID: String) {
        if capture.capturingControlID == controlID {
            capture.stopCapture()
        } else {
            capture.startCapture(for: controlID, settingsStore: settingsStore)
        }
    }
}

enum StickAction: String, CaseIterable {
    case off, pause, speed, speedHold, screenshot, fullscreen, save, load, swap

    static func saved(_ button: String, fallback: Self = .off) -> Self {
        Self(rawValue: UserDefaults.standard.string(forKey: "sora.input." + button) ?? "") ?? fallback
    }

    func title(_ german: Bool) -> String {
        switch self {
        case .off: return german ? "Aus" : "Off"
        case .pause: return german ? "Pause / Fortsetzen" : "Pause / Resume"
        case .speed: return german ? "Schnellvorlauf umschalten" : "Toggle fast-forward"
        case .speedHold: return german ? "Schnellvorlauf halten" : "Hold fast-forward"
        case .screenshot: return german ? "Bildschirmfoto" : "Screenshot"
        case .swap: return german ? "Bildschirme tauschen" : "Swap screens"
        case .fullscreen: return german ? "Vollbild" : "Fullscreen"
        case .save: return german ? "Schnellspeichern" : "Quick Save"
        case .load: return german ? "Schnellladen" : "Quick Load"
        }
    }
}

private struct EdgeStatus: View {
    let de: Bool
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.08)) { _ in
            let bits = SoraReadEdgePaddles(false)
            HStack(spacing: 12) {
                if bits & 256 == 0 {
                    Label(de ? "Noch kein Paddle-Signal. Bei Bedarf USB verwenden." :
                          "Waiting for paddle input reports. Try USB if needed.", systemImage: "gamecontroller")
                } else {
                    Text(de ? "Eingabetest" : "Input test")
                    ForEach(0..<2, id: \.self) { i in
                        let down = bits & (1 << i) != 0
                        Label(i == 0 ? (de ? "Links" : "Left") : (de ? "Rechts" : "Right"),
                              systemImage: down ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(down ? Color.accentColor : Color.secondary)
                            .accessibilityValue(down ? (de ? "Gedrückt" : "Pressed") : (de ? "Frei" : "Released"))
                    }
                }
            }.font(.callout).foregroundStyle(.secondary)
        }
    }
}

private struct SoraControlProfiles: View {
    @ObservedObject var store: SettingsStore
    let page: Int
    @ObservedObject private var l10n = LocalizationStore.shared
    @AppStorage("sora.input.profiles.v1") private var data = Data()
    @AppStorage(SpeedBinding.toggleKey) private var toggleCode = 48
    @AppStorage(SpeedBinding.holdKey) private var holdCode = 49
    @AppStorage("sora.input.edgeLeft") private var edgeLeft = StickAction.speedHold
    @AppStorage("sora.input.edgeRight") private var edgeRight = StickAction.speed
    @AppStorage("sora.input.L3") private var left = StickAction.off
    @AppStorage("sora.input.R3") private var right = StickAction.off
    @AppStorage("sora.input.deadzone") private var deadzone = 10.0
    @AppStorage("sora.input.sensitivity") private var sensitivity = 100.0
    @AppStorage("sora.input.trigger") private var trigger = 50.0
    @AppStorage("sora.input.stylus") private var stylus = false
    @AppStorage("sora.input.stylusSpeed") private var stylusSpeed = 100.0
    @AppStorage("sora.input.leftContact") private var leftContact = false
    @ViewState private var draft = ""
    @ViewState private var pendingDelete = ""
    @ViewState private var confirmDelete = false

    private struct Profile: Codable {
        let keys: [String: UInt16]
        let pad: [String: String]
        let preferPad: Bool
        // Older mapping profiles keep the user's current calibration.
        var deadzone: Double?
        var sensitivity: Double?
        var trigger: Double?
        var stylus: Bool?
        var stylusSpeed: Double?
        var leftContact: Bool?
    }

    private var de: Bool { l10n.strings.language == .german }
    private var name: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var profiles: [String: Profile]? {
        if data.isEmpty { return [:] }
        return try? JSONDecoder().decode([String: Profile].self, from: data)
    }

    private func save() {
        guard var all = profiles, !name.isEmpty, all[name] == nil else { return }
        var keys: [String: UInt16] = [:]
        var pad: [String: String] = [:]
        for binding in store.controlBindings {
            let id = binding.controlID
            keys[id] = binding.macKeyCode
            pad[id] = UserDefaults.standard.string(forKey: "fuji.controls.gamepad." + id)
        }
        all[name] = Profile(keys: keys, pad: pad, preferPad: store.preferGamepadInput,
                            deadzone: deadzone, sensitivity: sensitivity, trigger: trigger,
                            stylus: stylus, stylusSpeed: stylusSpeed, leftContact: leftContact)
        if let encoded = try? JSONEncoder().encode(all) {
            data = encoded
            draft = ""
        }
    }

    private func restore(_ profile: Profile) {
        let defaults = UserDefaults.standard
        for binding in store.controlBindings {
            let id = binding.controlID
            defaults.set(profile.keys[id], forKey: "fuji.controls.keyboard." + id)
            defaults.set(profile.pad[id], forKey: "fuji.controls.gamepad." + id)
        }
        if let value = profile.deadzone { deadzone = value }
        if let value = profile.sensitivity { sensitivity = value }
        if let value = profile.trigger { trigger = value }
        if let value = profile.stylus { stylus = value }
        if let value = profile.stylusSpeed { stylusSpeed = value }
        if let value = profile.leftContact { leftContact = value }
        applyCalibration()
        FujiCoreController.shared().reloadControlBindings()
        store.preferGamepadInput = profile.preferPad
        store.refreshGamepadStatus()
    }

    private var conflicts: [String] {
        let keys = Dictionary(grouping: store.controlBindings, by: \.macKeyCode)
        var warnings: [String] = []
        func names(_ bindings: [FujiControlBinding]) -> String {
            bindings.map { l10n.controlDisplayName(for: $0.controlID) }.joined(separator: ", ")
        }
        for (code, bindings) in keys {
            let reserved = [toggleCode, holdCode].contains(Int(code))
            guard let first = bindings.first, reserved || bindings.count > 1 else { continue }
            let suffix = reserved ? (de ? ", Schnellvorlauf" : ", Fast-forward") : ""
            warnings.append(first.keyDisplayName + " → " + names(bindings) + suffix)
        }
        if store.hasConnectedGamepad && store.preferGamepadInput {
            let pads = Dictionary(grouping: store.controlBindings, by: \.gamepadDisplayName)
            for (key, bindings) in pads where bindings.count > 1 && !["—", "", "?"].contains(key) {
                warnings.append("Controller · " + key + " → " + names(bindings))
            }
        }
        return warnings.sorted()
    }

    private func speedPicker(_ label: String, _ selection: Binding<Int>, other: Int) -> some View {
        let checked = Binding<Int>(get: { selection.wrappedValue }, set: { code in
            guard code != other, !store.controlBindings.contains(where: { $0.macKeyCode == code }) else { return }
            selection.wrappedValue = code
        })
        return Picker(label, selection: checked) {
            ForEach(SpeedBinding.choices, id: \.code) { choice in
                Text(choice.code == 49 && de ? "Leertaste" : choice.name)
                    .tag(choice.code)
                    .disabled(choice.code == other || store.controlBindings.contains { $0.macKeyCode == choice.code })
            }
        }
    }

    private func overlapsSpeed(_ profile: Profile) -> Bool {
        profile.keys.values.contains { $0 == toggleCode || $0 == holdCode }
    }

    var body: some View {
        if page == 0 && !conflicts.isEmpty {
            Section(de ? "Mehrfach belegt" : "Shared inputs") {
                ForEach(conflicts, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle")
                }
                Text(de ? "Wähle die betroffene Taste in der Abbildung oder in der Liste, um sie neu zu belegen." :
                          "Select the affected button in the diagram or list to reassign it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        if page == 1 {
            Section {
                shortcut(de ? "Linkes Paddle" : "Left paddle", $edgeLeft)
                shortcut(de ? "Rechtes Paddle" : "Right paddle", $edgeRight)
                EdgeStatus(de: de)
                HStack {
                    Button(de ? "Tauschen" : "Swap") {
                        let old = edgeLeft
                        edgeLeft = edgeRight
                        edgeRight = old
                    }
                    Button(l10n.strings.reset) { edgeLeft = .speedHold; edgeRight = .speed }
                }
                if !store.preferGamepadInput {
                    Text(de ? "Aktiviere unter Belegung den Controller, um die Kürzel zu verwenden." :
                         "Enable gamepad input under Mapping to use these shortcuts.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text(de ? "DualSense Edge · Rücktasten" : "DualSense Edge · Back paddles")
            } footer: {
                Text(de ? "Gilt für alle Spiele. Wenn zusätzlich eine Spieltaste auslöst, entferne die Doppelbelegung im Edge-Profil." :
                     "Applies to all games. If a game button also fires, unbind it in your Edge profile.")
            }
            Section(de ? "Schnellvorlauf · Tastatur" : "Fast-forward · Keyboard") {
                speedPicker(de ? "Umschalten" : "Toggle", $toggleCode, other: holdCode)
                speedPicker(de ? "Halten" : "Hold", $holdCode, other: toggleCode)
                HStack {
                    Button(de ? "Tauschen" : "Swap") {
                        let old = toggleCode
                        toggleCode = holdCode
                        holdCode = old
                    }
                    Button(l10n.strings.reset) {
                        toggleCode = 48
                        holdCode = 49
                    }.disabled(store.controlBindings.contains { [48, 49].contains($0.macKeyCode) })
                }
                Text(de ? "Nur ohne Zusatztasten. Bereits belegte Tasten sind gesperrt." :
                          "Press without modifiers. Keys already in use are unavailable.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section(de ? "Belegungsprofile" : "Mapping profiles") {
                if let all = profiles {
                    HStack {
                        TextField(de ? "Neues Profil" : "New profile", text: $draft)
                        Button(de ? "Sichern" : "Save", action: save)
                            .disabled(name.isEmpty || all[name] != nil)
                    }
                    ForEach(all.keys.sorted(), id: \.self) { key in
                        HStack {
                            Text(verbatim: key).lineLimit(1)
                            Spacer()
                            if let profile = all[key] {
                                if overlapsSpeed(profile) {
                                    Text(de ? "Schnellvorlauf belegt" : "Fast-forward conflict")
                                        .foregroundStyle(.orange).font(.caption)
                                } else {
                                    Button(de ? "Anwenden" : "Apply") { restore(profile) }
                                }
                            }
                            Button(role: .destructive) {
                                pendingDelete = key
                                confirmDelete = true
                            } label: { Image(systemName: "trash") }
                        }
                    }
                } else {
                    Text(de ? "Profile nicht lesbar." : "Cannot read profiles.")
                }
                if !name.isEmpty, profiles?[name] != nil {
                    Text(de ? "Dieser Profilname ist bereits vergeben." : "This profile name is already in use.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .confirmationDialog(de ? "Profil löschen?" : "Delete profile?", isPresented: $confirmDelete,
                                titleVisibility: .visible) {
                Button(l10n.strings.cancel, role: .cancel) {}
                Button(pendingDelete, role: .destructive) {
                    guard var all = profiles else { return }
                    all.removeValue(forKey: pendingDelete)
                    if let encoded = try? JSONEncoder().encode(all) { data = encoded }
                }
            }
        }
        if page == 2 {
            Section(de ? "Kalibrierung" : "Calibration") {
                calibrationSlider(de ? "Totzone" : "Stick dead zone", $deadzone, 0...50)
                calibrationSlider(de ? "Stick-Empfindlichkeit" : "Stick sensitivity", $sensitivity, 50...200)
                calibrationSlider(de ? "Auslöseschwelle" : "Trigger threshold", $trigger, 5...100)
                Text(de ? "Gilt für beide Sticks und die analogen Trigger. Höhere Empfindlichkeit verstärkt kleine Bewegungen. SDL bleibt unverändert." :
                          "Applies to both sticks and analog triggers. Higher sensitivity amplifies small movements. SDL is unaffected.")
                    .font(.caption).foregroundStyle(.secondary)
                Button(de ? "Kalibrierung zurücksetzen" : "Reset calibration") {
                    deadzone = 10
                    sensitivity = 100
                    trigger = 50
                    applyCalibration()
                }
            }

            stylusSection

            Section(de ? "Stick-Tasten" : "Stick buttons") {
                shortcut("L3", $left)
                shortcut("R3", $right)
            }.disabled(!store.preferGamepadInput)
        }
    }

    private var stylusSection: some View {
        Section("Touchscreen") {
            Toggle(de ? "Rechten Stick als Stift verwenden" : "Use right stick as stylus",
                   isOn: Binding(get: { stylus }, set: { enabled in
                       stylus = enabled
                       applyCalibration()
                       FujiCoreController.shared().reloadControlBindings()
                   }))
            if stylus {
                Picker(de ? "Stift aufsetzen" : "Stylus contact",
                       selection: Binding(get: { leftContact }, set: { left in
                           leftContact = left
                           applyCalibration()
                       })) {
                    Text("L2 / LT / ZL").tag(true)
                    Text("R2 / RT / ZR").tag(false)
                }
                calibrationSlider(de ? "Zeigergeschwindigkeit" : "Cursor speed", $stylusSpeed, 25...300)
            }
            Text(de ? "Mit Metal oder Vulkan den unteren Bildschirm einblenden. Der Stift belegt den rechten Stick und den gewählten Trigger. Zum Ziehen den Trigger halten." :
                      "Show the lower screen with Metal or Vulkan. The stylus takes over the right stick and selected trigger. Hold the trigger to drag.")
                .font(.caption).foregroundStyle(.secondary)
        }.disabled(!store.preferGamepadInput)
    }

    private func applyCalibration() {
        NotificationCenter.default.post(name: Notification.Name("SoraControllerCalibrationDidChange"), object: nil)
    }

    private func calibrationSlider(_ label: String, _ value: Binding<Double>, _ bounds: ClosedRange<Double>) -> some View {
        let control = Binding<Double>(
            get: { value.wrappedValue },
            set: { value.wrappedValue = $0; applyCalibration() }
        )
        return HStack {
            Slider(value: control, in: bounds, step: 1) { Text(label) }
            Text(value.wrappedValue / 100, format: .percent.precision(.fractionLength(0)))
                .monospacedDigit().frame(width: 56, alignment: .trailing)
        }
    }

    private func shortcut(_ button: String, _ selection: Binding<StickAction>) -> some View {
        Picker(button, selection: selection) {
            ForEach(StickAction.allCases, id: \.self) { item in
                Text(item.title(de)).tag(item)
            }
        }
    }
}
