//
//  District.swift
//  MaTool
//
//  Created by 松下和也 on 2025/10/30.
//

// MARK: - District
public struct District: Entity, Identifiable {
    public let id: String
    public var name: String
    @NullEncodable public var subname: String?
    public let festivalId: Festival.ID
    public var order: Int
    @NullEncodable public var group: String?
    @NullEncodable public var description: String?
    @NullEncodable public var base: Coordinate?
    public var area: [Coordinate]
    public var image: ImagePath
    public var visibility: Visibility
    public var isEditable: Bool
    public var isActive: Bool
    
    public init(
        id: String,
        name: String,
        festivalId: String,
        subname: String? = nil,
        order: Int = 0,
        group: String? = nil,
        description: String? = nil,
        base: Coordinate? = nil,
        area: [Coordinate] = [],
        image: ImagePath = .init(),
        visibility: Visibility = .all,
        isEditable: Bool = true,
        isActive: Bool = true
    ) {
        self.id = id
        self.name = name
        self.subname = subname
        self.festivalId = festivalId
        self.order = order
        self.group = group
        self.description = description
        self.base = base
        self.area = area
        self.image = image
        self.visibility = visibility
        self.isEditable = isEditable
        self.isActive = isActive
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case subname
        case festivalId
        case order
        case group
        case description
        case base
        case area
        case image
        case visibility
        case isEditable
        case isActive
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        _subname = try container.decode(NullEncodable<String>.self, forKey: .subname)
        festivalId = try container.decode(Festival.ID.self, forKey: .festivalId)
        order = try container.decode(Int.self, forKey: .order)
        _group = try container.decode(NullEncodable<String>.self, forKey: .group)
        _description = try container.decode(NullEncodable<String>.self, forKey: .description)
        _base = try container.decode(NullEncodable<Coordinate>.self, forKey: .base)
        area = try container.decode([Coordinate].self, forKey: .area)
        image = try container.decode(ImagePath.self, forKey: .image)
        visibility = try container.decode(Visibility.self, forKey: .visibility)
        isEditable = try container.decode(Bool.self, forKey: .isEditable)

        if container.contains(.isActive) {
            isActive = try container.decode(Bool.self, forKey: .isActive)
        } else {
            isActive = true
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(_subname, forKey: .subname)
        try container.encode(festivalId, forKey: .festivalId)
        try container.encode(order, forKey: .order)
        try container.encode(_group, forKey: .group)
        try container.encode(_description, forKey: .description)
        try container.encode(_base, forKey: .base)
        try container.encode(area, forKey: .area)
        try container.encode(image, forKey: .image)
        try container.encode(visibility, forKey: .visibility)
        try container.encode(isEditable, forKey: .isEditable)
        try container.encode(isActive, forKey: .isActive)
    }
}

// MARK: - Performance
public struct Performance: Entity {
    public let id: String
    public var name: String = ""
    public let districtId: District.ID
    public var performer: String = ""
    @NullEncodable public var description: String?
    
    public init(
        id: String,
        name: String = "",
        districtId: District.ID,
        performer: String = "",
        description: String? = nil
    ) {
        self.id = id
        self.name = name
        self.districtId = districtId
        self.performer = performer
        self.description = description
    }
}

extension Performance: Identifiable {}
