//
//  SplitGroup.swift
//  dino
//
//  Created by tarun on 10/11/26.
//

import Foundation

/// Which half of a split view a tab occupies.
public enum SplitSide: Sendable, Equatable {
    case left
    case right

    public var other: SplitSide {
        self == .left ? .right : .left
    }
}

/// Layout direction of a SplitPair (side-by-side horizontal or stacked vertical).
public enum SplitOrientation: String, Codable, Sendable, Equatable {
    case horizontal
    case vertical
}

/// Pair of tabs displayed side-by-side or stacked in Split View.
public struct SplitPair: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var leftTabId: UUID
    public var rightTabId: UUID
    public var ratio: Double // 0.2 ... 0.8, default 0.5
    public var orientation: SplitOrientation

    enum CodingKeys: String, CodingKey {
        case id, leftTabId, rightTabId, ratio, orientation
    }

    public init(id: UUID = UUID(), leftTabId: UUID, rightTabId: UUID, ratio: Double = 0.5, orientation: SplitOrientation = .horizontal) {
        self.id = id
        self.leftTabId = leftTabId
        self.rightTabId = rightTabId
        self.ratio = min(0.8, max(0.2, ratio.isFinite ? ratio : 0.5))
        self.orientation = orientation
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        leftTabId = try c.decode(UUID.self, forKey: .leftTabId)
        rightTabId = try c.decode(UUID.self, forKey: .rightTabId)
        let rawRatio = try c.decode(Double.self, forKey: .ratio)
        ratio = min(0.8, max(0.2, rawRatio.isFinite ? rawRatio : 0.5))
        orientation = try c.decodeIfPresent(SplitOrientation.self, forKey: .orientation) ?? .horizontal
    }

    public func contains(_ tabId: UUID) -> Bool {
        leftTabId == tabId || rightTabId == tabId
    }

    public func partner(of tabId: UUID) -> UUID? {
        if leftTabId == tabId { return rightTabId }
        if rightTabId == tabId { return leftTabId }
        return nil
    }

    public mutating func swap() {
        let temp = leftTabId
        leftTabId = rightTabId
        rightTabId = temp
    }

    public mutating func toggleOrientation() {
        orientation = (orientation == .horizontal) ? .vertical : .horizontal
    }
}
