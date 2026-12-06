import Testing
@testable import MyTimeUI

@Suite struct PlaceholderTests {
    @Test func moduleLoads() {
        _ = MyTimeUI.self
    }
}
