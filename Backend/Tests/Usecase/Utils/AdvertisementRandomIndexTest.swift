import Testing
@testable import Backend

struct AdvertisementRandomIndexTest {
    @Test("既定の広告主抽選関数は指定範囲のindexを返す")
    func liveValueReturnsIndexWithinRequestedRange() {
        let count = 5
        let index = AdvertisementRandomIndexKey.liveValue(count)

        #expect((0..<count).contains(index))
    }
}
