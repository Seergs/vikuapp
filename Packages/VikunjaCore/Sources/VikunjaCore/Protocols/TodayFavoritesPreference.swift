/// The app-wide preference shared by Today and Settings.
@MainActor
public protocol TodayFavoritesPreference: AnyObject {
    var showsFavoritesInToday: Bool { get set }
}
