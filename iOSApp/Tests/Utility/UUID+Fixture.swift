import Foundation

extension UUID {
    static func fixture(_ value: String) -> UUID {
        guard let uuid = UUID(uuidString: value) else {
            fatalError("Invalid test UUID fixture: \(value)")
        }
        return uuid
    }
}
