import Foundation
import os

/// Records every composer-collapse decision while `HERMES_COLLAPSE_PROBE` is set, so the real
/// per-frame sequence on a device can be read back with `devicectl device copy from`.
///
/// The collapse decision is driven by `onScrollGeometryChange`, which fires on every frame of the
/// bar's height animation. Unit tests feed a fixed distance and cannot see that sequence, so a
/// change that looks sound in the tests can still flip state every frame. This probe exists to
/// read what actually happens before touching the decision.
///
/// Off unless asked for: one file in Application Support, capped, nothing leaves the device.
nonisolated final class CollapseProbe: @unchecked Sendable {
    static let shared = CollapseProbe()
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "co.caffeinatedcode.hermes", category: "collapse-probe")

    /// `-HERMES_COLLAPSE_PROBE YES` on launch.
    static let isOn = UserDefaults.standard.bool(forKey: "HERMES_COLLAPSE_PROBE")
    /// Newest last, about 256 KB at most, so a long session cannot fill the container.
    private static let limit = 262_144
    private let writing = DispatchQueue(label: "co.caffeinatedcode.hermes.collapse-probe")
    /// Counted on the writing queue only.
    private var count = 0

    /// Where the decisions are kept: Application Support (the app's container on a device).
    static var file: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appending(path: "Diagnostics/collapse-probe.log")
    }

    /// One decision, as the caller saw it. `callSite` says which of the several callers asked, so a
    /// per-frame caller can be told apart from a one-shot one.
    func record(
        callSite: String,
        isCollapsed: Bool,
        effectiveDistance: Double,
        rawDistance: Double,
        inset: Double,
        container: Double,
        collapseDelta: Double,
        hasLaterRows: Bool,
        scrollElapsedMs: Int?,
        decided: Bool
    ) {
        guard Self.isOn else { return }
        let elapsed = scrollElapsedMs.map(String.init) ?? "nil"
        let line = String(
            format: "%@ site=%@ was=%@ eff=%.2f raw=%.2f inset=%.2f cont=%.2f delta=%.2f later=%@ elapsed=%@ -> %@",
            Date.now.formatted(.iso8601), callSite, isCollapsed ? "collapsed" : "expanded",
            effectiveDistance, rawDistance, inset, container, collapseDelta,
            hasLaterRows ? "yes" : "no", elapsed, decided ? "COLLAPSE" : "expand"
        )
        writing.async {
            Self.logger.notice("collapse-probe: \(line, privacy: .public)")
            guard let file = Self.file else { return }
            self.count += 1
            do {
                try FileManager.default.createDirectory(
                    at: file.deletingLastPathComponent(), withIntermediateDirectories: true
                )
                var text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
                text += line + "\n"
                if text.utf8.count > Self.limit {
                    text = String(text.suffix(Self.limit / 2))
                    // Keep from a line boundary so the first entry stays readable.
                    if let cut = text.firstIndex(of: "\n") { text = String(text[text.index(after: cut)...]) }
                }
                try text.write(to: file, atomically: true, encoding: .utf8)
            } catch let error as NSError {
                Self.logger.error("collapse-probe: couldn't keep the decision (\(error.domain, privacy: .public) \(error.code))")
            }
        }
    }
}
