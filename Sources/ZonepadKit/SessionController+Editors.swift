import Foundation
import ZonepadCore

/// §16.17 ZP-46 split editor and §16.18 ZP-47 order editor: the effect side (scenes, `layouts.toml` writes) and the
/// menu / CLI entries. Kept out of SessionController.swift, which holds the placement flow.
extension SessionController {
    // MARK: - menu / CLI entries (main thread)

    /// 「분할 편집…」 (`preset` nil: the slot card first) or `zonepad preset edit <key>`: opens the split editor on the
    /// monitor of the focused window (monitor 1 without one). Nothing while a session runs. A save goes on to the zone
    /// screen, so the §18.8 license gate applies as for a zonepad chord: blocked = no session, the trial notice.
    public func openSplitEditor(_ preset: PresetKey?) {
        let monitor = service.accessibility.focusedWindow().flatMap { service.currentMonitorIndex(of: $0) } ?? 1
        performOnInputThread { [weak self] in
            guard let self else { return }
            guard self.tilingAllowed() else {
                if let notice = self.onBlockedChord { self.schedule(notice) }
                return
            }
            self.runOpened(self.machine.openSplitEditor(preset, monitor: .index(monitor), at: self.clock()))
        }
    }

    /// 「모니터 순서…」: opens the order editor. Nothing while a session runs. Not license-gated: opened from the menu it
    /// ends with the save and never reaches a placement (like `zonepad monitors order`).
    public func openMonitorOrder() {
        let ids = service.orderedDisplays().map(\.id)
        performOnInputThread { [weak self] in
            guard let self else { return }
            var context = InputContext(monitorCount: ids.count)
            context.monitorIDs = ids
            self.runOpened(self.machine.openMonitorOrder(at: self.clock(), context: context))
        }
    }

    /// Input thread: effects of an editor opened outside a key event, run like `handle`'s.
    private func runOpened(_ effects: [InputEffect]) {
        guard !effects.isEmpty else { return }
        if effects.contains(.beginSession) { sessionSerial += 1 }
        let config = machine.configuration, serial = sessionSerial, at = clock()
        schedule { [weak self] in self?.run(effects, configuration: config, session: serial, at: at) }
    }

    // MARK: - scenes (effect side)

    func showSplitSlots(_ choice: MonitorChoice, configuration: ZonepadConfiguration) -> Bool {
        guard let display = display(for: choice) else { return false }
        show(.splitSlots(display: display, presets: configuration.presets))
        return true
    }

    func showSplitEditor(_ choice: MonitorChoice, _ preset: PresetKey, _ editor: SplitEditor) -> Bool {
        guard let display = display(for: choice) else { return false }
        show(.splitEditor(display: display, preset: preset, editor: editor))
        return true
    }

    func showMonitorOrder(_ editor: MonitorOrderEditor) {
        show(.monitorOrder(displays: service.orderedDisplays(), editor: editor))
    }

    // MARK: - saves (effect side): the service uses the change at once, `layouts.toml` keeps it

    func saveSplit(_ preset: PresetKey, _ grid: PresetGrid) {
        service.configuration.presets[preset] = grid  // the zone screen's placement right after uses it
        persistLayouts { $0.presets[preset] = grid }
    }

    func clearSplit(_ preset: PresetKey) {
        service.configuration.presets[preset] = DefaultPresets.all[preset]
        persistLayouts { $0.presets[preset] = nil }
    }

    /// `order` nil = reset (the base order). The numbers move: the target's monitor, the recent presets and the empty
    /// monitor are read again in the new order before the monitor numbers are drawn.
    func changeMonitorOrder(_ order: MonitorOrder?, configuration: ZonepadConfiguration) {
        service.configuration.monitorOrder = order ?? configuration.monitorBaseOrder
        persistLayouts { $0.order = order }
        let displays = service.orderedDisplays()
        let frame = target?.frame
        let current = frame.flatMap { MonitorOrdering.index(containing: ($0.midX, $0.midY), in: displays) }
        context.update { $0.currentMonitor = current }
        refreshRecentPresets()
        refreshWildcard(configuration, displays: displays, pid: target?.pid, frame: frame, current: current)
    }

    /// Read, change, write `layouts.toml` atomically; nil `layoutsURL` = not kept (tests); a failure beeps.
    private func persistLayouts(_ change: (inout LayoutsFile.Contents) -> Void) {
        guard let url = layoutsURL else { return }
        do { try LayoutsFile.update(url: url, change) } catch {
            feedback.beep()
            NSLog("zonepad: cannot write %@: %@", url.path, String(describing: error))
        }
    }
}
