import XCTest
@testable import CheesesHVACControlDeck

final class CheesesHVACControlDeckTests: XCTestCase {
    func testMonitoringPageUsesDashboardPathOnConfiguredServer() {
        let serverURL = URL(string: "http://controller.example:8000")!

        XCTAssertEqual(
            AppPage.monitoring.url(relativeTo: serverURL).absoluteString,
            "http://controller.example:8000/monitoring.html"
        )
    }
}
