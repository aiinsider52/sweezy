import Foundation

/// Puts the checklist list together from the server's answer and the lists in the app.
/// The same input always gives the same list, with the same step ids.
enum ChecklistCatalog {
    /// - Parameters:
    ///   - server: The last answer of the server, or nil when there has not been one yet.
    ///   - localized: The app's own list for the language, used until the server answers.
    ///   - extras: Added when the list does not have a checklist with the same title.
    ///   - shipped: Every checklist in the app, in any language: the details the server does not send.
    static func assemble(server: [Checklist]?, localized: [Checklist], extras: [Checklist], shipped: [Checklist]) -> [Checklist] {
        let list = server.map { complete($0, from: shipped) } ?? localized
        let ids = Set(list.map(\.id)), titles = Set(list.map { key($0.title) })
        return list + extras.filter { !ids.contains($0.id) && !titles.contains(key($0.title)) }
    }

    /// The server sends step titles only. A step the app also ships takes its id, so ticks stay where
    /// they are, and its links, tips and documents. Any other step gets an id made from its text.
    static func complete(_ server: [Checklist], from shipped: [Checklist]) -> [Checklist] {
        let shippedByID = Dictionary(shipped.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return server.map { item in
            let own = shippedByID[item.id]
            var seen: [String: Int] = [:]
            let steps = item.steps.map { step -> ChecklistStep in
                let title = key(step.title)
                let repeats = seen[title, default: 0]
                seen[title] = repeats + 1
                let match = repeats == 0 ? own?.steps.first { key($0.title) == title } : nil
                return ChecklistStep(
                    id: match?.id ?? Checklist.stableUUID(from: "\(item.id.uuidString)|\(title)|\(repeats)"),
                    title: step.title,
                    description: match?.description ?? step.description,
                    estimatedTime: match?.estimatedTime,
                    isOptional: match?.isOptional ?? false,
                    links: match?.links ?? [],
                    requiredDocuments: match?.requiredDocuments ?? [],
                    tips: match?.tips ?? [],
                    order: step.order
                )
            }
            // The server marks the English lists as Ukrainian. Under the title the app ships,
            // the text is in the language the app says it is.
            let isSameText = own.map { key($0.title) == key(item.title) } ?? false
            return Checklist(
                id: item.id,
                title: item.title,
                description: item.description.isEmpty ? (own?.description ?? "") : item.description,
                category: own?.category ?? item.category,
                estimatedDuration: own?.estimatedDuration ?? item.estimatedDuration,
                difficulty: own?.difficulty ?? item.difficulty,
                steps: steps,
                tags: own?.tags ?? item.tags,
                cantonCodes: item.cantonCodes.isEmpty ? (own?.cantonCodes ?? []) : item.cantonCodes,
                priority: own?.priority ?? item.priority,
                isNew: own?.isNew ?? item.isNew,
                language: isSameText ? (own?.language ?? item.language) : item.language,
                verifiedAt: item.verifiedAt ?? own?.verifiedAt,
                source: item.source ?? own?.source,
                sourceTitle: item.sourceTitle ?? own?.sourceTitle,
                heroImage: own?.heroImage ?? item.heroImage
            )
        }
    }

    private static func key(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
