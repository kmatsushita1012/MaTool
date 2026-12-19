//
//  EditionRepository.swift
//  matool-backend
//

import Dependencies
import Foundation
import Shared

enum EditionRepositoryKey: DependencyKey {
    static let liveValue: EditionRepositoryProtocol = EditionRepository()
}

extension DependencyValues {
    var editionRepository: EditionRepositoryProtocol {
        get { self[EditionRepositoryKey.self] }
        set { self[EditionRepositoryKey.self] = newValue }
    }
}

protocol EditionRepositoryProtocol: Sendable {
    func get(id: Edition.ID) async throws -> Edition?
    func get(festivalId: Festival.ID, year: Int) async throws -> Edition?
    func query(by festivalId: Festival.ID) async throws -> [Edition]
    func post(_ edition: Edition) async throws -> Edition
    func acquireWriteLock(
        festivalId: Festival.ID,
        year: Int,
        expectedEditionId: Edition.ID,
        forDeletion: Bool
    ) async throws -> EditionWriteLock
    func releaseWriteLock(_ lock: EditionWriteLock, festivalId: Festival.ID, year: Int) async throws
    func delete(festivalId: Festival.ID, year: Int, expectedEditionId: Edition.ID, lock: EditionWriteLock)
        async throws
}

struct EditionRepository: EditionRepositoryProtocol {
    private let store: DataStore

    init() {
        @Dependency(\.dataStoreFactory) var storeFactory
        self.store = storeFactory()
    }

    func get(id: Edition.ID) async throws -> Edition? {
        let keys = EditionRecord.makeKeys(id: id)
        let records = try await store.query(
            indexName: keys.indexName,
            queryConditions: [keys.pk, keys.sk],
            as: EditionRecord.self
        )
        return records.first?.content
    }

    func get(festivalId: Festival.ID, year: Int) async throws -> Edition? {
        let keys = EditionRecord.makeKeys(festivalId: festivalId, year: year)
        return try await store.get(pk: keys.pk, sk: keys.sk, as: EditionRecord.self)?.content
    }

    func query(by festivalId: Festival.ID) async throws -> [Edition] {
        let keys = EditionRecord.makeKeys(festivalId: festivalId)
        let records = try await store.query(queryConditions: [keys.pk, keys.sk], as: EditionRecord.self)
        return records.filter { $0.isDeleting != true }.map(\.content)
    }

    func post(_ edition: Edition) async throws -> Edition {
        let record = EditionRecord(edition)
        do {
            try await store.put(record, condition: .init(.absent(["pk"])))
        } catch is DataStoreConditionFailedError {
            throw Error.conflict("この祭典には同じ年度のEditionがすでに存在します。")
        }
        return edition
    }

    func acquireWriteLock(
        festivalId: Festival.ID,
        year: Int,
        expectedEditionId: Edition.ID,
        forDeletion: Bool
    ) async throws -> EditionWriteLock {
        let keys = EditionRecord.makeKeys(festivalId: festivalId, year: year)
        guard let current = try await store.get(pk: keys.pk, sk: keys.sk, consistentRead: true, as: EditionRecord.self)
        else {
            throw Error.notFound("指定されたEditionが見つかりません。")
        }
        guard current.id == expectedEditionId else {
            throw Error.conflict("対象Editionが変更されました。")
        }
        if !forDeletion, current.isDeleting == true {
            throw Error.conflict("このEditionは削除中です。")
        }

        let token = UUID().uuidString
        let now = Self.nowMilliseconds
        let updated = current.replacing(
            isDeleting: forDeletion ? true : current.isDeleting,
            writeLockId: token,
            writeLockUntil: now + Self.lockDurationMilliseconds
        )
        let lockIsAvailable = DataStoreCondition.Predicate.any([
            .absent(["writeLockUntil"]),
            .isNull(["writeLockUntil"]),
            .lessThanOrEqual(["writeLockUntil"], now)
        ])
        let deletionIsAllowed: DataStoreCondition.Predicate =
            forDeletion
            ? .any([
                .absent(["isDeleting"]),
                .isNull(["isDeleting"]),
                .equals(["isDeleting"], false),
                .equals(["isDeleting"], true)
            ])
            : .any([
                .absent(["isDeleting"]),
                .isNull(["isDeleting"]),
                .equals(["isDeleting"], false)
            ])
        do {
            try await store.put(
                updated,
                condition: .init(
                    .all([
                        .equals(["id"], expectedEditionId),
                        lockIsAvailable,
                        deletionIsAllowed
                    ]))
            )
        } catch is DataStoreConditionFailedError {
            throw Error.conflict("このEditionは別の更新または削除処理中です。")
        }
        return EditionWriteLock(editionId: expectedEditionId, token: token)
    }

    func releaseWriteLock(_ lock: EditionWriteLock, festivalId: Festival.ID, year: Int) async throws {
        let keys = EditionRecord.makeKeys(festivalId: festivalId, year: year)
        guard let current = try await store.get(pk: keys.pk, sk: keys.sk, consistentRead: true, as: EditionRecord.self),
            current.id == lock.editionId,
            current.writeLockId == lock.token
        else {
            return
        }
        do {
            try await store.put(
                current.replacing(writeLockId: "", writeLockUntil: 0),
                condition: .init(
                    .all([
                        .equals(["id"], lock.editionId),
                        .equals(["writeLockId"], lock.token)
                    ]))
            )
        } catch is DataStoreConditionFailedError {
            throw Error.conflict("Editionの更新ロックを解放できませんでした。")
        }
    }

    func delete(
        festivalId: Festival.ID,
        year: Int,
        expectedEditionId: Edition.ID,
        lock: EditionWriteLock
    ) async throws {
        let keys = EditionRecord.makeKeys(festivalId: festivalId, year: year)
        do {
            try await store.delete(
                keys: ["pk": keys.pk, "sk": keys.sk],
                condition: .init(
                    .all([
                        .equals(["id"], expectedEditionId),
                        .equals(["isDeleting"], true),
                        .equals(["writeLockId"], lock.token)
                    ]))
            )
        } catch is DataStoreConditionFailedError {
            throw Error.conflict("削除対象のEditionが変更されました。")
        }
    }

    private static let lockDurationMilliseconds: Int64 = 15 * 60 * 1000

    private static var nowMilliseconds: Int64 {
        Int64(Date.now.timeIntervalSince1970 * 1000)
    }
}

struct EditionWriteLock: Sendable {
    let editionId: Edition.ID
    let token: String
}

struct EditionRecord: RecordProtocol {
    typealias Content = Edition

    let pk: String
    let sk: String
    let type: String
    let id: String
    let content: Edition
    let isDeleting: Bool?
    let writeLockId: String?
    let writeLockUntil: Int64?

    init(
        _ content: Edition,
        isDeleting: Bool? = false,
        writeLockId: String? = "",
        writeLockUntil: Int64? = 0
    ) {
        let keys = Self.makeKeys(festivalId: content.festivalId, year: content.year)
        self.pk = keys.pk
        self.sk = keys.sk
        self.type = Self.type
        self.id = content.id
        self.content = content
        self.isDeleting = isDeleting
        self.writeLockId = writeLockId
        self.writeLockUntil = writeLockUntil
    }

    func replacing(isDeleting: Bool? = nil, writeLockId: String? = nil, writeLockUntil: Int64? = nil)
        -> EditionRecord
    {
        EditionRecord(
            content,
            isDeleting: isDeleting ?? self.isDeleting,
            writeLockId: writeLockId ?? self.writeLockId,
            writeLockUntil: writeLockUntil ?? self.writeLockUntil
        )
    }

    static func makeKeys(festivalId: Festival.ID, year: Int) -> (pk: String, sk: String) {
        (pk: "\(pkPrefix)\(festivalId)", sk: "\(skPrefix)\(year)")
    }

    static func makeKeys(festivalId: Festival.ID) -> (pk: QueryCondition, sk: QueryCondition) {
        (
            pk: .equals("pk", "\(pkPrefix)\(festivalId)"),
            sk: .beginsWith("sk", skPrefix)
        )
    }

    static func makeKeys(id: Edition.ID) -> (indexName: String, pk: QueryCondition, sk: QueryCondition) {
        (
            indexName: indexName,
            pk: .equals("type", type),
            sk: .equals("id", id)
        )
    }

    static let pkPrefix = "FESTIVAL#"
    static let skPrefix = "EDITION#"
    static let type = String(describing: Edition.self).uppercased()
    static let indexName = "index-type-id"
}
