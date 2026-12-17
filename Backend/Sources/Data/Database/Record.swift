//
//  Record.swift
//  matool-backend
//
//  Created by 松下和也 on 2026/01/08.
//

import Shared

// MARK: - RecordProtocol
protocol RecordProtocol: Entity {
    associatedtype Content: Entity

    var pk: String { get }
    var sk: String { get }
    var type: String { get }
    var content: Content { get }
}

// MARK: - Record
struct Record<Content: Entity>: RecordProtocol {
    let pk: String
    let sk: String
    let type: String
    let content: Content

    init(
        pk: String,
        sk: String,
        type: String? = nil,  // デフォルトは Content の型名大文字
        content: Content
    ) {
        self.pk = pk
        self.sk = sk
        self.type = type ?? String(describing: Content.self).uppercased()
        self.content = content
    }
}
// TODO: マイグレーション後に削除
extension Record where Content: Identifiable {
    init(_ content: Content) {
        self.init(pk: String(describing: content.id), sk: "", content: content)
    }
}
