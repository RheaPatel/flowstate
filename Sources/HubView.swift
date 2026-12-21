import AppKit
import SwiftUI

// MARK: - Theme

enum FlowTheme {
    static let background = Color(red: 0.984, green: 0.976, blue: 0.961)
    static let sidebar = Color(red: 0.953, green: 0.941, blue: 0.918)
    static let card = Color.white
    static let ink = Color(red: 0.10, green: 0.10, blue: 0.11)
    static let muted = Color(red: 0.42, green: 0.40, blue: 0.38)
    static let faint = Color(red: 0.62, green: 0.60, blue: 0.57)
    static let hairline = Color.black.opacity(0.07)
    static let accent = Color(red: 0.42, green: 0.32, blue: 0.86)
    static let accentSoft = Color(red: 0.93, green: 0.91, blue: 0.99)

    static func display(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }

    static let repositoryURL = URL(string: "https://github.com/RheaPatel/flowstate")!
    static let issuesURL = URL(string: "https://github.com/RheaPatel/flowstate/issues")!
}

// MARK: - Router

final class HubRouter: ObservableObject {
    static let shared = HubRouter()

    enum Section: String, CaseIterable, Identifiable {
        case home, meetings, dictionary, snippets, style

        var id: String { rawValue }

        var title: String {
            switch self {
            case .home: return "Home"
            case .meetings: return "Meetings"
            case .dictionary: return "Dictionary"
            case .snippets: return "Snippets"
            case .style: return "Style"
            }
        }

        var icon: String {
            switch self {
            case .home: return "house"
            case .meetings: return "person.2.wave.2"
            case .dictionary: return "character.book.closed"
            case .snippets: return "scissors"
            case .style: return "paintbrush"
            }
        }
    }

    @Published var section: Section = .home
    @Published var showsSettings = false
    @Published var selectedMeetingID: UUID?
}

// MARK: - Hub

struct HubView: View {
    @EnvironmentObject var appState: AppState
    @ObservedObject private var router = HubRouter.shared

    var body: some View {
        HStack(spacing: 0) {
            HubSidebar()
            Rectangle().fill(FlowTheme.hairline).frame(width: 1)
            ZStack {
                FlowTheme.background
                Group {
                    switch router.section {
                    case .home: HomeView()
                    case .meetings: MeetingsPage()
                    case .dictionary: DictionaryView()
                    case .snippets: SnippetsView()
                    case .style: StyleView()
                    }
                }
                .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .foregroundStyle(FlowTheme.ink)
        .tint(FlowTheme.accent)
        .frame(minWidth: 900, minHeight: 600)
        .sheet(isPresented: $router.showsSettings) {
            SettingsSheet()
                .environmentObject(appState)
        }
    }
}

// MARK: - Sidebar

private struct HubSidebar: View {
    @ObservedObject private var router = HubRouter.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                FlowLogoMark(size: 24)
                Text(AppName.displayName)
                    .font(FlowTheme.display(19, weight: .semibold))
                Text("Free")
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(FlowTheme.accentSoft))
                    .foregroundStyle(FlowTheme.accent)
            }
            .padding(.horizontal, 18)
            .padding(.top, 48)
            .padding(.bottom, 22)

            VStack(spacing: 2) {
                ForEach(HubRouter.Section.allCases) { section in
                    SidebarRow(
                        title: section.title,
                        icon: section.icon,
                        isSelected: router.section == section
                    ) {
                        withAnimation(.easeOut(duration: 0.15)) { router.section = section }
                    }
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            VStack(alignment: .leading, spacing: 8) {
                Text("Free & open source")
                    .font(.system(size: 12, weight: .semibold))
                Text("Runs on your own API key. No subscription, no account, no servers.")
                    .font(.system(size: 11))
                    .foregroundStyle(FlowTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    openURL(FlowTheme.repositoryURL)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "star")
                        Text("Star on GitHub")
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(FlowTheme.ink))
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(FlowTheme.card)
                    .shadow(color: .black.opacity(0.04), radius: 2, y: 1)
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 12)

            VStack(spacing: 2) {
                SidebarRow(title: "Settings", icon: "gearshape", isSelected: false) {
                    router.showsSettings = true
                }
                SidebarRow(title: "Help", icon: "questionmark.circle", isSelected: false) {
                    openURL(FlowTheme.issuesURL)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 14)
        }
        .frame(width: 220)
        .frame(maxHeight: .infinity)
        .background(FlowTheme.sidebar)
    }
}

private struct SidebarRow: View {
    let title: String
    let icon: String
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                Spacer()
            }
            .foregroundStyle(isSelected ? FlowTheme.ink : FlowTheme.ink.opacity(0.75))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? FlowTheme.card : (isHovered ? Color.black.opacity(0.04) : .clear))
                    .shadow(color: .black.opacity(isSelected ? 0.06 : 0), radius: 2, y: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

/// The app's mark: a black pill with a white waveform, echoing the Flow bar.
struct FlowLogoMark: View {
    var size: CGFloat = 24

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(FlowTheme.ink)
            .frame(width: size, height: size)
            .overlay(
                HStack(spacing: size * 0.07) {
                    ForEach([0.35, 0.7, 1.0, 0.6, 0.3], id: \.self) { height in
                        Capsule()
                            .fill(Color.white)
                            .frame(width: size * 0.08, height: size * 0.55 * height)
                    }
                }
            )
    }
}

// MARK: - Page scaffolding

private struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(FlowTheme.display(32))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(FlowTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 16)
            trailing
        }
    }
}

private extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String?) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

private struct PrimaryPillButton: View {
    let title: String
    var icon: String? = "plus"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon) }
                Text(title)
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(FlowTheme.ink))
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }
}

private struct CardContainer<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(FlowTheme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(FlowTheme.hairline, lineWidth: 1)
            )
    }
}

private struct PageScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) { content }
                .frame(maxWidth: 820, alignment: .leading)
                .padding(.horizontal, 44)
                .padding(.top, 52)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Home

private struct HomeView: View {
    @EnvironmentObject var appState: AppState
    @ObservedObject private var router = HubRouter.shared

    private var entries: [HistoryEntry] {
        appState.pipelineHistory.compactMap(HistoryEntry.init)
    }

    var body: some View {
        let allEntries = entries
        let stats = DictationStats(entries: allEntries)

        PageScroll {
            HStack(alignment: .center) {
                Text(greeting)
                    .font(FlowTheme.display(32))
                Spacer(minLength: 16)
                StatsStrip(stats: stats)
            }

            CloudLimitBanner()

            HeroCard(
                keyName: appState.hasEnabledHoldShortcut
                    ? appState.holdShortcut.displayName
                    : appState.toggleShortcut.displayName,
                verb: appState.hasEnabledHoldShortcut ? "Hold" : "Press",
                onCustomize: {
                    appState.selectedSettingsTab = .general
                    router.showsSettings = true
                }
            )

            if allEntries.isEmpty {
                EmptyHistoryView()
            } else {
                ForEach(groupedByDay(allEntries), id: \.day) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(dayTitle(group.day).uppercased())
                            .font(.system(size: 11, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(FlowTheme.faint)
                        CardContainer {
                            ForEach(Array(group.items.enumerated()), id: \.element.id) { index, entry in
                                if index > 0 {
                                    Rectangle().fill(FlowTheme.hairline).frame(height: 1)
                                }
                                HistoryRow(entry: entry) {
                                    appState.deleteHistoryEntry(id: entry.id)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        case 17..<23: return "Good evening"
        default: return "Welcome back"
        }
    }

    private func groupedByDay(_ entries: [HistoryEntry]) -> [(day: Date, items: [HistoryEntry])] {
        let calendar = Calendar.current
        var order: [Date] = []
        var buckets: [Date: [HistoryEntry]] = [:]
        for entry in entries.prefix(300) {
            let day = calendar.startOfDay(for: entry.timestamp)
            if buckets[day] == nil { order.append(day) }
            buckets[day, default: []].append(entry)
        }
        return order.map { ($0, buckets[$0] ?? []) }
    }

    private func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

struct HistoryEntry: Identifiable {
    let id: UUID
    let timestamp: Date
    let text: String
    let isEdit: Bool
    let appName: String?

    init?(_ item: PipelineHistoryItem) {
        let cleaned = item.postProcessedTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = item.rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = cleaned.isEmpty ? raw : cleaned
        guard !text.isEmpty else { return nil }
        id = item.id
        timestamp = item.timestamp
        self.text = text
        isEdit = item.intent != .dictation
        appName = item.contextAppName
    }

    var wordCount: Int {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }
}

struct DictationStats {
    let totalWords: Int
    let streakDays: Int
    let minutesSaved: Int

    init(entries: [HistoryEntry], now: Date = Date(), calendar: Calendar = .current) {
        let words = entries.filter { !$0.isEdit }.reduce(0) { $0 + $1.wordCount }
        totalWords = words
        // Typing averages ~40 wpm; speaking runs ~150 wpm.
        minutesSaved = max(0, Int((Double(words) / 40.0 - Double(words) / 150.0).rounded()))

        let days = Set(entries.map { calendar.startOfDay(for: $0.timestamp) })
        var cursor = calendar.startOfDay(for: now)
        if !days.contains(cursor), let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor) {
            cursor = yesterday
        }
        var streak = 0
        while days.contains(cursor) {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        streakDays = streak
    }
}

private struct StatsStrip: View {
    let stats: DictationStats

    var body: some View {
        HStack(spacing: 0) {
            stat(icon: "flame.fill", color: .orange, value: "\(stats.streakDays)", label: stats.streakDays == 1 ? "day" : "days")
            divider
            stat(icon: "text.word.spacing", color: FlowTheme.accent, value: stats.totalWords.formatted(), label: "words")
            divider
            stat(icon: "clock.fill", color: .teal, value: "\(stats.minutesSaved)", label: "min saved")
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 6)
        .background(Capsule().fill(FlowTheme.card))
        .overlay(Capsule().strokeBorder(FlowTheme.hairline, lineWidth: 1))
    }

    private var divider: some View {
        Rectangle().fill(FlowTheme.hairline).frame(width: 1, height: 14)
    }

    private func stat(icon: String, color: Color, value: String, label: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(color)
            Text(value)
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(FlowTheme.muted)
        }
        .padding(.horizontal, 10)
    }
}

private struct HeroCard: View {
    let keyName: String
    let verb: String
    let onCustomize: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 10) {
                (Text("\(verb) ") + Text(keyName).italic() + Text(" to dictate in any app"))
                    .font(FlowTheme.display(24, weight: .medium))
                    .foregroundStyle(.white)
                Text("Speak naturally. \(AppName.displayName) drops the ums, fixes punctuation and types polished text wherever your cursor is.")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.78))
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: onCustomize) {
                    Text("Customize shortcut")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color.white))
                        .foregroundStyle(FlowTheme.ink)
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
            DemoFlowBar()
        }
        .padding(26)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.16, green: 0.12, blue: 0.30), Color(red: 0.36, green: 0.26, blue: 0.72)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
    }
}

/// A looping, self-running Flow bar used as the hero illustration.
private struct DemoFlowBar: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: false)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let levels: [CGFloat] = (0..<FlowBarState.historyLength).map { i in
                let x = t * 2.3 - Double(i) * 0.45
                return CGFloat(0.25 + 0.55 * abs(sin(x) * cos(x * 0.37)))
            }
            FlowBarWaveform(levels: levels)
                .padding(.horizontal, 16)
                .frame(height: 38)
                .background(Capsule(style: .continuous).fill(Color.black))
                .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
        }
        .padding(.trailing, 8)
    }
}

private struct HistoryRow: View {
    let entry: HistoryEntry
    let onDelete: () -> Void
    @State private var isHovered = false
    @State private var didCopy = false

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            Text(entry.timestamp.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(FlowTheme.faint)
                .frame(width: 66, alignment: .leading)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 5) {
                Text(entry.text)
                    .font(.system(size: 14))
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .lineLimit(6)
                    .fixedSize(horizontal: false, vertical: true)
                if entry.isEdit || entry.appName != nil {
                    HStack(spacing: 6) {
                        if entry.isEdit {
                            Label("Edit", systemImage: "pencil")
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(FlowTheme.accentSoft))
                                .foregroundStyle(FlowTheme.accent)
                        }
                        if let appName = entry.appName, !appName.isEmpty {
                            Text(appName)
                                .font(.system(size: 11))
                                .foregroundStyle(FlowTheme.faint)
                        }
                    }
                }
            }
            Spacer(minLength: 8)

            HStack(spacing: 4) {
                IconButton(icon: didCopy ? "checkmark" : "doc.on.doc", help: "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(entry.text, forType: .string)
                    didCopy = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { didCopy = false }
                }
                IconButton(icon: "trash", help: "Delete", action: onDelete)
            }
            .opacity(isHovered || didCopy ? 1 : 0)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(isHovered ? Color.black.opacity(0.018) : Color.clear)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.text, forType: .string)
            }
            Button("Delete", role: .destructive, action: onDelete)
        }
    }
}

private struct IconButton: View {
    let icon: String
    let help: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundStyle(FlowTheme.muted)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isHovered ? Color.black.opacity(0.06) : .clear)
                )
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { isHovered = $0 }
    }
}

private struct EmptyHistoryView: View {
    var body: some View {
        CardContainer {
            VStack(spacing: 10) {
                Image(systemName: "waveform")
                    .font(.system(size: 26))
                    .foregroundStyle(FlowTheme.accent)
                Text("Your dictations will show up here")
                    .font(FlowTheme.display(18))
                Text("Put your cursor in any text field, hold your shortcut, and start talking.")
                    .font(.system(size: 13))
                    .foregroundStyle(FlowTheme.muted)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 44)
        }
    }
}

// MARK: - Dictionary

private struct DictionaryView: View {
    @EnvironmentObject var appState: AppState
    @State private var isAdding = false
    @State private var newTerm = ""
    @State private var query = ""
    @FocusState private var newTermFocused: Bool

    private var terms: [String] {
        DictionaryTerms.parse(appState.customVocabulary)
    }

    var body: some View {
        let all = terms
        let filtered = query.isEmpty ? all : all.filter { $0.localizedCaseInsensitiveContains(query) }

        PageScroll {
            PageHeader(
                title: "Dictionary",
                subtitle: "Names, jargon and acronyms \(AppName.displayName) should always spell exactly right."
            ) {
                PrimaryPillButton(title: "Add new") {
                    isAdding = true
                    newTermFocused = true
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(FlowTheme.faint)
                TextField("Search", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(FlowTheme.card))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(FlowTheme.hairline))

            if isAdding {
                HStack(spacing: 10) {
                    TextField("e.g. Kubernetes, Siobhan, OKRs", text: $newTerm)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .focused($newTermFocused)
                        .onSubmit(addTerm)
                    Button("Cancel") {
                        isAdding = false
                        newTerm = ""
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(FlowTheme.muted)
                    PrimaryPillButton(title: "Add", icon: nil, action: addTerm)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(FlowTheme.card))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(FlowTheme.accent.opacity(0.5), lineWidth: 1.5))
            }

            if all.isEmpty {
                CardContainer {
                    VStack(spacing: 8) {
                        Image(systemName: "character.book.closed")
                            .font(.system(size: 24))
                            .foregroundStyle(FlowTheme.accent)
                        Text("No words yet")
                            .font(FlowTheme.display(18))
                        Text("Add the words you use that dictation usually gets wrong.")
                            .font(.system(size: 13))
                            .foregroundStyle(FlowTheme.muted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                }
            } else {
                CardContainer {
                    ForEach(Array(filtered.enumerated()), id: \.element) { index, term in
                        if index > 0 {
                            Rectangle().fill(FlowTheme.hairline).frame(height: 1)
                        }
                        TermRow(term: term) { remove(term) }
                    }
                }
            }
        }
    }

    private func addTerm() {
        let trimmed = newTerm.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        appState.customVocabulary = DictionaryTerms.serialize(terms + DictionaryTerms.parse(trimmed))
        newTerm = ""
        newTermFocused = true
    }

    private func remove(_ term: String) {
        appState.customVocabulary = DictionaryTerms.serialize(terms.filter { $0 != term })
    }
}

enum DictionaryTerms {
    /// Mirrors the separators the cleanup prompt understands (newline, comma, semicolon).
    static func parse(_ raw: String) -> [String] {
        var seen = Set<String>()
        return raw
            .split(whereSeparator: { $0 == "\n" || $0 == "," || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    static func serialize(_ terms: [String]) -> String {
        parse(terms.joined(separator: "\n")).joined(separator: "\n")
    }
}

private struct TermRow: View {
    let term: String
    let onDelete: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack {
            Text(term)
                .font(.system(size: 14))
            Spacer()
            IconButton(icon: "trash", help: "Remove", action: onDelete)
                .opacity(isHovered ? 1 : 0)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}

// MARK: - Snippets

private struct SnippetsView: View {
    @EnvironmentObject var appState: AppState
    @State private var showsEditor = false
    @State private var editingMacro: VoiceMacro?

    var body: some View {
        PageScroll {
            PageHeader(
                title: "Snippets",
                subtitle: "Say a trigger phrase and \(AppName.displayName) pastes the full text instantly. Great for links, addresses and replies you send all the time."
            ) {
                PrimaryPillButton(title: "Add new") {
                    editingMacro = nil
                    showsEditor = true
                }
            }

            if appState.voiceMacros.isEmpty {
                CardContainer {
                    VStack(spacing: 8) {
                        Image(systemName: "scissors")
                            .font(.system(size: 24))
                            .foregroundStyle(FlowTheme.accent)
                        Text("No snippets yet")
                            .font(FlowTheme.display(18))
                        Text("Try one like “my calendar link” → https://cal.com/you")
                            .font(.system(size: 13))
                            .foregroundStyle(FlowTheme.muted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                }
            } else {
                CardContainer {
                    ForEach(Array(appState.voiceMacros.enumerated()), id: \.element.id) { index, macro in
                        if index > 0 {
                            Rectangle().fill(FlowTheme.hairline).frame(height: 1)
                        }
                        SnippetRow(
                            macro: macro,
                            onEdit: {
                                editingMacro = macro
                                showsEditor = true
                            },
                            onDelete: {
                                appState.voiceMacros.removeAll { $0.id == macro.id }
                            }
                        )
                    }
                }
            }
        }
        .sheet(isPresented: $showsEditor, onDismiss: { editingMacro = nil }) {
            VoiceMacroEditorView(isPresented: $showsEditor, macro: $editingMacro)
                .environmentObject(appState)
        }
    }
}

private struct SnippetRow: View {
    let macro: VoiceMacro
    let onEdit: () -> Void
    let onDelete: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text("“\(macro.command)”")
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 200, alignment: .leading)
            Image(systemName: "arrow.right")
                .font(.system(size: 11))
                .foregroundStyle(FlowTheme.faint)
                .padding(.top, 3)
            Text(macro.payload)
                .font(.system(size: 13))
                .foregroundStyle(FlowTheme.muted)
                .lineLimit(3)
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                IconButton(icon: "pencil", help: "Edit", action: onEdit)
                IconButton(icon: "trash", help: "Delete", action: onDelete)
            }
            .opacity(isHovered ? 1 : 0)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(count: 2, perform: onEdit)
    }
}

// MARK: - Style

private struct StyleView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(
                title: "Style",
                subtitle: "Shape how \(AppName.displayName) cleans up what you say: tone, formatting and the instructions it follows."
            )
            .frame(maxWidth: 820, alignment: .leading)
            .padding(.horizontal, 44)
            .padding(.top, 52)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity)

            PromptsSettingsView()
                .frame(maxWidth: 860)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Settings sheet

private struct SettingsSheet: View {
    @ObservedObject private var router = HubRouter.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Settings")
                    .font(FlowTheme.display(20, weight: .medium))
                Spacer()
                Button("Done") { router.showsSettings = false }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            Divider()
            SettingsView()
        }
        .frame(width: 880, height: 640)
    }
}
