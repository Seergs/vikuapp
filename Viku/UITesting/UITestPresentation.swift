#if DEBUG
import Foundation
import SwiftUI
import UIKit
import VikuDesignSystem

nonisolated struct UITestPresentation {
    static let current: Self? = {
        let process = ProcessInfo.processInfo
        guard process.arguments.contains("-UITesting") else { return nil }
        return Self(environment: process.environment)
    }()

    let referenceDate: Date?
    let timeZone: TimeZone?
    let textSize: DynamicTypeSize?

    var calendar: Calendar {
        var calendar = Calendar.current
        if let timeZone {
            calendar.timeZone = timeZone
        }
        return calendar
    }

    private init(environment: [String: String]) {
        self.referenceDate = environment["VIKU_UI_TEST_REFERENCE_DATE"].map { rawValue in
            guard let seconds = TimeInterval(rawValue), seconds.isFinite else {
                fatalError("Invalid UI test reference date")
            }
            return Date(timeIntervalSince1970: seconds)
        }
        self.timeZone = environment["VIKU_UI_TEST_TIME_ZONE"].map { identifier in
            guard let zone = TimeZone(identifier: identifier) else {
                fatalError("Invalid UI test time zone: \(identifier)")
            }
            return zone
        }
        self.textSize = environment["VIKU_UI_TEST_TEXT_SIZE"].map { rawValue in
            guard let size = DynamicTypeSize(UIContentSizeCategory(rawValue: rawValue)) else {
                fatalError("Invalid UI test text size: \(rawValue)")
            }
            return size
        }
    }
}

struct UITestPresentationModifier: ViewModifier {
    func body(content: Content) -> some View {
        let presentation = UITestPresentation.current
        content
            .environment(\.vikuReferenceDate, presentation?.referenceDate)
            .transformEnvironment(\.timeZone) { timeZone in
                if let override = presentation?.timeZone {
                    timeZone = override
                }
            }
            .transformEnvironment(\.calendar) { calendar in
                if let override = presentation?.timeZone {
                    calendar.timeZone = override
                }
            }
            .transformEnvironment(\.dynamicTypeSize) { textSize in
                if let override = presentation?.textSize {
                    textSize = override
                }
            }
    }
}
#endif
