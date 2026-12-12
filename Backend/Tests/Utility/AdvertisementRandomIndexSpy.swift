import Foundation
@testable import Backend

final class AdvertisementRandomIndexSpy: @unchecked Sendable {
    private let lock = NSLock()
    private var requestedCounts: [Int] = []
    var counts: [Int] { lock.withLock { requestedCounts } }

    func select(_ count: Int) -> Int {
        lock.withLock { requestedCounts.append(count) }
        return count == 0 ? 0 : 1 % count
    }
}
