import Foundation
import SwiftUI

public extension EnvironmentValues {
    /// A shared reference instant for date-sensitive presentation. A nil value
    /// lets a view read the current wall time whenever it renders.
    @Entry var vikuReferenceDate: Date?
}
