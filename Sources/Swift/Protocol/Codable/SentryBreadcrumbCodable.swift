#if hasFeature(CheckImplementationOnly)
@_implementationOnly import _SentryPrivate
#else
internal import _SentryPrivate
#endif
import Foundation

final class BreadcrumbDecodable: Breadcrumb {
    convenience public init(from decoder: any Decoder) throws {
        try self.init(decodedFrom: decoder)
    }
}

extension BreadcrumbDecodable: Decodable {

    private enum CodingKeys: String, CodingKey {
        case level
        case category
        case timestamp
        case type
        case message
        case data
        case origin
    }

    private convenience init(decodedFrom decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        let rawLevel = try container.decode(String.self, forKey: .level)
        let level = SentryLevelHelper.levelForName(rawLevel)
        let category = try container.decode(String.self, forKey: .category)
        let data = decodeArbitraryData {
            try container.decodeIfPresent([String: ArbitraryData].self, forKey: .data)
        }

        if let data = data {
            self.init(level: level, category: category, data: data)
        } else {
            self.init(level: level, category: category)
        }

        self.timestamp = try container.decodeIfPresent(Date.self, forKey: .timestamp)
        self.type = try container.decodeIfPresent(String.self, forKey: .type)
        self.message = try container.decodeIfPresent(String.self, forKey: .message)
        self.origin = try container.decodeIfPresent(String.self, forKey: .origin)
    }
}
