import SwiftUI
import ZonepadCore

/// One focus stop of the settings window: title, help, notes and its control. Focus is the model's (tab order,
/// §24.3) — the row only draws it; a click focuses the row and works the control too.
struct StopRow: View {
    @ObservedObject var model: SettingsModel
    let stop: SettingsStop

    private var focused: Bool { model.focusedStop == stop }
    private var entry: SettingEntry? { if case .field(let id) = stop { return SettingsRegistry.entry(id) }; return nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title).font(.system(size: 13, weight: .medium))
                        if let e = entry, !isWide, model.value(e.id) != e.defaultValue { ChangedBadge() }
                    }
                    Text(help)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let id = entry?.id, let note = model.overrideNote(id) {
                        Label(note, systemImage: "exclamationmark.circle")
                            .font(.system(size: 11)).foregroundStyle(.orange)
                    }
                    if let e = model.fieldErrors[stop] {
                        Label("\(e.code.rawValue): \(e.message)", systemImage: "xmark.octagon")
                            .font(.system(size: 11)).foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                if !isWide { control }
            }
            if isWide { control }
        }
        .padding(.vertical, 9).padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(focused ? Color.accentColor.opacity(0.10) : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(focused ? Color.accentColor.opacity(0.75) : Color.clear, lineWidth: 1.5))
        .contentShape(Rectangle())
        .onTapGesture { model.focus(stop) }
    }

    private var title: String {
        switch stop {
        case .field: return entry?.title ?? ""
        case .loginItem: return SettingsText.loginItemTitle
        case .orderList: return SettingsText.orderListTitle
        case .button(let b): return SettingsText.buttonTitle(b)
        }
    }

    private var help: String {
        switch stop {
        case .field: return entry?.help ?? ""
        case .loginItem: return SettingsText.loginItemHelp
        case .orderList: return model.orderLocked ? SettingsText.orderLockedHelp : SettingsText.orderListHelp
        case .button(let b): return SettingsText.buttonHelp(b)
        }
    }

    /// Lists and editors take the row's full width under the title.
    private var isWide: Bool {
        if stop == .orderList { return true }
        guard let kind = entry?.kind else { return false }
        switch kind {
        case .addressList, .modeMap, .presetTables: return true
        default: return false
        }
    }

    @ViewBuilder private var control: some View {
        switch stop {
        case .loginItem:
            SwitchControl(on: model.environment.loginItemEnabled()) { model.focus(stop); model.handle(.space) }
        case .orderList:
            MonitorsOrderView(model: model, focused: focused)
        case .button(let b):
            ButtonControl(title: SettingsText.buttonLabel(b), focused: focused) { model.focus(stop); model.press(b) }
        case .field(let id):
            if let e = entry { FieldControl(model: model, entry: e, id: id, focused: focused) }
        }
    }
}

/// The control of a registry field, by its kind.
struct FieldControl: View {
    @ObservedObject var model: SettingsModel
    let entry: SettingEntry
    let id: String
    let focused: Bool

    private var value: SettingValue { model.value(id) }
    private var editing: Bool { model.interaction == .editingText(.field(id)) }
    private var recording: [String]? {
        if case .recording(let rid, let keys) = model.interaction, rid == id { return keys }
        return nil
    }

    var body: some View {
        switch entry.kind {
        case .bool:
            SwitchControl(on: value == .bool(true)) { model.focus(.field(id)); model.handle(.space) }
        case .choice(let choices):
            ChoiceChips(choices: choices, selected: textValue) { model.focus(.field(id)); model.set(id, .text($0)) }
        case .monitorOrder:
            ChoiceChips(choices: SettingsModel.orderChoices + (textValue == "uuids" ? ["uuids"] : []), selected: textValue) {
                model.focus(.field(id)); if $0 != "uuids" { model.set(id, .text($0)) }
            }
        case .int, .double:
            if editing { TextEntry(model: model, width: 90) } else { NumberStepper(text: numberText, focused: focused) }
        case .chord:
            KeyRecorderField(content: .chord(textValue), recording: recording, prompt: SettingsText.pressChord)
        case .key:
            KeyRecorderField(content: .chord(textValue), recording: recording, prompt: SettingsText.pressKey)
        case .keyList(let count):
            KeyRecorderField(content: .keys(listValue), recording: recording,
                             prompt: SettingsText.pressKeys(recording?.count ?? 0, of: count), labels: SettingsText.directionNames)
        case .text:
            if editing { TextEntry(model: model, width: 220) } else { ValueText(text: textValue) }
        case .chordList:
            if editing { TextEntry(model: model, width: 260) } else {
                HStack(spacing: 6) {
                    if listValue.isEmpty { OffLabel() }
                    ForEach(listValue, id: \.self) { KeyRecorderField(content: .chord($0), recording: nil, prompt: "") }
                }
            }
        case .addressList:
            FavoritesList(model: model, focused: focused)
        case .modeMap:
            PerMonitorList(model: model, focused: focused)
        case .presetTables:
            LayoutsEditorView(model: model, focused: focused)
        case .alias:
            EmptyView()
        }
    }

    private var textValue: String { if case .text(let s) = value { return s }; return "" }
    private var listValue: [String] { if case .list(let l) = value { return l }; return [] }
    private var numberText: String {
        switch value {
        case .int(let n): return String(n)
        case .double(let d): return ConfigEditor.number(d)
        default: return ""
        }
    }
}

// MARK: - controls (drawn, not AppKit controls: the model owns focus and keys)

struct SwitchControl: View {
    let on: Bool
    let action: () -> Void
    var body: some View {
        ZStack(alignment: on ? .trailing : .leading) {
            Capsule().fill(on ? Color.accentColor : Color.primary.opacity(0.15)).frame(width: 36, height: 21)
            Circle().fill(.white).shadow(color: .black.opacity(0.25), radius: 1, y: 0.5).frame(width: 17, height: 17).padding(2)
        }
        .animation(.easeOut(duration: 0.12), value: on)
        .onTapGesture(perform: action)
    }
}

struct ChoiceChips: View {
    let choices: [String]
    let selected: String
    let pick: (String) -> Void
    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices, id: \.self) { c in
                Text(SettingsText.choiceTitle(c))
                    .font(.system(size: 12, weight: c == selected ? .semibold : .regular))
                    .foregroundStyle(c == selected ? Color.white : Color.primary)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(c == selected ? Color.accentColor : Color.clear))
                    .contentShape(Rectangle())
                    .onTapGesture { pick(c) }
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
    }
}

struct NumberStepper: View {
    let text: String
    let focused: Bool
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                .opacity(focused ? 1 : 0.35)
            Text(text).font(.system(size: 13, weight: .medium).monospacedDigit()).frame(minWidth: 48)
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                .opacity(focused ? 1 : 0.35)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06)))
    }
}

struct ValueText: View {
    let text: String
    var body: some View {
        Text(text.isEmpty ? "—" : text)
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(text.isEmpty ? .tertiary : .primary)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06)))
    }
}

struct ButtonControl: View {
    let title: String
    let focused: Bool
    let action: () -> Void
    var body: some View {
        Text(title)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(focused ? Color.white : Color.primary)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(focused ? Color.accentColor : Color.primary.opacity(0.08)))
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
    }
}

/// The text field of `.editingText`: it takes the typing; return / esc / tab are the window's (the model's).
struct TextEntry: View {
    @ObservedObject var model: SettingsModel
    var width: CGFloat
    var placeholder = ""
    @FocusState private var focused: Bool
    var body: some View {
        TextField(placeholder, text: $model.text)
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12, design: .monospaced))
            .frame(width: width)
            .focused($focused)
            .onAppear { DispatchQueue.main.async { focused = true } }
    }
}

struct ChangedBadge: View {
    var body: some View {
        Text(SettingsText.setMarker)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
    }
}

// MARK: - lists

/// Favourites (`[favorites] list`): ↑ ↓ (w s) select, ⌥↑↓ move, delete remove, return edit / add.
struct FavoritesList: View {
    @ObservedObject var model: SettingsModel
    let focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(model.favorites.enumerated()), id: \.offset) { i, address in
                row(i, selected: focused && model.favoriteIndex == i) {
                    if model.interaction == .editingText(.favorite(i)) {
                        TextEntry(model: model, width: 200, placeholder: SettingsText.favoritePlaceholder)
                    } else {
                        Text("\(i + 1)").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary).frame(width: 18)
                        Text(address).font(.system(size: 12, design: .monospaced))
                    }
                }
            }
            row(model.favorites.count, selected: focused && model.favoriteIndex == model.favorites.count) {
                if model.interaction == .editingText(.favorite(nil)) {
                    TextEntry(model: model, width: 200, placeholder: SettingsText.favoritePlaceholder)
                } else {
                    Image(systemName: "plus").font(.system(size: 10, weight: .semibold)).frame(width: 18)
                    Text(SettingsText.addFavorite).font(.system(size: 12))
                }
            }
            .foregroundStyle(.secondary)
        }
    }

    private func row<C: View>(_ i: Int, selected: Bool, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 8) { content(); Spacer() }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(ListRowBackground(selected: selected))
    }
}

/// A list row's backdrop: the selected row is filled and outlined in the accent colour (it must stand out from its
/// neighbours at a glance — the keyboard is the only pointer).
struct ListRowBackground: View {
    let selected: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        shape.fill(selected ? Color.accentColor.opacity(0.26) : Color.primary.opacity(0.04))
            .overlay(shape.strokeBorder(Color.accentColor.opacity(selected ? 0.85 : 0), lineWidth: 1.5))
    }
}

/// `[window_mode] per_monitor`: one row per monitor (zonepad's numbers), ← → its mode, delete back to the default.
struct PerMonitorList: View {
    @ObservedObject var model: SettingsModel
    let focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(model.perMonitorRows.enumerated()), id: \.offset) { i, row in
                let own = model.configuration.windowModes.perMonitor[row.id]?.rawValue
                HStack(spacing: 10) {
                    Text(row.connected ? "\(i + 1)" : "–").font(.system(size: 12, weight: .semibold).monospacedDigit()).frame(width: 18)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(row.name ?? row.id).font(.system(size: 12)).lineLimit(1)
                        if !row.connected { Text(SettingsText.notConnected).font(.system(size: 10)).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    ChoiceChips(choices: ["default"] + WindowMode.allCases.map(\.rawValue), selected: own ?? "default") { pick in
                        model.focus(.field("window_mode.per_monitor"))
                        var map = model.configuration.windowModes.perMonitor.mapValues(\.rawValue)
                        map[row.id] = pick == "default" ? nil : pick
                        model.set("window_mode.per_monitor", .map(map))
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(ListRowBackground(selected: focused && model.monitorIndex == i))
            }
        }
    }
}
