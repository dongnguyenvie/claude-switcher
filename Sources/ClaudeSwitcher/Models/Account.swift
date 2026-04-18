import Foundation

struct Account: Identifiable, Hashable {
    let name: String
    let jsonPath: URL
    let dirPath: URL
    let modifiedAt: Date?
    let sizeBytes: Int64

    var id: String { name }
}
