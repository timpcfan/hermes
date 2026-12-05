#if DEBUG
import Darwin
import Foundation
import OSLog

/// Debug measurements for the share extension (`docs/share.md` §2): how much memory the extension
/// takes while it copies the shared files into the inbox. The number matters on a device, where a
/// share extension has a lower memory limit than the app; on a simulator it only shows the copy
/// doesn't hold the file in memory. The lines go to the log and to the App Group's defaults, so a
/// run can be read back from the Mac.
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
