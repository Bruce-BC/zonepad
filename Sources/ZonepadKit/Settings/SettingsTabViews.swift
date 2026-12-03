import SwiftUI
import ZonepadCore

/// spec §24.1: one view per tab. Each draws exactly `model.stops(tab)`, in order (the tab order the keyboard follows),
/// in titled sections.
struct SettingsTabView: View {
    @ObservedObject var model: SettingsModel
    let tab: SettingsTab

    var body: some View {
        switch tab {
        case .general: GeneralTab(model: model)
        case .keys: KeysTab(model: model)
        case .layouts: LayoutsTab(model: model)
        case .windowModes: WindowModesTab(model: model)
        case .monitors: MonitorsTab(model: model)
        case .appearance: AppearanceTab(model: model)
        case .advanced: AdvancedTab(model: model)
        case .support: SupportTab(model: model)
        }
    }
}

struct GeneralTab: View {
    @ObservedObject var model: SettingsModel
    var body: some View { SectionedStops(model: model, stops: model.stops(.general)) }
}

struct KeysTab: View {
    @ObservedObject var model: SettingsModel
    var body: some View { SectionedStops(model: model, stops: model.stops(.keys)) }
}

struct LayoutsTab: View {
    @ObservedObject var model: SettingsModel
    var body: some View { SectionedStops(model: model, stops: model.stops(.layouts)) }
}

struct WindowModesTab: View {
    @ObservedObject var model: SettingsModel
    var body: some View { SectionedStops(model: model, stops: model.stops(.windowModes)) }
}

struct MonitorsTab: View {
    @ObservedObject var model: SettingsModel
    var body: some View { SectionedStops(model: model, stops: model.stops(.monitors)) }
}

struct AppearanceTab: View {
    @ObservedObject var model: SettingsModel
    var body: some View { SectionedStops(model: model, stops: model.stops(.appearance)) }
}

struct AdvancedTab: View {
    @ObservedObject var model: SettingsModel
    var body: some View { SectionedStops(model: model, stops: model.stops(.advanced)) }
}

/// §26.6: two buttons (hidden without their link) under the free-app line, and the version and build.
struct SupportTab: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(systemName: "heart.circle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.pink.opacity(0.85))
                VStack(alignment: .leading, spacing: 4) {
                    Text(SettingsText.supportLine).font(.system(size: 13, weight: .medium))
                    Text(SettingsText.versionLine(version: model.environment.version, build: model.environment.buildCommit))
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    HStack(spacing: 6) {  // §29.2: About — the short line and the address (English in every language)
                        Text(SettingsText.copyrightLine()).font(.system(size: 11)).foregroundStyle(.secondary)
                        if let url = SettingsText.copyrightURL { Link(SettingsText.copyrightLink, destination: url).font(.system(size: 11)) }
                    }
                }
            }
            .padding(.horizontal, 12)
            let stops = model.stops(.support)
            if stops.isEmpty {
                Text(SettingsText.supportNoLinks).font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 12)
            } else {
                SectionCard { ForEach(stops, id: \.self) { StopRow(model: model, stop: $0).id($0) } }
            }
        }
    }
}

/// `stops` cut into sections where `SettingsText.section` starts one; each section a card.
struct SectionedStops: View {
    @ObservedObject var model: SettingsModel
    let stops: [SettingsStop]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(Array(Self.sections(stops).enumerated()), id: \.offset) { _, section in
                VStack(alignment: .leading, spacing: 6) {
                    if let title = section.title {
                        Text(SettingsText.sectionHeader(title))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .tracking(0.6)
                            .padding(.leading, 12)
                    }
                    SectionCard { ForEach(section.stops, id: \.self) { StopRow(model: model, stop: $0).id($0) } }
                }
            }
        }
    }

    static func sections(_ stops: [SettingsStop]) -> [(title: String?, stops: [SettingsStop])] {
        var out: [(title: String?, stops: [SettingsStop])] = []
        for stop in stops {
            if let title = SettingsText.section(stop) {
                out.append((title, [stop]))
            } else if out.isEmpty {
                out.append((nil, [stop]))
            } else {
                out[out.count - 1].stops.append(stop)
            }
        }
        return out
    }
}

struct SectionCard<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 2) { content() }
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 1))
    }
}

/// The whole window: the tab bar (`cmd+1…8`), the file's own error, the focused tab, and the key hints.
struct SettingsRootView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(spacing: 0) {
            TabBar(model: model)
            Divider()
            if let e = model.fileError {
                Label(SettingsText.fileError(e), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.08))
            }
            ScrollViewReader { proxy in
                ScrollView {
                    SettingsTabView(model: model, tab: model.tab)
                        .padding(.horizontal, 20).padding(.vertical, 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: model.focusIndex) {
                    if let stop = model.focusedStop { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(stop) } }
                }
            }
            Divider()
            HintBar(model: model)
        }
        .frame(minWidth: 700, minHeight: 560)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct TabBar: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(SettingsTab.allCases.enumerated()), id: \.offset) { i, tab in
                let selected = model.tab == tab
                VStack(spacing: 3) {
                    Image(systemName: SettingsText.tabSymbol(tab)).font(.system(size: 15, weight: .regular)).frame(height: 18)
                    Text(SettingsText.tabTitle(tab)).font(.system(size: 10.5, weight: selected ? .semibold : .regular)).lineLimit(1)
                    Text("⌘\(i + 1)").font(.system(size: 9.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(selected ? Color.accentColor : Color.primary.opacity(0.62))
                }
                .foregroundStyle(selected ? Color.accentColor : Color.primary.opacity(0.75))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? Color.accentColor.opacity(0.12) : .clear))
                .contentShape(Rectangle())
                .onTapGesture { model.select(tab: tab) }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
    }
}

struct HintBar: View {
    @ObservedObject var model: SettingsModel
    static let font = NSFont.systemFont(ofSize: 11)
    /// The narrowest window's room for the hint line (its minimum width less the padding).
    static let width: CGFloat = 700 - 32

    var body: some View {
        // the message on its own line above the keys: a long message never cuts the key hints
        VStack(alignment: .leading, spacing: 3) {
            if let m = model.message {
                Text(m).font(.system(size: 11, weight: .medium))
                    .foregroundStyle(SettingsText.isFailure(m) ? Color.red : Color.secondary)
                    .lineLimit(2).truncationMode(.middle)
            }
            Text(Self.text(for: model)).font(Font(Self.font)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    static func fits(_ hint: String) -> Bool {
        (hint as NSString).size(withAttributes: [.font: font]).width <= width
    }

    static func text(for model: SettingsModel) -> String {
        switch model.interaction {
        case .editingText: return SettingsText.hintEditing
        case .recording: return SettingsText.hintRecording
        case .splitEditor(_, let e): return SettingsText.hintSplit(e.stage)
        case .browsing: break
        }
        let local: String
        var list = false
        switch model.focusedStop {
        case .field(let id)?:
            let kind = SettingsRegistry.entry(id)?.kind
            local = kind.map { SettingsText.hint(for: $0) } ?? ""
            list = kind?.isList ?? false
        case .loginItem?: local = SettingsText.hint(for: .bool)
        case .orderList?: local = SettingsText.hintOrder
        case .button?: local = SettingsText.hintButton
        case nil: local = ""
        }
        let browse = list ? SettingsText.hintBrowseList : SettingsText.hintBrowse
        return local.isEmpty ? browse : local + " · " + browse
    }
}
