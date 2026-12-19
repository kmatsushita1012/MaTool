//
//  PointView.swift
//  MaTool
//
//  Created by 松下和也 on 2025/08/05.
//

import SwiftUI
import Shared

struct PointView: View {
    let entry: PointEntry
    let isPublicMapBannerAdEnabled: Bool
    let publicMapBannerAdUnitID: String

    var title: String {
        entry.anchor?.text ?? entry.performance?.name ?? "情報なし"
    }

    init(
        _ entry: PointEntry,
        isPublicMapBannerAdEnabled: Bool,
        publicMapBannerAdUnitID: String
    ) {
        self.entry = entry
        self.isPublicMapBannerAdEnabled = isPublicMapBannerAdEnabled
        self.publicMapBannerAdUnitID = publicMapBannerAdUnitID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            BulletItem(text: title)
            if let time = entry.time {
                BulletItem(text: time.text)
            }
            PublicMapBannerAdSection(
                isEnabled: isPublicMapBannerAdEnabled,
                unitID: publicMapBannerAdUnitID
            )
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .safeAreaInset(edge: .top) {
            Color.clear.frame(height: 0)
        }

    }
}
