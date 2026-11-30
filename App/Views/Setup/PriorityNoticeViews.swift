import HermesKit
import SwiftUI

// Hermes at background priority on its Mac, said beyond Settings → Setup (`docs/setup.md` §4.17):
// on the result of an update or restart the app ran, which is what writes the gateway's plist
// again.

extension SetupConfirmation {
    /// Run at Full Priority asks first: replies in progress stop.
    static var runAtFullPriority: SetupConfirmation {
        SetupConfirmation(
            title: String(localized: "Run Hermes at full priority?"),
            message: String(localized: "Hermes's services on this Mac restart to run like apps do, so a busy Mac no longer slows them down. Replies in progress stop; the app reconnects by itself."),
            action: String(localized: "Run at Full Priority")
        )
    }
}

/// Under an update's or restart's result: it put Hermes at background priority, in one line with
/// Run at Full Priority… on the gateway's own Mac, or with the Terminal steps anywhere else. What
/// it means is the confirmation's and the line's help.
struct PriorityResetView: View {
    let notice: PriorityNotice
    let setup: SetupCenter?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                // Not a Label: in a Form row its icon takes the list's icon size.
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.warning)
                    .accessibilityHidden(true)
                Text(notice.headline)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(notice.detail + " " + PriorityNotice.cause)
                    .accessibilityHint(notice.detail)
                #if os(macOS)
                if notice.canFixHere, let setup {
                    Spacer(minLength: 8)
                    RunAtFullPriorityButton(setup: setup)
                        .fixedSize()
                }
                #endif
            }
            if !notice.steps.isEmpty {
                SetupSteps(steps: notice.steps)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// Under an update's or restart's result: the app put the gateway back at full priority by itself
/// (`docs/setup.md` §4.17), or is doing so.
struct PriorityRestoreView: View {
    let restore: GatewayJob.PriorityRestore

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            switch restore {
            case .restoring:
                Spinner()
                    .accessibilityHidden(true)
                Text("Putting Hermes back at full priority")
            case .restored:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Theme.success)
                    .accessibilityHidden(true)
                Text("Put Hermes back at full priority, as it was")
            }
        }
        .font(.footnote)
        .foregroundStyle(Theme.secondaryText)
        .accessibilityElement(children: .combine)
    }
}

#if os(macOS)
/// Run at Full Priority…, with the same confirmation as Settings → Setup → Priority, and what it's
/// doing while Hermes's services restart.
struct RunAtFullPriorityButton: View {
    let setup: SetupCenter
    @State private var confirming = false

    var body: some View {
        if setup.isRaisingPriority {
            Label {
                Text("Restarting Hermes's services")
            } icon: {
                Spinner()
            }
            .font(.footnote)
            .foregroundStyle(Theme.secondaryText)
        } else {
            let confirmation = SetupConfirmation.runAtFullPriority
            Button("Run at Full Priority…") { confirming = true }
                .cardButton()
                .controlSize(.small)
                .confirmationDialog(confirmation.title, isPresented: $confirming, titleVisibility: .visible) {
                    Button(confirmation.action) { setup.runAtFullPriority() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text(confirmation.message)
                }
        }
    }
}
#endif
