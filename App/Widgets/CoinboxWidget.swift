import SharedUI
import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct Provider: TimelineProvider {
    func placeholder(in _: Context) -> Entry { Entry(date: Date(), snapshot: .placeholder) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: Date(), snapshot: context.isPreview ? .placeholder : WidgetSnapshot.read())) }
    func getTimeline(in _: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        // The app asks for a reload after every sync; this is only the fallback.
        completion(Timeline(entries: [Entry(date: Date(), snapshot: WidgetSnapshot.read())], policy: .after(Date().addingTimeInterval(30 * 60))))
    }
}

/// The app icon's plate, from the Coinbox theme's plate colours: midnight tile, brass, cream figures, vermilion for trouble.
private extension ThemeExtra {
    static let brass = ThemeExtra("brass")
    static let bone = ThemeExtra("bone")
    static let ember = ThemeExtra("ember")
    static let muted = ThemeExtra("plateMuted")
}

struct WidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: Entry

    var body: some View {
        Group {
            if let s = entry.snapshot { content(s) } else { Text("Open Coinbox to set up").textRole(.footnote).foregroundStyle(ThemeExtra.muted) }
        }
        // `.themeOnly`, not `.sharedTheme`: that would paint the app's screen ground over the plate.
        .themeOnly(.coinbox)
        .containerBackground(SharedTheme.coinbox.color(extra: "plateInk"), for: .widget)
    }

    @ViewBuilder private func content(_ s: WidgetSnapshot) -> some View {
        if family == .systemSmall {
            summary(s).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .top, spacing: Space.l) {
                summary(s)
                VStack(alignment: .leading, spacing: Space.s) {
                    if s.lines.isEmpty { Text("Pin categories in the app").textRole(.footnote).foregroundStyle(ThemeExtra.muted) }
                    ForEach(s.lines.prefix(4), id: \.name) { l in
                        HStack {
                            Text(l.name).textRole(.footnote).foregroundStyle(ThemeExtra.bone).lineLimit(1)
                            Spacer()
                            Text(WidgetSnapshot.dollars(l.available)).textRole(.figureFootnote).fontWeight(.semibold).foregroundStyle(l.overspent ? ThemeExtra.ember : ThemeExtra.bone)
                        }
                    }
                }.frame(maxWidth: .infinity)
            }
        }
    }

    /// Ready to Assign over the runway: the whole small widget, and the medium one's left column.
    private func summary(_ s: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text("Ready to Assign").textRole(.fine).foregroundStyle(ThemeExtra.muted)
            Text(WidgetSnapshot.dollars(s.readyToAssign)).textRole(.figureLarge).fontWeight(.bold)
                .foregroundStyle(s.readyToAssign < 0 ? ThemeExtra.ember : ThemeExtra.bone).minimumScaleFactor(0.6).lineLimit(1)
            Spacer(minLength: Space.xxs)
            Text("Runway").textRole(.fine).foregroundStyle(ThemeExtra.muted)
            Text(s.runwayMonths.map { String(format: "%.1f months", $0) } ?? "no targets").textRole(.headline).foregroundStyle(ThemeExtra.brass)
        }
    }
}

@main
struct CoinboxWidget: Widget {
    init() { SharedTheme.appDefault = .coinbox }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CoinboxWidget", provider: Provider()) { WidgetView(entry: $0) }
            .configurationDisplayName("Coinbox")
            .description("Ready to Assign, runway, and the categories you pin.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
