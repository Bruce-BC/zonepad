import Foundation
import ZonepadCore

/// Favourite split addresses for the tab cycle (spec §16.3): `[favorites] list` only, in file order.
public enum FavoritesProvider {
    public static let maxCount = 9

    /// Dedupes by canonical address text; drops a monitor beyond `displayCount`, an unknown preset and a zone
    /// set that is not a rectangle; caps at `maxCount`.
    public static func list(configuration: ZonepadConfiguration, displayCount: Int) -> [ZoneAddress] {
        var seen = Set<String>()
        var out: [ZoneAddress] = []
        for address in configuration.favorites {
            if case .index(let m) = address.monitor, m < 1 || m > displayCount { continue }
            guard let grid = configuration.presets[address.preset],
                  grid.rectangle(for: address.zones) != nil else { continue }
            guard seen.insert(address.text).inserted else { continue }
            out.append(address)
            if out.count == maxCount { break }
        }
        return out
    }
}
