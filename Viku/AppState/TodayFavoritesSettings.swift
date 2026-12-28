import Foundation
import Observation
import VikunjaCore

@MainActor
@Observable
final class TodayFavoritesSettings: TodayFavoritesPreference {
    private static let key = "today.showsFavorites"
    private let defaults: UserDefaults

    var showsFavoritesInToday: Bool {
        didSet { defaults.set(showsFavoritesInToday, forKey: Self.key) }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        self.showsFavoritesInToday = defaults.object(forKey: Self.key) as? Bool ?? true
    }
}
