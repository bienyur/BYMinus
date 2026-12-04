import SwiftUI
import WidgetKit

@main
struct DailyBlindBoxWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: DailyBlindBoxWidgetSnapshot.kind, provider: DailyBlindBoxProvider()) { entry in
            DailyBlindBoxWidgetView(entry: entry)
        }
        .configurationDisplayName("每日盲盒")
        .description("点按直接整理今天的盲盒")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct DailyBlindBoxEntry: TimelineEntry {
    let date: Date
    let status: DailyBlindBoxWidgetSnapshot.Status
    let language: AppLanguage
}

private struct DailyBlindBoxProvider: TimelineProvider {
    func placeholder(in context: Context) -> DailyBlindBoxEntry {
        DailyBlindBoxEntry(date: .now, status: .remaining(12), language: .system)
    }

    func getSnapshot(in context: Context, completion: @escaping (DailyBlindBoxEntry) -> Void) {
        let snapshot = DailyBlindBoxWidgetSnapshot.read()
        if context.isPreview, snapshot == nil {
            completion(placeholder(in: context))
        } else {
            completion(entry(at: .now, snapshot: snapshot))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DailyBlindBoxEntry>) -> Void) {
        let now = Date()
        let snapshot = DailyBlindBoxWidgetSnapshot.read()
        let nextDay = Calendar.autoupdatingCurrent.dateInterval(of: .day, for: now)?.end
            ?? now.addingTimeInterval(24 * 60 * 60)
        let entries = [entry(at: now, snapshot: snapshot), entry(at: nextDay, snapshot: snapshot)]
        completion(Timeline(entries: entries, policy: .after(nextDay)))
    }

    private func entry(at date: Date, snapshot: DailyBlindBoxWidgetSnapshot?) -> DailyBlindBoxEntry {
        DailyBlindBoxEntry(
            date: date,
            status: snapshot?.status(on: date) ?? .ready,
            language: snapshot.flatMap { AppLanguage(rawValue: $0.language) } ?? .system
        )
    }
}

private struct DailyBlindBoxWidgetView: View {
    let entry: DailyBlindBoxEntry

    @Environment(\.widgetFamily) private var family

    private let graphite = Color(red: 0.067, green: 0.071, blue: 0.086)
    private let citron = Color(red: 0.769, green: 0.937, blue: 0.290)
    private let parchment = Color(red: 0.945, green: 0.949, blue: 0.957)

    var body: some View {
        Group {
            if #available(iOS 17.0, *) {
                layout.containerBackground(graphite, for: .widget)
            } else {
                layout.padding(16).background(graphite)
            }
        }
        .widgetURL(DailyBlindBoxWidgetSnapshot.openURL)
        .accessibilityElement(children: .combine)
    }

    private var layout: some View {
        Group {
            if family == .systemMedium {
                HStack(spacing: 16) {
                    copy
                    Spacer(minLength: 0)
                    giftMark(size: 70)
                        .padding(.trailing, 18)
                }
                .overlay(alignment: .topTrailing) { arrow }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        giftMark(size: 38)
                        Spacer(minLength: 0)
                        arrow
                    }
                    Spacer(minLength: 0)
                    copy
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var copy: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.text("每日盲盒", language: entry.language))
                .font(.system(family == .systemMedium ? .title2 : .headline, design: .rounded).weight(.heavy))
                .foregroundStyle(parchment)
                .lineLimit(2)
                .minimumScaleFactor(0.8)

            Text(statusText)
                .font(.system(.caption, design: .rounded).weight(.medium))
                .foregroundStyle(parchment.opacity(0.73))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
    }

    private var statusText: String {
        switch entry.status {
        case .ready:
            return L10n.text("打开今日盲盒", language: entry.language)
        case .needsAccess:
            return L10n.text("连接相册后打开盲盒", language: entry.language)
        case .remaining(0):
            return L10n.text("今日已开完", language: entry.language)
        case let .remaining(count):
            return String(
                format: L10n.text("剩余 %lld 项", language: entry.language),
                locale: Locale(identifier: entry.language.resolvedIdentifier),
                Int64(count)
            )
        }
    }

    private var arrow: some View {
        Image(systemName: "arrow.up.right")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(citron)
            .widgetAccentable()
            .accessibilityHidden(true)
    }

    private func giftMark(size: CGFloat) -> some View {
        Image(systemName: "gift.fill")
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(citron)
            .frame(width: size, height: size)
            .background(citron.opacity(0.12), in: RoundedRectangle(cornerRadius: size * 0.29))
            .widgetAccentable()
            .accessibilityHidden(true)
    }
}
