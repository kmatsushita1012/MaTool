//
//  ActiveEditionRepository.swift
//  matool-backend
//

import Dependencies
import Shared

enum ActiveEditionRepositoryKey: DependencyKey {
    static let liveValue: ActiveEditionRepositoryProtocol = ActiveEditionRepository()
}

extension DependencyValues {
    var activeEditionRepository: ActiveEditionRepositoryProtocol {
        get { self[ActiveEditionRepositoryKey.self] }
        set { self[ActiveEditionRepositoryKey.self] = newValue }
    }
}

protocol ActiveEditionRepositoryProtocol: Sendable {
    func get(festivalId: Festival.ID) async throws -> ActiveEdition?
    func put(_ activeEdition: ActiveEdition) async throws -> ActiveEdition
    func put(_ activeEdition: ActiveEdition, replacingEditionId: Edition.ID?) async throws -> ActiveEdition
    func delete(festivalId: Festival.ID, expectedEditionId: Edition.ID) async throws
}

struct ActiveEditionRepository: ActiveEditionRepositoryProtocol {
    private let store: DataStore

    init() {
        @Dependency(\.dataStoreFactory) var storeFactory
        self.store = storeFactory()
    }

    func get(festivalId: Festival.ID) async throws -> ActiveEdition? {
        let keys = ActiveEditionRecord.makeKeys(festivalId: festivalId)
        return try await store.get(pk: keys.pk, sk: keys.sk, as: ActiveEditionRecord.self)?.content
    }

    func put(_ activeEdition: ActiveEdition) async throws -> ActiveEdition {
        try await store.put(ActiveEditionRecord(activeEdition))
        return activeEdition
    }

    func put(_ activeEdition: ActiveEdition, replacingEditionId: Edition.ID?) async throws -> ActiveEdition {
        let condition: DataStoreCondition =
            if let replacingEditionId {
                .init(.equals(["content", "editionId"], replacingEditionId))
            } else {
                .init(.absent(["pk"]))
            }
        do {
            try await store.put(ActiveEditionRecord(activeEdition), condition: condition)
        } catch is DataStoreConditionFailedError {
            throw Error.conflict("有効Editionが別の操作で変更されました。")
        }
        return activeEdition
    }

    func delete(festivalId: Festival.ID, expectedEditionId: Edition.ID) async throws {
        let keys = ActiveEditionRecord.makeKeys(festivalId: festivalId)
        do {
            try await store.delete(
                keys: ["pk": keys.pk, "sk": keys.sk],
                condition: .init(.equals(["content", "editionId"], expectedEditionId))
            )
        } catch is DataStoreConditionFailedError {
            // The active Edition changed after the caller's read. Preserve the new reference.
        }
    }
}

struct ActiveEditionRecord: RecordProtocol {
    typealias Content = ActiveEdition

    let pk: String
    let sk: String
    let type: String
    let content: ActiveEdition

    init(_ content: ActiveEdition) {
        let keys = Self.makeKeys(festivalId: content.festivalId)
        self.pk = keys.pk
        self.sk = keys.sk
        self.type = Self.type
        self.content = content
    }

    static func makeKeys(festivalId: Festival.ID) -> (pk: String, sk: String) {
        (pk: "\(pkPrefix)\(festivalId)", sk: sk)
    }

    static let pkPrefix = "FESTIVAL#"
    static let sk = "ACTIVE_EDITION"
    static let type = String(describing: ActiveEdition.self).uppercased()
}
