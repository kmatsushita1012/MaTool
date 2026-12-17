import Dependencies
import PhotosUI
import SwiftUI

enum LoadPhotoLibraryImageUseCaseKey: DependencyKey {
    static let liveValue: any LoadPhotoLibraryImageUseCaseProtocol = LoadPhotoLibraryImageUseCase()
}

extension DependencyValues {
    var loadPhotoLibraryImageUseCase: any LoadPhotoLibraryImageUseCaseProtocol {
        get { self[LoadPhotoLibraryImageUseCaseKey.self] }
        set { self[LoadPhotoLibraryImageUseCaseKey.self] = newValue }
    }
}

protocol LoadPhotoLibraryImageUseCaseProtocol: Sendable {
    func loadImageData(from item: PhotosPickerItem) async throws -> Data?
}

struct LoadPhotoLibraryImageUseCase: LoadPhotoLibraryImageUseCaseProtocol {
    @Dependency(PhotoLibraryClientKey.self) private var photoLibraryClient

    func loadImageData(from item: PhotosPickerItem) async throws -> Data? {
        try await photoLibraryClient.loadImageData(from: item)
    }
}
