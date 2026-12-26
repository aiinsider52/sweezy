import Foundation

/// Puts the guide list together from the server's answer and the guides in the app,
/// as `ChecklistCatalog` does for checklists.
enum GuideCatalog {
    /// - Parameters:
    ///   - server: The last answer of the server, empty when there has not been one yet.
    ///   - shipped: Every guide in the app, each id once. Files share ids across languages, so the reader's language comes first.
    static func assemble(server: [Guide], shipped: [Guide]) -> [Guide] {
        let shippedByID = Dictionary(shipped.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let list = server.map { item in
            guard let own = shippedByID[item.id], own.language == item.language else { return item }
            return Guide(item, completedFrom: own)
        }
        let ids = Set(list.map(\.id))
        // Guides imported on the server have ids the app does not know. The app's own may share a title.
        let imported = Set(list.filter { shippedByID[$0.id] == nil }.map { key($0.title) })
        return list + shipped.filter { !ids.contains($0.id) && !imported.contains(key($0.title)) }
    }

    private static func key(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

private extension Guide {
    /// The server's text with the details it does not send. The dates stay the app's own:
    /// a guide from the server is dated to the moment it was loaded.
    init(_ server: Guide, completedFrom own: Guide) {
        id = server.id
        title = server.title
        subtitle = server.subtitle ?? own.subtitle
        summary = server.summary ?? own.summary
        bodyMarkdown = server.bodyMarkdown.isEmpty ? own.bodyMarkdown : server.bodyMarkdown
        tags = own.tags
        category = server.category
        cantonCodes = server.cantonCodes.isEmpty ? own.cantonCodes : server.cantonCodes
        links = server.links.isEmpty ? own.links : server.links
        priority = own.priority
        isNew = own.isNew
        isPremium = own.isPremium
        estimatedReadingTime = own.estimatedReadingTime
        lastUpdated = own.lastUpdated
        createdAt = own.createdAt
        language = server.language
        verifiedAt = server.verifiedAt ?? own.verifiedAt
        source = server.source ?? own.source
        sourceTitle = server.sourceTitle ?? own.sourceTitle
        heroImage = server.heroImage ?? own.heroImage
        relatedChecklistId = own.relatedChecklistId
        relatedTemplateIds = own.relatedTemplateIds
        relatedMarketplaceTags = own.relatedMarketplaceTags
    }
}
