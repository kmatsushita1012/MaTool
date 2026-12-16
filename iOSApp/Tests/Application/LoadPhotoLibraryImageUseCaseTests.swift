import Dependencies
import PhotosUI
import SwiftUI
import Testing
@testable import iOSApp

struct LoadPhotoLibraryImageUseCaseTests {
    @Test("写真データの読み込みをPhotoLibraryClientへ委譲する")
    func delegatesPhotoRead() async throws {
        let client = PhotoLibraryClientSpy(data: Data([1, 2, 3]))
        let useCase = withDependencies {
            $0[PhotoLibraryClientKey.self] = client
        } operation: {
            LoadPhotoLibraryImageUseCase()
        }

        let data = try await useCase.loadImageData(from: PhotosPickerItem(itemIdentifier: "selected-photo"))

        #expect(data == Data([1, 2, 3]))
        #expect(await client.loadCallCount == 1)
    }
}
