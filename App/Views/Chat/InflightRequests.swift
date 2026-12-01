import HermesKit
import SwiftUI

/// The composer's in-flight entry (`docs/monitoring.md`): a count in the row above the composer,
/// beside the Inspector's pill, and the list of requests it opens.
struct InflightChip: View {
    let monitoring: MonitoringModel
    let action: () -> Void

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
            .glassEffect(.regular.interactive(), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("In flight: \(countText)"))
        .accessibilityHint(Text("Shows the requests in flight"))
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

/// What the chip opens: every request in flight, in Stats' order, each opening its own details.
struct InflightRequestsSheet: View {
    let monitoring: MonitoringModel
    let onOpenStats: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selected: MonitoringFlight?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    content
                }
            }
            #if os(iOS)
            .listStyle(.insetGrouped)
            #else
            .listStyle(.inset)
            #endif
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .safeAreaInset(edge: .bottom) {
                footer
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #endif
        .sheet(item: $selected) { flight in
            MonitoringRequestDetailView(
                flight: flight, timezone: monitoring.snapshot?.timezone ?? "+00:00"
            )
        }
    }

    /// The range and age, then the two ways out: both stay under the list, never behind it.
    private var footer: some View {
        VStack(spacing: 8) {
            Text(footerText)
                .font(.caption2)
                .foregroundStyle(Theme.tertiaryText)
            actions
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .background(.bar)
    }

    private var count: Int? { monitoring.snapshot?.inflight.count }

    private var title: String {
        guard let count else { return "In flight" }
        return "In flight · \(count)"
    }

    /// The two ways out, at the bottom as the sketch had them.
    private var actions: some View {
        HStack(spacing: 10) {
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
        .controlSize(.large)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    @ViewBuilder private var content: some View {
        if let snapshot = monitoring.snapshot {
            let flights = snapshot.inflight.sorted {
                ($0.start ?? .greatestFiniteMagnitude, $0.id)
                    < ($1.start ?? .greatestFiniteMagnitude, $1.id)
            }
            if flights.isEmpty {
                Text(emptyText)
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryText)
            } else {
                ForEach(flights) { flight in
                    Button { selected = flight } label: {
                        MonitoringInflightRow(flight: flight, now: snapshot.now)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        } else {
            Text("Stats hasn't reported yet.")
                .font(.callout)
                .foregroundStyle(Theme.secondaryText)
        }
    }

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
