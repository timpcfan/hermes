import HermesKit
import SwiftUI

/// One request in flight: the model, what it runs on, and how long it has been going.
/// Stats' card and the composer's sheet read the same row, so the two never drift apart.
struct MonitoringInflightRow: View {
    let flight: MonitoringFlight
    /// The snapshot's clock (`MonitoringSnapshot.now`), not the device's: the service's `start`
    /// is on that clock too.
    let now: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(flight.displayModel)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text(flight.answering
                    ? statsString("Answering")
                    : statsString("Waiting for first token"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(flight.answering ? Theme.success : Theme.warning)
            }
            HStack(spacing: 8) {
                if let account = flight.providerName ?? flight.provider, !account.isEmpty {
                    Text(account)
                        .foregroundStyle(Theme.primaryText.opacity(0.75))
                }
                Text(flight.agent ?? "—")
                if let effort = flight.effort, !effort.isEmpty { Text(effort) }
                if let exit = flight.exit, !exit.isEmpty { Text(exit) }
            }
            .font(.caption)
            .foregroundStyle(Theme.secondaryText)
            .lineLimit(1)

            if let timing {
                Text(timing)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
        }
    }

    /// The elapsed time and live speed, on their own quiet line; nil when neither is known.
    private var timing: String? {
        var parts: [String] = []
        if let elapsed = flight.elapsedSeconds(now: now) {
            parts.append(MonitoringFormat.seconds(elapsed))
        }
        if let speed = flight.tpsNow ?? flight.tps, speed > 0 {
            parts.append(statsString("≈\(speed.formatted(.number.precision(.fractionLength(1)))) tok/s"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
