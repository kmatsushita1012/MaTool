import Dependencies

enum AdvertisementRandomIndexKey: DependencyKey {
    static let liveValue: @Sendable (Int) -> Int = { Int.random(in: 0..<$0) }
}
