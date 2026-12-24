import Foundation

extension String {
    /// Without the spaces and line breaks around the text.
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
