/// spec §16.18 ZP-47: the monitor order editor — the monitors are pressed by their number now, in the order they
/// should get; a pure value type the key machine drives (§20.1: digits, `z` undo, `c` reset, space / return).
public struct MonitorOrderEditor: Equatable, Sendable {
    /// Display UUIDs in the current order (index 0 = monitor 1).
    public let ids: [String]
    /// The current numbers pressed, in the new order (`[3, 1]` = monitor 3 becomes 1, monitor 1 becomes 2).
    public private(set) var pressed: [Int] = []

    public init(current: [DisplayInfo]) { ids = current.map(\.id) }
    public init(ids: [String]) { self.ids = ids }

    /// Every monitor has its new number.
    public var isComplete: Bool { pressed.count == ids.count }

    /// Gives monitor `index` (current number, 1-based) the next new number; false when unknown or pressed already.
    @discardableResult
    public mutating func press(_ index: Int) -> Bool {
        guard (1...max(1, ids.count)).contains(index), index <= ids.count, !pressed.contains(index) else { return false }
        pressed.append(index)
        return true
    }

    /// Takes the last press back; false when nothing was pressed.
    @discardableResult
    public mutating func undo() -> Bool {
        guard !pressed.isEmpty else { return false }
        pressed.removeLast()
        return true
    }

    public mutating func reset() { pressed = [] }

    /// The new number monitor `index` got, nil while it has none.
    public func newNumber(of index: Int) -> Int? { pressed.firstIndex(of: index).map { $0 + 1 } }

    /// UUIDs in the new order: the pressed ones first, the rest in their previous order.
    public func finish() -> [String] {
        let first = pressed.map { ids[$0 - 1] }
        return first + ids.filter { !first.contains($0) }
    }
}
