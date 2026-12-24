import ListenScrobblerCore
import SwiftUI
import WidgetKit

private enum ListenScrobblerWidgetKind {
    static let status = "ListenScrobblerStatusWidget"
    static let recentListen = "ListenScrobblerRecentListenWidget"
    static let discovery = "ListenScrobblerDiscoveryWidget"
}

private enum WidgetLocalization {
    static var selectedLanguage: AppLanguage { AppLanguageStore.shared.load() }
    static var locale: Locale { AppLocalization.resolveEffectiveLocale(store: .shared) }

    static func string(_ resource: LocalizedStringResource) -> String {
        AppLocalization.string(resource, language: selectedLanguage)
    }
}

private struct ListenScrobblerWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: MobileWidgetSnapshot
}

private struct ListenScrobblerWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> ListenScrobblerWidgetEntry {
        ListenScrobblerWidgetEntry(date: .now, snapshot: .empty)
    }

    func getSnapshot(in context: Context, completion: @escaping (ListenScrobblerWidgetEntry) -> Void) {
        completion(ListenScrobblerWidgetEntry(date: .now, snapshot: MobileWidgetSnapshotStore().load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ListenScrobblerWidgetEntry>) -> Void) {
        let entry = ListenScrobblerWidgetEntry(date: .now, snapshot: MobileWidgetSnapshotStore().load())
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(15 * 60))))
    }
}

struct ListenScrobblerStatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: ListenScrobblerWidgetKind.status,
            provider: ListenScrobblerWidgetProvider()
        ) { entry in
            ListenScrobblerStatusWidgetView(snapshot: entry.snapshot)
                .environment(\.locale, WidgetLocalization.locale)
        }
        .configurationDisplayName("ListenScrobbler Status")
        .description("Show ListenBrainz connection state and queued mobile listens.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct ListenScrobblerRecentListenWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: ListenScrobblerWidgetKind.recentListen,
            provider: ListenScrobblerWidgetProvider()
        ) { entry in
            ListenScrobblerRecentListenWidgetView(snapshot: entry.snapshot)
                .environment(\.locale, WidgetLocalization.locale)
        }
        .configurationDisplayName("Recent Listen")
        .description("Show the latest ListenBrainz listen captured by ListenScrobbler.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct ListenScrobblerDiscoveryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: ListenScrobblerWidgetKind.discovery,
            provider: ListenScrobblerWidgetProvider()
        ) { entry in
            ListenScrobblerDiscoveryWidgetView(snapshot: entry.snapshot)
                .environment(\.locale, WidgetLocalization.locale)
        }
        .configurationDisplayName("Open Discovery")
        .description("Show the current pin or first ListenBrainz recommendation.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct ListenScrobblerWidgets: WidgetBundle {
    var body: some Widget {
        ListenScrobblerStatusWidget()
        ListenScrobblerRecentListenWidget()
        ListenScrobblerDiscoveryWidget()
    }
}

private struct ListenScrobblerStatusWidgetView: View {
    let snapshot: MobileWidgetSnapshot

    var body: some View {
        WidgetPanel {
            WidgetHeader(title: "ListenScrobbler", imageName: "ListenPulse")

            Spacer(minLength: 6)

            Text(snapshot.username ?? "ListenBrainz")
                .font(.headline)
                .lineLimit(1)

            Text(localizedConnectionStatus)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            Spacer(minLength: 6)

            Label("\(snapshot.pendingCount) pending", systemImage: pendingSymbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(snapshot.pendingCount > 0 ? .orange : .secondary)
                .lineLimit(1)

            WidgetUpdatedFooter(updatedAt: snapshot.updatedAt)
        }
    }

    private var pendingSymbol: String {
        snapshot.pendingCount > 0 ? "tray.full" : "checkmark.circle"
    }

    private var localizedConnectionStatus: String {
        switch snapshot.connectionState {
        case .requiresAppOpen:
            return WidgetLocalization.string("Open ListenScrobbler to connect ListenBrainz")
        case .disconnected:
            return WidgetLocalization.string("Connect ListenBrainz")
        case .connected:
            guard let username = snapshot.username else {
                return WidgetLocalization.string("Connected to ListenBrainz")
            }
            return WidgetLocalization.string("\(username) on ListenBrainz")
        case .loading:
            return WidgetLocalization.string("Loading ListenBrainz")
        case .failed, nil:
            // Failed responses and snapshots written by older versions carry a
            // displayable fallback because their server message is not a stable
            // localization key.
            return snapshot.connectionStatus
        }
    }
}

private struct ListenScrobblerRecentListenWidgetView: View {
    let snapshot: MobileWidgetSnapshot

    var body: some View {
        WidgetPanel {
            WidgetHeader(title: "Recent Listen", imageName: "OpenGraph")

            Spacer(minLength: 6)

            if let listen = snapshot.recentListen {
                Text(listen.trackName)
                    .font(.headline)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)

                Text(listen.artistName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if let listenedAt = listen.listenedAt {
                    Text(listenedAt, style: .relative)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            } else {
                EmptyWidgetState(
                    title: "No recent listen",
                    detail: "Refresh ListenScrobbler to update ListenBrainz."
                )
            }

            WidgetUpdatedFooter(updatedAt: snapshot.updatedAt)
        }
    }
}

private struct ListenScrobblerDiscoveryWidgetView: View {
    let snapshot: MobileWidgetSnapshot

    var body: some View {
        WidgetPanel {
            WidgetHeader(title: "Discovery", imageName: "DiscoveryRadio")

            Spacer(minLength: 6)

            if let pin = snapshot.currentPin {
                Text("Pinned")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(pin.trackName)
                    .font(.headline)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Text(pin.artistName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if let recommendation = snapshot.recommendation {
                Text("Recommended")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(recommendation.title)
                    .font(.headline)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                if let artistName = recommendation.artistName {
                    Text(artistName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else {
                EmptyWidgetState(
                    title: "No discovery yet",
                    detail: "Refresh recommendations in ListenScrobbler."
                )
            }

            WidgetUpdatedFooter(updatedAt: snapshot.updatedAt)
        }
    }
}

private struct WidgetPanel<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) {
            WidgetPanelBackground()
        }
    }
}

/// The text adapts to dark mode, so the background has to as well.
private struct WidgetPanelBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        colorScheme == .dark
            ? Color(red: 0.13, green: 0.12, blue: 0.09)
            : Color(red: 1.0, green: 0.996, blue: 0.86)
    }
}

private struct WidgetHeader: View {
    let title: LocalizedStringKey
    let imageName: String

    var body: some View {
        HStack(spacing: 8) {
            Image(imageName)
                .resizable()
                .scaledToFit()
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)

            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

private struct EmptyWidgetState: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.headline)
                .lineLimit(2)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
        }
    }
}

private struct WidgetUpdatedFooter: View {
    let updatedAt: Date

    var body: some View {
        if updatedAt > .distantPast {
            Spacer(minLength: 4)

            Text("Updated \(updatedAt, style: .relative)")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }
}

#Preview("Recent Listen", as: .systemSmall) {
    ListenScrobblerRecentListenWidget()
} timeline: {
    ListenScrobblerWidgetEntry(
        date: .now,
        snapshot: MobileWidgetSnapshot(
            connectionStatus: "open-user on ListenBrainz",
            username: "open-user",
            recentListen: MobileWidgetListen(
                trackName: "Sketch for Summer",
                artistName: "The Durutti Column",
                releaseName: "The Return of the Durutti Column",
                listenedAt: .now.addingTimeInterval(-600)
            ),
            currentPin: nil,
            recommendation: nil,
            pendingCount: 0,
            updatedAt: .now
        )
    )
}
