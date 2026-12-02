import HermesKit
import SwiftUI

/// The composer's in-flight entry (`docs/monitoring.md`): a count in the row above the composer,
/// beside the Inspector's pill, and the list of requests it opens.
struct InflightChip: View {
    let monitoring: MonitoringModel
    let action: () -> Void

    @State private var hovering = false

    /// Not set up, or switched off: there is nothing to count, so there is nothing to show.
    static func shows(for monitoring: MonitoringModel) -> Bool {
        monitoring.settings.enabled && monitoring.isConfigured
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "bolt.horizontal")
                    .font(.system(size: 12, weight: .medium))
                Text(countText)
                    .font(.footnote.weight(.semibold).monospacedDigit())
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background { chipBackground }
            .contentShape(Capsule())
        }
        .buttonStyle(PressableChipStyle())
        .onHover { hovering = $0 }
        .scaleEffect(hovering ? 1.03 : 1)
        .animation(.snappy(duration: 0.15), value: hovering)
        .accessibilityLabel(Text("In flight: \(countText)"))
        .accessibilityHint(Text("Shows the requests in flight"))
    }

    /// The Mac's interactive glass swallows some clicks and never shows a press: a plain
    /// material capsule there answers every click and follows the pointer instead.
    @ViewBuilder private var chipBackground: some View {
        #if os(macOS)
        Capsule()
            .fill(.regularMaterial)
            .overlay(Capsule().strokeBorder(.separator.opacity(0.45), lineWidth: 0.5))
        #else
        // A shaped host, never `Color.clear`: a glass effect on a clear fill composites the
        // chip's own glyphs into the glass pass, so the bolt and the count come out soft and
        // nearly invisible (measured on iOS 27: 2–3/255 of contrast left, and the edges blurred
        // to a sixth of their sharpness). A Capsule host draws the glass behind the glyphs.
        Capsule()
            .glassEffect(.regular.interactive(), in: Capsule())
        #endif
    }

    /// Nil: the monitor hasn't reported yet; the count reads “—” rather than a made-up zero.
    private var countText: String {
        guard let inflight = monitoring.snapshot?.inflight else { return "—" }
        return "\(inflight.count)"
    }

    private var tint: Color {
        guard let inflight = monitoring.snapshot?.inflight else { return Theme.tertiaryText }
        return inflight.isEmpty ? Theme.secondaryText : Theme.success
    }
}

/// A press answers at once: the chip shrinks a little and dims, on both platforms.
struct PressableChipStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(.snappy(duration: 0.12), value: configuration.isPressed)
    }
}

/// What the chip opens: the same compact card in the Mac's popover and the iPhone's sheet.
/// No navigation chrome and no sheet title bar, so the rows start right under the count.
struct InflightPanel: View {
    let monitoring: MonitoringModel
    let onRequest: (MonitoringFlight) -> Void
    let onOpenStats: () -> Void

    @Environment(\.dismiss) private var dismiss

    /// Wide enough for the row's three lines, narrow enough to hang from the chip.
    static let width: CGFloat = 360
    /// How tall the rows can grow before the list scrolls.
    private static let rowsMaxHeight: CGFloat = 340

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            rows
            Divider()
            footer
        }
        .frame(width: Self.width)
    }

    /// The height the panel wants as a sheet: header + rows + footer, no more.
    static func height(for monitoring: MonitoringModel) -> CGFloat {
        let rows = min(monitoring.snapshot?.inflight.count ?? 0, 5)
        return min(540, 132 + CGFloat(rows) * 68)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("In flight")
                .font(.headline)
                .foregroundStyle(Theme.primaryText)
            if let count {
                Text("\(count)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: 8)
            Text(scopeName)
                .font(.caption2)
                .foregroundStyle(Theme.tertiaryText)
        }
        .padding(.horizontal, 14)
        .padding(.top, 13)
        .padding(.bottom, 9)
    }

    @ViewBuilder private var rows: some View {
        if let snapshot = monitoring.snapshot {
            let flights = snapshot.inflight.sorted {
                ($0.start ?? .greatestFiniteMagnitude, $0.id)
                    < ($1.start ?? .greatestFiniteMagnitude, $1.id)
            }
            if flights.isEmpty {
                Text(emptyText)
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(flights) { flight in
                            Button { onRequest(flight) } label: {
                                MonitoringInflightRow(flight: flight, now: snapshot.now)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if flight.id != flights.last?.id {
                                Divider().padding(.leading, 14)
                            }
                        }
                    }
                }
                .frame(maxHeight: Self.rowsMaxHeight)
            }
        } else {
            Text("Stats hasn't reported yet.")
                .font(.callout)
                .foregroundStyle(Theme.secondaryText)
                .padding(.horizontal, 14)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var footer: some View {
        VStack(spacing: 7) {
            Text(footerText)
                .font(.caption2)
                .foregroundStyle(Theme.tertiaryText)
            HStack(spacing: 8) {
                Button {
                    dismiss()
                } label: {
                    Text("Close")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    dismiss()
                    onOpenStats()
                } label: {
                    Text("Open Stats")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 11)
    }

    private var count: Int? { monitoring.snapshot?.inflight.count }

    /// A zero only when the trace is current: stale or missing trace can't claim "none".
    private var emptyText: String {
        guard let presentation = monitoring.presentation else {
            return "Stats hasn't reported yet."
        }
        switch presentation.traceState {
        case .live:
            return "No requests in flight."
        case .stale:
            return "Trace is stale; this list may be behind."
        case .down:
            return "Trace is unavailable, so requests in flight can't be read."
        case .unknown:
            return "The service didn't report whether trace is current."
        }
    }

    private var scopeName: String {
        switch monitoring.scope {
        case .all: "All requests"
        case .xunxin: "Xunxin link"
        }
    }

    private var footerText: String {
        var parts = [scopeName]
        if let received = monitoring.snapshotReceivedAt {
            parts.append("Updated \(received.formatted(date: .omitted, time: .standard))")
        }
        return parts.joined(separator: " · ")
    }
}
