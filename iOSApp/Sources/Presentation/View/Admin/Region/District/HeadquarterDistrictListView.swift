//
//  HeadquarterDistrictListView.swift
//  MaTool
//
//  Created by 松下和也 on 2025/05/12.
//

import SwiftUI
import ComposableArchitecture
import Shared

struct HeadquarterDistrictListView: View {
    @SwiftUI.Bindable var store: StoreOf<HeadquarterDistrictListFeature>

    var body: some View {
        Form {
            Section {
                if store.isReordering {
                    ForEach(store.draftDistricts ?? store.districts.sorted()) { district in
                        Text(district.name)
                    }
                    .onMove { from, to in
                        store.send(.districtMoved(from: from, to: to))
                    }
                } else {
                    ForEach(store.filteredDistricts) { district in
                        NavigationItemView(
                            title: district.name,
                            onTap: {
                                store.send(.selected(district))
                            }
                        )
                        .disabled(store.isLoading)
                    }
                }
            }
            #if DEBUG
                if !store.isReordering && store.searchText.isEmpty {
                    Section {
                        loadingButton("提出資料出力", isLoading: store.isExportLoading) {
                            store.send(.batchExportTapped)
                        }
                    }
                }
            #endif
        }
        .navigationTitle("参加町")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $store.searchText, prompt: "町名で検索", isEnabled: !store.isReordering)
        .sheet(item: $store.folder) { folder in
            ShareSheet(items: folder.files)
        }
        .fullScreenCover(
            item: $store.scope(state: \.destination?.detail, action: \.destination.detail)
        ) { store in
            NavigationStack {
                HeadquarterDistrictDetailView(store: store)
            }
        }
        .fullScreenCover(
            item: $store.scope(state: \.destination?.create, action: \.destination.create)
        ) { store in
            NavigationStack {
                DistrictCreateView(store: store)
            }
        }
        .alert($store.scope(state: \.alert, action: \.alert))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if store.isReordering {
                    Button("完了") {
                        store.send(.reorderTapped)
                    }
                    .buttonStyle(.borderedProminent)
                    .loadingIndicator(isLoading: store.isReorderingSaving)
                    .disabled(store.isReorderingSaving || store.loadingDistrictID != nil)
                } else {
                    Button("並替") {
                        store.send(.reorderTapped)
                    }
                    .disabled(store.isReorderDisabled || store.isLoading)
                }
            }
            if #available(iOS 26.0, *) {
                ToolbarSpacer()
            }
            if !store.isReordering {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("追加") {
                        store.send(.createTapped)
                    }
                    .disabled(store.isLoading)
                }
            }
        }
        .environment(\.editMode, .constant(store.isReordering ? .active : .inactive))
    }
}

private extension HeadquarterDistrictListView {
    @ViewBuilder
    func loadingButton(
        _ title: String,
        isLoading: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .loadingIndicator(isLoading: isLoading)
    }
}
