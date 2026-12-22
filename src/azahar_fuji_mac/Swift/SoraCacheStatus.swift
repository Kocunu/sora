// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import SwiftUI

/// Disk usage belongs to the selected game. In-memory counters belong to the running session.
struct SoraCacheStatus: View {
    let title: UInt64
    let de: Bool

    @ViewState private var active: UInt64 = 0
    @ViewState private var memory: Int64 = 0
    @ViewState private var rate: Double?
    @ViewState private var disk: Int64?
    @ViewState private var refresh = UUID()
    @ViewState private var confirm = false
    @ViewState private var pending: UInt64 = 0

    private var selected: UInt64 { title == 0 ? active : title }
    private func tr(_ d: String, _ e: String) -> String { de ? d : e }
    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if selected != 0 {
                HStack {
                    Label(tr("Auf Festplatte", "Disk usage"), systemImage: "internaldrive")
                    Spacer()
                    Text(disk.map(size) ?? "—").monospacedDigit()
                    Button {
                        refresh = UUID()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help(tr("Größe aktualisieren", "Refresh size"))
                    .accessibilityLabel(tr("Größe aktualisieren", "Refresh size"))
                    Button(tr("Leeren…", "Clear…")) {
                        // A game switch during confirmation must never redirect the operation.
                        pending = selected
                        confirm = true
                    }
                    .disabled((disk ?? 0) <= 0)
                }
                .controlSize(.small)
                .task(id: "\(selected)-\(refresh)") {
                    disk = nil
                    let id = selected
                    let scan = Task.detached(priority: .utility) { Self.diskUsage(id) }
                    let total = await withTaskCancellationHandler(operation: {
                        await scan.value
                    }, onCancel: { scan.cancel() })
                    if !Task.isCancelled { disk = total }
                }
            } else {
                Text(tr("Öffne den Spielinspektor, um den Cache eines Spiels zu verwalten.",
                        "Open a game’s inspector to manage its cache."))
                    .foregroundStyle(.secondary)
            }
            if active != 0 {
                HStack {
                    Text(tr("Laufendes Spiel", "Running game"))
                    Spacer()
                    Text(size(memory)).monospacedDigit()
                    Text(tr("Treffer", "Hit rate"))
                    Text(rate?.formatted(.percent.precision(.fractionLength(1))) ?? "—").monospacedDigit()
                }
                .foregroundStyle(.secondary)
                .help(tr("Arbeitsspeicher und Trefferquote der aktuellen Sitzung.",
                         "Memory use and cache hit rate for the running session."))
            }
        }
        .font(.callout)
        .task(id: title) {
            while !Task.isCancelled {
                let stats = FujiCoreController.shared().soraCacheStats(title)
                guard stats.count >= 4 else { return }
                let hits = stats[0].doubleValue
                let requests = hits + stats[1].doubleValue
                rate = requests > 0 ? hits / requests : nil
                memory = stats[2].int64Value
                active = stats[3].uint64Value
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
        .alert(tr("Texturcache dieses Spiels leeren?", "Clear this game’s texture cache?"),
               isPresented: $confirm) {
            Button(tr("Abbrechen", "Cancel"), role: .cancel) {}
            Button(tr("Cache leeren", "Clear cache"), role: .destructive) {
                guard pending != 0, selected == pending else { return }
                FujiCoreController.shared().clearSoraCache(pending)
                refresh = UUID()
            }
        } message: {
            Text(tr("Die gespeicherten Texturen werden bei Bedarf neu berechnet. Spielstände bleiben erhalten.",
                    "Cached textures will be rebuilt as needed. Your saves will be kept."))
        }
    }

    private nonisolated static func diskUsage(_ id: UInt64) -> Int64? {
        guard id != 0 else { return nil }
        let fm = FileManager.default
        guard var root = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        for component in ["SORA", "enhanced", String(id)] {
            root.appendPathComponent(component, isDirectory: true)
            guard fm.fileExists(atPath: root.path) else { return 0 }
            guard (try? root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false else { return nil }
        }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let entries = fm.enumerator(at: root, includingPropertiesForKeys: Array(keys)) else { return nil }
        var total: Int64 = 0
        for case let file as URL in entries {
            if Task.isCancelled { return nil }
            guard let info = try? file.resourceValues(forKeys: keys),
                  info.isSymbolicLink == false, info.isRegularFile == true else { continue }
            total += Int64(info.fileSize ?? 0)
        }
        return total
    }
}
