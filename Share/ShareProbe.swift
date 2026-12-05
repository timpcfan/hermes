#if DEBUG
import Darwin
import Foundation
import OSLog

/// P0 probe measurements for the share extension (`docs/share.md`): what the extension logs while
/// it copies a shared file, and how much memory it takes doing it. Replaced by the real extension
/// in P2.
nonisolated enum ShareProbe {
    static let logger = Logger(subsystem: "co.caffeinatedcode.hermes", category: "share-probe")

    static func log(_ message: String) {
        logger.notice("\(message, privacy: .public)")
        // Also to the app's shared defaults, so a probe run can be read back from the host.
        let defaults = UserDefaults(suiteName: Bundle.main.object(forInfoDictionaryKey: "HermesAppGroup") as? String)
        var lines = defaults?.stringArray(forKey: "shareProbe.lines") ?? []
        lines.append(message)
        defaults?.set(lines, forKey: "shareProbe.lines")
    }

    /// This process's resident size in MB, as a whole number.
    static func footprint() -> String {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return "unknown" }
        return "\(Int(info.resident_size / 1024 / 1024)) MB"
    }
}
#endif
