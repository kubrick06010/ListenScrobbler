import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ListenBrainzAccountSetupPanel: View {
    let connectionSummary: String
    let connectedUsername: String?
    let hasError: Bool
    var showOnboarding: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image("ListenPulse")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 38, height: 38)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text("ListenBrainz Setup")
                        .font(.custom("Avenir Next Demi Bold", size: 18))
                    Text("A guided setup path for the open music identity ListenScrobbler uses across submissions, charts, and diagnostics.")
                        .font(.custom("Avenir Next Regular", size: 13))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Label(statusLabel, systemImage: statusSymbol)
                    .font(.custom("Avenir Next Demi Bold", size: 12))
                    .foregroundStyle(hasError ? .red : .secondary)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 12)], alignment: .leading, spacing: 12) {
                ForEach(ListenBrainzSetupGuide.steps) { step in
                    ListenBrainzSetupStepTile(step: step)
                }
            }

            HStack(spacing: 10) {
                if let showOnboarding {
                    Button {
                        showOnboarding()
                    } label: {
                        Label("Open Music Setup", systemImage: "sparkles")
                    }
                }

                Link(destination: ListenBrainzSetupGuide.musicBrainzSignupURL) {
                    Label("Create Account", systemImage: "person.crop.circle.badge.plus")
                }

                Link(destination: ListenBrainzSetupGuide.tokenURL) {
                    Label("Open Token", systemImage: "key")
                }

                Link(destination: ListenBrainzSetupGuide.addDataURL) {
                    Label("Add Data", systemImage: "arrow.down.doc")
                }
            }
            .buttonStyle(.bordered)
            .font(.custom("Avenir Next Medium", size: 12))
        }
        .appPanelStyle()
    }

    private var statusLabel: String {
        if let connectedUsername, !connectedUsername.isEmpty {
            return connectedUsername
        }
        return connectionSummary
    }

    private var statusSymbol: String {
        if hasError {
            return "exclamationmark.triangle"
        }
        if connectedUsername != nil {
            return "checkmark.seal"
        }
        return "person.badge.key"
    }
}

struct ListenBrainzSetupStepTile: View {
    let step: ListenBrainzSetupStep

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: step.symbolName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color(red: 0.83, green: 0.06, blue: 0.09))
                    .frame(width: 24, height: 24)

                VStack(alignment: .leading, spacing: 3) {
                    Text(step.title)
                        .font(.custom("Avenir Next Demi Bold", size: 13))
                    Text(step.detail)
                        .font(.custom("Avenir Next Regular", size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let actionTitle = step.actionTitle, let actionURL = step.actionURL {
                Link(destination: actionURL) {
                    Label(actionTitle, systemImage: "arrow.up.right")
                }
                .font(.custom("Avenir Next Medium", size: 12))
                .buttonStyle(.bordered)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct ListenBrainzNumberedSetupStepTile: View {
    let index: Int
    let step: ListenBrainzSetupStep

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: step.symbolName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color(red: 0.83, green: 0.06, blue: 0.09))
                .overlay(alignment: .bottomTrailing) {
                    Text("\(index)")
                        .font(.custom("Avenir Next Demi Bold", size: 9))
                        .foregroundStyle(.white)
                        .frame(width: 16, height: 16)
                        .background(Color(red: 0.83, green: 0.06, blue: 0.09), in: Circle())
                        .offset(x: 7, y: 7)
                }
                .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 3) {
                Text(step.title)
                    .font(.custom("Avenir Next Demi Bold", size: 13))
                Text(step.detail)
                    .font(.custom("Avenir Next Regular", size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let actionTitle = step.actionTitle, let actionURL = step.actionURL {
                    Link(destination: actionURL) {
                        Label(actionTitle, systemImage: "arrow.up.right")
                    }
                    .font(.custom("Avenir Next Medium", size: 12))
                    .buttonStyle(.bordered)
                    .padding(.top, 4)
                }
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
