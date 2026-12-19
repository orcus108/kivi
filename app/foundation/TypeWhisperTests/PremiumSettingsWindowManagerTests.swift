import AppKit
import SwiftUI
import XCTest
@testable import TypeWhisper

@MainActor
final class PremiumSettingsWindowManagerTests: XCTestCase {
    func testFactoriesStayLazyAndOnlyBuildTheRequestedDestination() {
        var calls: [PremiumSettingsDestination: Int] = [:]
        let factories = PremiumSettingsWindowFactories(
            access: {
                calls[.access, default: 0] += 1
                return self.definition(for: .access)
            },
            calendarMeeting: {
                calls[.calendarMeeting, default: 0] += 1
                return self.definition(for: .calendarMeeting)
            },
            correctionLearning: {
                calls[.correctionLearning, default: 0] += 1
                return self.definition(for: .correctionLearning)
            },
            cloudSync: {
                calls[.cloudSync, default: 0] += 1
                return self.definition(for: .cloudSync)
            }
        )
        let manager = PremiumSettingsWindowManager(
            factories: factories, navigation: KiviNavigation()
        )

        XCTAssertTrue(calls.isEmpty)
        manager.present(.calendarMeeting)

        XCTAssertEqual(calls, [.calendarMeeting: 1])
        manager.closeAll()
    }

    func testRepeatedPresentationReusesTheWorkspacePage() {
        let navigation = KiviNavigation()
        var calls = 0
        let manager = PremiumSettingsWindowManager(factories: makeFactories {
            calls += 1
            return self.definition(for: .calendarMeeting)
        }, navigation: navigation)
        manager.present(.calendarMeeting)
        manager.present(.calendarMeeting)
        XCTAssertEqual(navigation.path.count, 1)
        XCTAssertEqual(navigation.current, .premium("calendarMeeting"))
        XCTAssertEqual(calls, 1)
    }

    func testBackReturnsToOriginalSettingsPage() {
        let navigation = KiviNavigation()
        navigation.push(.advanced, "advanced") { EmptyView() }
        let manager = PremiumSettingsWindowManager(factories: makeFactories { self.definition(for: .access) },
                                                   navigation: navigation)
        manager.present(.access)
        XCTAssertEqual(navigation.path.last?.title, "access")
        navigation.back()
        XCTAssertEqual(navigation.current, .advanced)
    }

    func testCloseAllLeavesOtherDestinationsAlone() {
        let navigation = KiviNavigation()
        navigation.push(.advanced, "advanced") { EmptyView() }
        let manager = PremiumSettingsWindowManager(factories: makeFactories { self.definition(for: .access) },
                                                   navigation: navigation)
        for destination in PremiumSettingsDestination.allCases { manager.present(destination) }
        XCTAssertEqual(navigation.path.count, 1 + PremiumSettingsDestination.allCases.count)
        manager.closeAll()
        XCTAssertEqual(navigation.path.map(\.destination), [.advanced])
    }

    private func makeFactories(
        factory: @escaping @MainActor () -> PremiumSettingsWindowDefinition
    ) -> PremiumSettingsWindowFactories {
        PremiumSettingsWindowFactories(
            access: factory,
            calendarMeeting: factory,
            correctionLearning: factory,
            cloudSync: factory
        )
    }

    private func definition(
        for destination: PremiumSettingsDestination
    ) -> PremiumSettingsWindowDefinition {
        let sizes: (CGSize, CGSize)
        switch destination {
        case .access:
            sizes = (CGSize(width: 560, height: 500), CGSize(width: 500, height: 420))
        case .calendarMeeting:
            sizes = (CGSize(width: 640, height: 700), CGSize(width: 560, height: 520))
        case .correctionLearning:
            sizes = (CGSize(width: 580, height: 560), CGSize(width: 520, height: 460))
        case .cloudSync:
            sizes = (CGSize(width: 640, height: 600), CGSize(width: 560, height: 500))
        }
        return PremiumSettingsWindowDefinition(
            title: destination.rawValue,
            preferredSize: sizes.0,
            minimumSize: sizes.1,
            accessibilityIdentifier: "premium.window.\(destination.rawValue)",
            content: AnyView(Text(destination.rawValue))
        )
    }
}

@available(macOS 15, *)
@MainActor
final class SettingsHostingControllerTests: XCTestCase {
    func testSettingsSplitHostsDoNotPropagateSwiftUISizingIntoAppKitConstraints() {
        let hostingController = SettingsHostingControllerFactory.make(
            rootView: Text("Settings detail")
        )

        XCTAssertEqual(hostingController.sizingOptions, [])
    }
}
