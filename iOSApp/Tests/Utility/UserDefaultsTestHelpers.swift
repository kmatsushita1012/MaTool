import Foundation
import Testing

func makeUserDefaultsTestSuite(named name: String) throws -> UserDefaults {
    try #require(UserDefaults(suiteName: name))
}
