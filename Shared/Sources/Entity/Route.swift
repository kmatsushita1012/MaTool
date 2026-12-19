//
//  Route.swift
//  MaTool
//
//  Created by 松下和也 on 2025/10/30.
//

import Foundation

// MARK: - Route
public struct Route: Entity, Identifiable {
    public let id: String
    public let districtId: District.ID
    public let periodId: Period.ID
    public var visibility: Visibility = .all
    @NullEncodable public var description: String?

    public init(
        id: Self.ID = UUID().uuidString,
        districtId: District.ID,
        periodId: Period.ID,
        visibility: Visibility = .all,
        description: String? = nil
    ) {
        self.id = id
        self.districtId = districtId
        self.periodId = periodId
        self.visibility = visibility
        self.description = description
    }
}

// MARK: - Point
public struct Point: Entity, Identifiable {
    public enum Owner: String, Codable, Hashable, Sendable {
        case festival
        case district
    }

    public let id: String
    public let routeId: Route.ID
    public var coordinate: Coordinate
    @NullEncodable public var time: SimpleTime?
    // マスターデータID　いずれか1つがnon-null 全てnullなら捨てピン
    @NullEncodable public var checkpointId: Checkpoint.ID?
    @NullEncodable public var performanceId: Performance.ID?
    @NullEncodable public var anchor: Anchor?
    public var index: Int
    public var isBoundary: Bool
    public var owner: Owner

    private enum CodingKeys: String, CodingKey {
        case id
        case routeId
        case coordinate
        case time
        case checkpointId
        case performanceId
        case anchor
        case index
        case isBoundary
        case owner
    }

    public init(
        id: Self.ID = UUID().uuidString,
        routeId: Route.ID,
        coordinate: Coordinate,
        time: SimpleTime? = nil,
        checkpointId: Checkpoint.ID? = nil,
        performanceId: Performance.ID? = nil,
        anchor: Anchor? = nil,
        index: Int = 0,
        isBoundary: Bool = false,
        owner: Owner = .district
    ) {
        self.id = id
        self.routeId = routeId
        self.coordinate = coordinate
        self.checkpointId = checkpointId
        self.performanceId = performanceId
        self.anchor = anchor
        self.time = checkpointId != nil || performanceId != nil || anchor != nil ? time : nil
        self.index = index
        self.isBoundary = isBoundary
        self.owner = owner
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Self.ID.self, forKey: .id)
        routeId = try container.decode(Route.ID.self, forKey: .routeId)
        coordinate = try container.decode(Coordinate.self, forKey: .coordinate)
        _time = try container.decode(NullEncodable<SimpleTime>.self, forKey: .time)
        _checkpointId = try container.decode(NullEncodable<Checkpoint.ID>.self, forKey: .checkpointId)
        _performanceId = try container.decode(NullEncodable<Performance.ID>.self, forKey: .performanceId)
        _anchor = try container.decode(NullEncodable<Anchor>.self, forKey: .anchor)
        index = try container.decode(Int.self, forKey: .index)
        isBoundary = try container.decode(Bool.self, forKey: .isBoundary)
        owner = try container.decodeIfPresent(Owner.self, forKey: .owner) ?? .district
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(routeId, forKey: .routeId)
        try container.encode(coordinate, forKey: .coordinate)
        try container.encode(_time, forKey: .time)
        try container.encode(_checkpointId, forKey: .checkpointId)
        try container.encode(_performanceId, forKey: .performanceId)
        try container.encode(_anchor, forKey: .anchor)
        try container.encode(index, forKey: .index)
        try container.encode(isBoundary, forKey: .isBoundary)
        try container.encode(owner, forKey: .owner)
    }
}

// MARK: - RoutePassage
public struct RoutePassage: Entity, Identifiable {
    public enum Owner: String, Codable, Hashable, Sendable {
        case festival
        case district
    }

    public let id: String
    public let routeId: Route.ID
    public let districtId: District.ID?
    @NullEncodable public var memo: String?
    public var order: Int
    public var owner: Owner

    private enum CodingKeys: String, CodingKey {
        case id
        case routeId
        case districtId
        case memo
        case order
        case owner
    }

    public init(
        id: Self.ID = UUID().uuidString,
        routeId: Route.ID,
        districtId: District.ID? = nil,
        memo: String? = nil,
        order: Int = 0,
        owner: Owner = .district
    ) {
        self.id = id
        self.routeId = routeId
        self.districtId = districtId
        self.memo = memo
        self.order = order
        self.owner = owner
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Self.ID.self, forKey: .id)
        routeId = try container.decode(Route.ID.self, forKey: .routeId)
        districtId = try container.decodeIfPresent(District.ID.self, forKey: .districtId)
        _memo = try container.decode(NullEncodable<String>.self, forKey: .memo)
        order = try container.decode(Int.self, forKey: .order)
        owner = try container.decodeIfPresent(Owner.self, forKey: .owner) ?? .district
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(routeId, forKey: .routeId)
        try container.encodeIfPresent(districtId, forKey: .districtId)
        try container.encode(_memo, forKey: .memo)
        try container.encode(order, forKey: .order)
        try container.encode(owner, forKey: .owner)
    }
}

// MARK: - Anchor
public enum Anchor: String, Entity {
    case start
    case end
    case rest
}

// MARK: - Visisbility
public enum Visibility: String, Entity {
    case admin
    case route
    case all
}

extension Visibility: CaseIterable {}

extension Visibility: Identifiable {
    public var id: Self { self }
}
