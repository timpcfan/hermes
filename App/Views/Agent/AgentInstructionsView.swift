import HermesKit
import SwiftUI

/// View Agent → Instructions (`AGENT-DESIGN.md` §1.3 & §3 #2): Phase 1 read-only view of the
/// profile's `SOUL.md` system instructions, with a button to edit in Hermes Web via Slice D's
/// server-web bridge.
struct AgentInstructionsView: View {
    let model: AgentOverviewModel
    let onOpenInHermesWeb: () -> Void

    private var trimmedSoul: String {
        model.soulText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    var body: some View {
        Form {
            Section {
                if !model.hasLoadedSoul && model.isOnline {
                    SkeletonRows(count: 3)
                } else if !trimmedSoul.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(trimmedSoul)
                            .font(Theme.Typography.code)
                            .foregroundStyle(Theme.primaryText)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        HStack {
                            Text("\(trimmedSoul.count.formatted()) characters")
                                .font(.caption)
                                .foregroundStyle(Theme.tertiaryText)
                            Spacer()
                            Button("Copy", systemImage: "doc.on.doc") {
                                Pasteboard.copy(trimmedSoul)
                            }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 4)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Using default instructions")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.primaryText)
                        if let role = model.bot?.role, !role.isEmpty {
                            Text("Role summary: \(role)")
                                .font(.footnote)
                                .foregroundStyle(Theme.secondaryText)
                        } else {
                            Text("No custom SOUL.md is set for \(model.title) yet.")
                                .font(.footnote)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("SOUL.md")
            } footer: {
                Text("Read-only preview for \(model.title). Editing SOUL.md opens in Hermes Web.")
            }

            Section {
                Button {
                    onOpenInHermesWeb()
                } label: {
                    HStack {
                        Label("Edit in Hermes Web", systemImage: "arrow.up.right.square")
                        Spacer()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Instructions")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            if !model.hasLoadedSoul {
                await model.loadInstructions()
            }
        }
        .refreshable {
            await model.loadInstructions()
        }
    }
}
