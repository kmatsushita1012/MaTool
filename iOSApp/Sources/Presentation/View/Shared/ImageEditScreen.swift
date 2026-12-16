import ComposableArchitecture
import PhotosUI
import Shared
import SwiftUI
import UIKit

struct ImageEditScreen: View {
    @SwiftUI.Bindable var store: StoreOf<ImageEditFeature>

    var body: some View {
        ImageEditContentView(
            isStoreTarget: store.targetType == .store,
            targetType: store.targetType,
            selectedMode: $store.selectedMode,
            selectedPhotoItem: $store.selectedPhotoItem,
            previewData: store.previewData,
            previewURL: store.previewURL,
            hasImage: store.hasImage,
            isUploading: store.isUploading,
            isSaving: store.isSaving,
            failureMessage: store.failureMessages[store.selectedMode],
            onRemoveTapped: { store.send(.removeTapped) },
            onSaveTapped: { store.send(.saveTapped) },
            onCloseTapped: { store.send(.closeTapped) }
        )
        .alert($store.scope(state: \.alert, action: \.alert))
    }
}

struct ImageEditContentView: View {
    let isStoreTarget: Bool
    let targetType: ImageUploadTarget.Kind
    @Binding var selectedMode: ImageEditMode
    @Binding var selectedPhotoItem: PhotosPickerItem?
    let previewData: Data?
    let previewURL: String?
    let hasImage: Bool
    let isUploading: Bool
    let isSaving: Bool
    let failureMessage: String?
    let onRemoveTapped: () -> Void
    let onSaveTapped: () -> Void
    let onCloseTapped: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            previewArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if hasImage {
                imageActions
                    .padding(.horizontal)
            }

            if let failureMessage {
                Text(failureMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .safeAreaInset(edge: .top, spacing: 0) {
            if #available(iOS 26.0, *) {
                modePicker
                    .glassEffect(.regular, in: ConcentricRectangle(corners: .concentric, isUniform: true))
                    .padding(.horizontal)
                    .padding(.vertical, 8)
            } else {
                modePicker
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
                    .padding(.horizontal)
                    .padding(.vertical, 8)
            }
        }
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isStoreTarget {
                ToolbarCancelButton(action: onCloseTapped)
                ToolbarSaveButton(
                    isDisabled: isUploading,
                    isLoading: isSaving,
                    action: onSaveTapped
                )
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完了", action: onCloseTapped)
                        .disabled(isUploading)
                }
            }
        }
    }

    private var modePicker: some View {
        Picker("表示モード", selection: $selectedMode) {
            Text(ImageEditMode.light.title(for: targetType))
                .tag(isStoreTarget ? ImageEditMode.banner : .light)
            Text(ImageEditMode.dark.title(for: targetType))
                .tag(isStoreTarget ? ImageEditMode.interstitial : .dark)
        }
        .labelsHidden()
        .modifier(ImageEditSegmentPickerStyleModifier())
        .frame(maxWidth: .infinity)
        .disabled(isUploading || isSaving)
    }

    private var previewArea: some View {
        VStack(alignment: .leading, spacing: 8) {
            if hasImage {
                Text("プレビュー")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
            }

            preview
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding()
    }

    private var navigationTitle: String {
        guard isStoreTarget else { return "紹介画像" }
        return "\(selectedMode.title(for: targetType))広告"
    }

    private var imageActions: some View {
        VStack(spacing: 0) {
            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                Label("画像を変更", systemImage: "photo")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .contentShape(.rect)
            }
            .loadingIndicator(isLoading: isUploading)
            .disabled(isSaving)

            Divider()
                .padding(.horizontal)

            Button(
                "画像を削除",
                systemImage: "trash",
                role: .destructive,
                action: onRemoveTapped
            )
            .tint(.red)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .contentShape(.rect)
            .disabled(isUploading || isSaving)
        }
        .modifier(ImageActionsSurface())
    }

    @ViewBuilder
    private var preview: some View {
        if let previewData, let image = UIImage(data: previewData) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .frame(maxWidth: .infinity)
        } else if let previewURL {
            WebImageView(imagePath: previewURL, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .frame(maxWidth: .infinity)
        } else {
            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                Label("画像を追加", systemImage: "photo")
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .loadingIndicator(isLoading: isUploading)
            .disabled(isSaving)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct ImageActionsSurface: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .background(.background, in: ConcentricRectangle(corners: .concentric, isUniform: true))
                .clipShape(ConcentricRectangle(corners: .concentric, isUniform: true))
        } else {
            content
                .background(.background, in: RoundedRectangle(cornerRadius: 16))
                .clipShape(RoundedRectangle(cornerRadius: 16))
        }
    }
}

private struct ImageEditSegmentPickerStyleModifier: ViewModifier {
    init() {
        UISegmentedControl.appearance().setTitleTextAttributes(
            [.font: UIFont.preferredFont(forTextStyle: .body)],
            for: .normal
        )
        UISegmentedControl.appearance().setTitleTextAttributes(
            [.font: UIFont.preferredFont(forTextStyle: .headline)],
            for: .selected
        )
    }

    func body(content: Content) -> some View {
        content
            .pickerStyle(.segmented)
            .controlSize(.large)
    }
}

#Preview {
    NavigationStack {
        ImageEditContentView(
            isStoreTarget: false,
            targetType: .festival,
            selectedMode: .constant(.light),
            selectedPhotoItem: .constant(nil),
            previewData: nil,
            previewURL: nil,
            hasImage: false,
            isUploading: false,
            isSaving: false,
            failureMessage: nil,
            onRemoveTapped: {},
            onSaveTapped: {},
            onCloseTapped: {}
        )
    }
}
