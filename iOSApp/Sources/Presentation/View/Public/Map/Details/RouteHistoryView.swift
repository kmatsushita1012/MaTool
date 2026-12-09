//
//  RouteHistoryView.swift
//  MaTool
//
//  Created by 松下和也 on 2026/01/18.
//

import Shared
import SwiftUI

struct RouteHistoryView: View {
    let history: [EditionRouteGroup]
    let excludingRouteId: Route.ID?
    var isLoading = false
    let selected: (RouteEntry) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let candidateGroups = selectableHistory

        return Group {
            if shouldShowEmptyState(for: candidateGroups) {
                ContentUnavailableView {
                    Label("コピー元のルートがありません", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                } description: {
                    Text("コピーできる過去のルートがありません。")
                }
            } else {
                Form {
                    ForEach(candidateGroups, id: \.edition.id) { group in
                        Section("\(String(group.edition.year))年") {
                            ForEach(group.entries) { entry in
                                Button(entry.period.shortText) {
                                    selected(entry)
                                }
                                .disabled(isLoading)
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                }
            }
        }
        .navigationTitle("コピー元のルートを選択")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarCancelButton(isDisabled: isLoading) {
                dismiss()
            }
        }
    }

    var selectableHistory: [EditionRouteGroup] {
        history.compactMap { group in
            let entries = group.entries.filter { $0.id != excludingRouteId }
            guard !entries.isEmpty else { return nil }
            return EditionRouteGroup(edition: group.edition, entries: entries)
        }
    }

    func shouldShowEmptyState(for candidateGroups: [EditionRouteGroup]) -> Bool {
        candidateGroups.isEmpty && !isLoading
    }
}
