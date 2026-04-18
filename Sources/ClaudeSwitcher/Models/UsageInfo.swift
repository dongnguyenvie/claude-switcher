import Foundation

struct UsageInfo: Codable, Hashable {
    var session: String?
    var week: String?
    var updatedAt: Date
    var errorMessage: String?

    var hasAny: Bool { session != nil || week != nil }
}
