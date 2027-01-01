import UIKit

/// How the finished CV looks.
enum CVTemplate: String, CaseIterable, Identifiable {
    /// A black column with the photo, contacts, languages and skills beside the career.
    case modern
    /// The table employers in the region know: dates on the left, everything else on the right.
    case classic
    /// One column of plain text for online forms and the programs that read them.
    case plain

    var id: String { rawValue }
}

enum CVAccent: String, CaseIterable, Identifiable {
    case lime, blue, coral, graphite

    var id: String { rawValue }

    var color: UIColor {
        switch self {
        case .lime: return UIColor(red: 0.78, green: 1, blue: 0.02, alpha: 1)
        case .blue: return UIColor(red: 0.18, green: 0.42, blue: 1, alpha: 1)
        case .coral: return UIColor(red: 1, green: 0.39, blue: 0.31, alpha: 1)
        case .graphite: return UIColor(white: 0.24, alpha: 1)
        }
    }

    /// Text on the colour.
    var ink: UIColor { self == .lime || self == .coral ? .black : .white }
    /// The colour on the black column.
    var onBlack: UIColor { self == .graphite ? .white : color }
}

/// A part of the CV, in the order it is filled in.
enum CVSection: CaseIterable, Hashable {
    case personal, experience, education, skills, languages, profile
}

struct CVDesign: Equatable {
    var template = CVTemplate.modern
    var accent = CVAccent.lime
    var showsPhoto = true
}

/// Everything a page is drawn from. The screen and the PDF use the same drawing, so they cannot differ.
struct CVPageContent: Equatable {
    var resume: CVResume
    var language: CVDocumentLanguage
    var design = CVDesign()
    var photo: UIImage?
    /// Grey shapes where something is still missing. Only on the screen, never in the file.
    var showsGaps = false
    /// Words standing in for the name and the job title while they are missing.
    var nameHint = ""
    var titleHint = ""
}

struct CVPageLayout {
    static let size = CGSize(width: 595.2, height: 841.8) // A4

    enum Item {
        case text(NSAttributedString, CGRect)
        case box(CGRect, radius: CGFloat, UIColor)
        case outline(CGRect, radius: CGFloat, width: CGFloat, UIColor)
        case photo(UIImage, CGRect, radius: CGFloat)
    }

    struct Place: Equatable {
        var page: Int
        var rect: CGRect
    }

    fileprivate(set) var pages: [[Item]] = [[]]
    /// Where each part begins, for the window that follows the typing.
    fileprivate(set) var places: [CVSection: Place] = [:]

    func draw(page: Int) {
        UIColor.white.setFill()
        UIRectFill(CGRect(origin: .zero, size: Self.size))
        for item in pages[page] {
            switch item {
            case .text(let text, let rect):
                text.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            case .box(let rect, let radius, let color):
                color.setFill()
                UIBezierPath(roundedRect: rect, cornerRadius: radius).fill()
            case .outline(let rect, let radius, let width, let color):
                color.setStroke()
                let path = UIBezierPath(roundedRect: rect.insetBy(dx: width / 2, dy: width / 2), cornerRadius: radius)
                path.lineWidth = width
                path.stroke()
            case .photo(let image, let rect, let radius):
                guard let context = UIGraphicsGetCurrentContext(), image.size.width > 0, image.size.height > 0 else { continue }
                context.saveGState()
                UIBezierPath(roundedRect: rect, cornerRadius: radius).addClip()
                let scale = max(rect.width / image.size.width, rect.height / image.size.height)
                let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                image.draw(in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
                context.restoreGState()
            }
        }
    }

    func image(page: Int, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: Self.size, format: format).image { _ in draw(page: page) }
    }

    func pdf(title: String) -> Data {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: title, kCGPDFContextCreator as String: "Sweezy"]
        return UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: Self.size), format: format).pdfData { context in
            for page in pages.indices {
                context.beginPage()
                draw(page: page)
            }
        }
    }

    func writePDF(filename: String, title: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename.replacingOccurrences(of: "/", with: "_"))
        try pdf(title: title).write(to: url, options: .atomic)
        return url
    }
}

/// Sets the CV on A4 pages.
struct CVPageDesigner {
    static func layout(_ content: CVPageContent) -> CVPageLayout {
        var designer = CVPageDesigner(content: content)
        switch content.design.template {
        case .modern: designer.modern()
        case .classic: designer.classic()
        case .plain: designer.plain()
        }
        return designer.sheet
    }

    private let content: CVPageContent
    private let labels: CVDocumentLabels
    private var sheet = CVPageLayout()
    /// The black column is drawn first; the name beside it needs to know how far the contacts reach.
    private var contactsBottom: CGFloat = 0

    private init(content: CVPageContent) {
        self.content = content
        labels = CVDocumentLabels(content.language)
    }

    // MARK: What there is to show

    private var personal: CVPersonal { content.resume.personal }
    private var accent: CVAccent { content.design.accent }
    private var photo: UIImage? { content.design.showsPhoto ? content.photo : nil }
    private var contacts: [(label: String, value: String)] {
        [(labels.phone, personal.phone), (labels.email, personal.email), (labels.location, personal.location), ("Web", content.resume.link)]
            .map { ($0.0, $0.1.trimmed) }
            .filter { !$0.1.isEmpty }
    }
    private var experience: [CVExperience] { content.resume.experience.filter { !$0.role.trimmed.isEmpty || !$0.company.trimmed.isEmpty } }
    private var education: [CVEducation] { content.resume.education.filter { !$0.school.trimmed.isEmpty || !$0.degree.trimmed.isEmpty } }
    private var skills: [String] { content.resume.skills.map(\.trimmed).filter { !$0.isEmpty } }
    private var languages: [CVLanguage] { content.resume.languages.filter { !$0.name.trimmed.isEmpty } }

    private func levelText(_ language: CVLanguage) -> String {
        guard let level = CVLanguageLevel(language.level) else { return language.level.trimmed }
        return level == .native ? level.words(content.language) : "\(level.code) · \(level.words(content.language))"
    }

    // MARK: Ink

    private static let black = UIColor(red: 0.045, green: 0.05, blue: 0.045, alpha: 1)
    private static let body = UIColor(white: 0.2, alpha: 1)
    private static let quiet = UIColor(white: 0.42, alpha: 1)
    private static let rule = UIColor(white: 0.87, alpha: 1)
    private static let gap = UIColor(white: 0.9, alpha: 1)
    private static let hint = UIColor(white: 0.74, alpha: 1)

    private func text(_ string: String, _ size: CGFloat, _ weight: UIFont.Weight = .regular, _ color: UIColor = body,
                      tracking: CGFloat = 0, spacing: CGFloat = 0, alignment: NSTextAlignment = .natural) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = spacing
        paragraph.alignment = alignment
        paragraph.hyphenationFactor = 0.6
        var attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ]
        // Widely spaced capitals look good and are read back letter by letter, so this stays small.
        if tracking != 0 { attributes[.kern] = tracking }
        return NSAttributedString(string: string, attributes: attributes)
    }

    private func measure(_ text: NSAttributedString, width: CGFloat) -> CGSize {
        let size = text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                     options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).size
        return CGSize(width: ceil(size.width), height: ceil(size.height))
    }

    // MARK: Columns

    /// A strip of the page that runs on over the following pages.
    private struct Column {
        let x: CGFloat
        let width: CGFloat
        let top: CGFloat
        let bottom: CGFloat
        var page = 0
        var y: CGFloat

        init(x: CGFloat, width: CGFloat, top: CGFloat, bottom: CGFloat, y: CGFloat? = nil) {
            self.x = x
            self.width = width
            self.top = top
            self.bottom = bottom
            self.y = y ?? top
        }

        var room: CGFloat { bottom - y }
    }

    private mutating func add(_ item: CVPageLayout.Item, page: Int) {
        while sheet.pages.count <= page { sheet.pages.append([]) }
        sheet.pages[page].append(item)
    }

    private mutating func turn(_ column: inout Column) {
        column.page += 1
        column.y = column.top
        while sheet.pages.count <= column.page { sheet.pages.append([]) }
    }

    /// Turns the page when less than this is left, so a heading never stands alone at the bottom.
    private mutating func ensure(_ height: CGFloat, in column: inout Column) {
        if column.room < height, column.y > column.top { turn(&column) }
    }

    /// Writes text and moves down. What does not fit goes on over the page, line by line.
    private mutating func write(_ text: NSAttributedString, in column: inout Column, indent: CGFloat = 0) {
        var rest = text
        let width = column.width - indent
        while rest.length > 0 {
            let height = measure(rest, width: width).height
            if height <= column.room {
                add(.text(rest, CGRect(x: column.x + indent, y: column.y, width: width, height: height)), page: column.page)
                column.y += height
                return
            }
            let fitting = lines(of: rest, width: width, height: column.room)
            if fitting == 0 {
                // A page that is empty and still too small: put it there rather than turning pages forever.
                guard column.y > column.top else {
                    add(.text(rest, CGRect(x: column.x + indent, y: column.y, width: width, height: column.room)), page: column.page)
                    return
                }
                turn(&column)
                continue
            }
            let head = rest.attributedSubstring(from: NSRange(location: 0, length: fitting))
            add(.text(head, CGRect(x: column.x + indent, y: column.y, width: width, height: column.room)), page: column.page)
            rest = rest.attributedSubstring(from: NSRange(location: fitting, length: rest.length - fitting))
            turn(&column)
        }
    }

    /// How many characters fit into the height, counted in whole lines.
    private func lines(of text: NSAttributedString, width: CGFloat, height: CGFloat) -> Int {
        let storage = NSTextStorage(attributedString: text)
        let manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        manager.ensureLayout(for: container)
        var characters = 0
        manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)) { rect, _, _, glyphs, stop in
            if rect.maxY > height { stop.pointee = true; return }
            characters = NSMaxRange(manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
        }
        return characters
    }

    /// Remembers where a part is, as far as it stands on the page it begins on.
    private mutating func mark(_ section: CVSection, from start: (page: Int, y: CGFloat), to column: Column, x: CGFloat? = nil, width: CGFloat? = nil) {
        let end = column.page == start.page ? column.y : column.bottom
        sheet.places[section] = CVPageLayout.Place(
            page: start.page,
            rect: CGRect(x: x ?? column.x, y: start.y, width: width ?? column.width, height: max(20, end - start.y))
        )
    }

    private mutating func gapLines(_ widths: [CGFloat], height: CGFloat = 7, in column: inout Column, indent: CGFloat = 0, color: UIColor = gap) {
        for part in widths {
            add(.box(CGRect(x: column.x + indent, y: column.y, width: (column.width - indent) * part, height: height), radius: height / 2, color), page: column.page)
            column.y += height + 6
        }
    }

    // MARK: Modern

    private mutating func modern() {
        let side: CGFloat = 192
        var left = Column(x: 24, width: side - 46, top: 44, bottom: CVPageLayout.size.height - 34, y: 40)
        var main = Column(x: side + 30, width: CVPageLayout.size.width - side - 30 - 34, top: 46, bottom: CVPageLayout.size.height - 38)

        modernSide(&left)
        modernMain(&main)

        // The black column stands behind everything on every page.
        for page in sheet.pages.indices {
            sheet.pages[page].insert(.box(CGRect(x: 0, y: 0, width: side, height: CVPageLayout.size.height), radius: 0, Self.black), at: 0)
        }
    }

    private mutating func modernSide(_ column: inout Column) {
        let faint = UIColor(white: 1, alpha: 0.16)
        let soft = UIColor(white: 1, alpha: 0.62)
        let circle = CGRect(x: column.x, y: column.y, width: 116, height: 116)
        if let photo {
            add(.photo(photo, circle, radius: 58), page: 0)
            add(.outline(circle.insetBy(dx: -5, dy: -5), radius: 63, width: 2.5, accent.onBlack), page: 0)
            column.y = circle.maxY + 28
        } else if content.showsGaps, content.design.showsPhoto {
            add(.box(circle, radius: 58, UIColor(white: 1, alpha: 0.1)), page: 0)
            add(.outline(circle.insetBy(dx: -5, dy: -5), radius: 63, width: 2.5, faint), page: 0)
            add(.box(CGRect(x: circle.midX - 17, y: circle.minY + 28, width: 34, height: 34), radius: 17, faint), page: 0)
            add(.box(CGRect(x: circle.midX - 30, y: circle.minY + 69, width: 60, height: 26), radius: 13, faint), page: 0)
            column.y = circle.maxY + 28
        }

        func heading(_ title: String, _ designer: inout CVPageDesigner, _ column: inout Column) {
            designer.ensure(60, in: &column)
            designer.write(designer.text(title, 9.5, .heavy, designer.accent.onBlack, tracking: 0.5), in: &column)
            column.y += 9
        }

        if !contacts.isEmpty || content.showsGaps {
            heading(labels.contact, &self, &column)
            for contact in contacts {
                ensure(26, in: &column)
                write(text(contact.label, 7.5, .semibold, soft), in: &column)
                write(text(contact.value, 9.5, .medium, .white, spacing: 1), in: &column)
                column.y += 7
            }
            if contacts.isEmpty { gapLines([0.7, 0.95, 0.55], in: &column, color: faint) }
            contactsBottom = column.page == 0 ? column.y : column.bottom
            column.y += 14
        }

        if !languages.isEmpty || content.showsGaps {
            ensure(60, in: &column)
            let start = (page: column.page, y: column.y)
            heading(labels.languages, &self, &column)
            for language in languages {
                ensure(32, in: &column)
                write(text(language.name.trimmed, 10, .bold, .white), in: &column)
                write(text(levelText(language), 8, .medium, soft), in: &column)
                column.y += 4
                if let level = CVLanguageLevel(language.level) {
                    let gap: CGFloat = 3, part = (column.width - gap * 5) / 6
                    for step in 0..<6 {
                        add(.box(CGRect(x: column.x + CGFloat(step) * (part + gap), y: column.y, width: part, height: 3.5), radius: 1.75,
                                 step < level.rawValue ? accent.onBlack : faint), page: column.page)
                    }
                    column.y += 3.5
                }
                column.y += 10
            }
            if languages.isEmpty { gapLines([0.5, 1, 0.6, 1], in: &column, color: faint) }
            mark(.languages, from: start, to: column)
            column.y += 12
        }

        if !skills.isEmpty || content.showsGaps {
            ensure(60, in: &column)
            let start = (page: column.page, y: column.y)
            heading(labels.skills, &self, &column)
            var x = column.x, line: CGFloat = 0
            func chip(_ size: CGSize, _ designer: inout CVPageDesigner, _ column: inout Column) -> CGRect {
                if x > column.x, x + size.width > column.x + column.width {
                    x = column.x
                    column.y += line + 5
                    line = 0
                }
                if column.room < size.height {
                    designer.turn(&column)
                    x = column.x
                    line = 0
                }
                let rect = CGRect(origin: CGPoint(x: x, y: column.y), size: size)
                x += size.width + 5
                line = max(line, size.height)
                return rect
            }
            for skill in skills {
                let label = text(skill, 9, .semibold, .white)
                let size = measure(label, width: column.width - 16)
                let rect = chip(CGSize(width: size.width + 16, height: size.height + 8), &self, &column)
                add(.box(rect, radius: min(10, rect.height / 2), UIColor(white: 1, alpha: 0.13)), page: column.page)
                add(.text(label, CGRect(x: rect.minX + 8, y: rect.minY + 4, width: size.width + 1, height: size.height)), page: column.page)
            }
            if skills.isEmpty {
                for width in [62, 48, 74, 56, 40] as [CGFloat] {
                    let rect = chip(CGSize(width: width, height: 19), &self, &column)
                    add(.box(rect, radius: 9.5, faint), page: column.page)
                }
            }
            column.y += line
            mark(.skills, from: start, to: column)
        }
    }

    private mutating func modernMain(_ column: inout Column) {
        let start = (page: column.page, y: column.y)
        let name = personal.fullName.trimmed
        if !name.isEmpty {
            write(text(name, name.count > 26 ? 26 : 31, .black, Self.black, tracking: -0.8), in: &column)
        } else if content.showsGaps {
            write(text(content.nameHint, 31, .black, Self.hint, tracking: -0.8), in: &column)
        }
        let title = personal.title.trimmed
        if !title.isEmpty || content.showsGaps {
            column.y += 7
            let label = text(title.isEmpty ? content.titleHint : title, 12.5, .bold, title.isEmpty ? Self.hint : accent.ink)
            let size = measure(label, width: column.width - 16)
            let rect = CGRect(x: column.x, y: column.y, width: size.width + 16, height: size.height + 8)
            add(.box(rect, radius: 7, title.isEmpty ? Self.gap : accent.color), page: column.page)
            add(.text(label, CGRect(x: rect.minX + 8, y: rect.minY + 4, width: size.width + 1, height: size.height)), page: column.page)
            column.y = rect.maxY
        }
        // The window shows the photo, the name and the contacts together.
        sheet.places[.personal] = CVPageLayout.Place(page: start.page, rect: CGRect(x: 0, y: 0, width: CVPageLayout.size.width, height: max(column.y, contactsBottom) + 10))
        column.y += 20

        profile(&column)
        if !experience.isEmpty || content.showsGaps {
            ensure(90, in: &column)
            let start = (page: column.page, y: column.y)
            modernHeading(labels.experience, in: &column)
            for (index, item) in experience.enumerated() {
                entry(isLast: index == experience.count - 1, period: item.period, title: item.role.trimmed.isEmpty ? item.company : item.role,
                      place: [item.role.trimmed.isEmpty ? "" : item.company.trimmed, item.location.trimmed], lines: item.achievements, in: &column)
            }
            if experience.isEmpty { gapEntry(&column) }
            mark(.experience, from: start, to: column)
            column.y += 8
        }
        if !education.isEmpty || content.showsGaps {
            ensure(80, in: &column)
            let start = (page: column.page, y: column.y)
            modernHeading(labels.education, in: &column)
            for (index, item) in education.enumerated() {
                entry(isLast: index == education.count - 1, period: item.period, title: item.degree.trimmed.isEmpty ? item.school : item.degree,
                      place: [item.degree.trimmed.isEmpty ? "" : item.school.trimmed], lines: item.details, in: &column)
            }
            if education.isEmpty { gapEntry(&column) }
            mark(.education, from: start, to: column)
        }
    }

    private mutating func modernHeading(_ title: String, in column: inout Column) {
        let label = text(title, 10.5, .heavy, Self.black, tracking: 0.5)
        let size = measure(label, width: column.width)
        add(.box(CGRect(x: column.x + size.width + 10, y: column.y + size.height / 2, width: max(0, column.width - size.width - 10), height: 1), radius: 0, Self.rule), page: column.page)
        write(label, in: &column)
        column.y += 11
    }

    private mutating func profile(_ column: inout Column) {
        let summary = personal.summary.trimmed
        guard !summary.isEmpty || content.showsGaps else { return }
        let start = (page: column.page, y: column.y)
        modernHeading(labels.profile, in: &column)
        if summary.isEmpty { gapLines([1, 0.94, 0.6], in: &column) } else { write(text(summary, 10.5, .regular, spacing: 3), in: &column) }
        mark(.profile, from: start, to: column)
        column.y += 20
    }

    /// A stop on the way: a dot, a line down to the next one, and what happened there.
    private mutating func entry(isLast: Bool, period: String, title: String, place: [String], lines: String, in column: inout Column) {
        ensure(58, in: &column)
        let indent: CGFloat = 18, start = (page: column.page, y: column.y)
        let dates = CVPeriod.text(period.trimmed, in: content.language)
        if !dates.isEmpty {
            write(text(dates, 9, .semibold, Self.quiet), in: &column, indent: indent)
            column.y += 2
        }
        write(text(title.trimmed, 12.5, .heavy, Self.black, tracking: -0.1), in: &column, indent: indent)
        let where_ = place.filter { !$0.isEmpty }.joined(separator: " · ")
        if !where_.isEmpty {
            column.y += 1
            write(text(where_, 10, .semibold, Self.quiet), in: &column, indent: indent)
        }
        bullets(lines, in: &column, indent: indent)

        for page in start.page...column.page where !isLast {
            let top = page == start.page ? start.y + 13 : column.top
            let bottom = page == column.page ? column.y + 4 : column.bottom
            if bottom > top { add(.box(CGRect(x: column.x + 3.4, y: top, width: 1.2, height: bottom - top), radius: 0, Self.rule), page: page) }
        }
        add(.box(CGRect(x: column.x, y: start.y + 2, width: 8, height: 8), radius: 4, Self.black), page: start.page)
        add(.box(CGRect(x: column.x + 2, y: start.y + 4, width: 4, height: 4), radius: 2, accent.onBlack), page: start.page)
        column.y += 13
    }

    private mutating func bullets(_ lines: String, in column: inout Column, indent: CGFloat) {
        let points = lines.bulletLines
        guard !points.isEmpty else { return }
        column.y += 5
        for point in points {
            // One line of details is a sentence, not a list.
            let hang: CGFloat = points.count > 1 ? 10 : 0
            let body = text(point, 9.8, .regular, spacing: 2.2)
            ensure(min(measure(body, width: column.width - indent - hang).height, 26), in: &column)
            if hang > 0 {
                add(.box(CGRect(x: column.x + indent, y: column.y + 4.6, width: 3.2, height: 3.2), radius: 1.6, Self.quiet), page: column.page)
            }
            write(body, in: &column, indent: indent + hang)
            column.y += 3
        }
    }

    private mutating func gapEntry(_ column: inout Column) {
        add(.box(CGRect(x: column.x, y: column.y, width: 8, height: 8), radius: 4, Self.gap), page: column.page)
        gapLines([0.28, 0.62, 0.9, 0.8], in: &column, indent: 18)
        column.y += 12
    }

    // MARK: Classic

    private mutating func classic() {
        let margin: CGFloat = 48, dates: CGFloat = 112
        var column = Column(x: margin, width: CVPageLayout.size.width - margin * 2, top: 48, bottom: CVPageLayout.size.height - 46)
        let picture = CGRect(x: column.x + column.width - 88, y: 44, width: 88, height: 110)
        let hasPicture = photo != nil || (content.showsGaps && content.design.showsPhoto)
        var head = Column(x: column.x, width: column.width - (hasPicture ? 110 : 0), top: 48, bottom: column.bottom)

        let name = personal.fullName.trimmed
        if !name.isEmpty || content.showsGaps {
            write(text(name.isEmpty ? content.nameHint : name, 28, .bold, name.isEmpty ? Self.hint : Self.black, tracking: -0.5), in: &head)
        }
        let title = personal.title.trimmed
        if !title.isEmpty || content.showsGaps {
            head.y += 2
            write(text(title.isEmpty ? content.titleHint : title, 13.5, .medium, title.isEmpty ? Self.hint : Self.quiet), in: &head)
        }
        head.y += 12
        for contact in contacts {
            add(.text(text(contact.label, 9.5, .regular, Self.quiet), CGRect(x: head.x, y: head.y, width: dates - 8, height: 14)), page: 0)
            write(text(contact.value, 9.5, .medium, Self.black), in: &head, indent: dates)
            head.y += 3
        }
        if contacts.isEmpty, content.showsGaps { gapLines([0.5, 0.62, 0.4], in: &head) }

        if let photo {
            add(.photo(photo, picture, radius: 4), page: 0)
        } else if hasPicture {
            add(.box(picture, radius: 4, Self.gap), page: 0)
            add(.box(CGRect(x: picture.midX - 15, y: picture.minY + 27, width: 30, height: 30), radius: 15, .white), page: 0)
            add(.box(CGRect(x: picture.midX - 27, y: picture.minY + 64, width: 54, height: 24), radius: 12, .white), page: 0)
        }
        column.y = max(head.y, hasPicture ? picture.maxY : 0)
        mark(.personal, from: (0, 0), to: column, x: 0, width: CVPageLayout.size.width)
        column.y += 18

        func section(_ section: CVSection, _ title: String, isEmpty: Bool, _ designer: inout CVPageDesigner, _ column: inout Column,
                     rows: (inout CVPageDesigner, inout Column) -> Void) {
            guard !isEmpty || designer.content.showsGaps else { return }
            designer.ensure(74, in: &column)
            let start = (page: column.page, y: column.y)
            designer.add(.box(CGRect(x: column.x, y: column.y, width: column.width, height: 1), radius: 0, Self.black), page: column.page)
            designer.add(.box(CGRect(x: column.x, y: column.y, width: 34, height: 4), radius: 0, designer.accent.color), page: column.page)
            column.y += 12
            designer.write(designer.text(title, 11, .bold, Self.black, tracking: 0.4), in: &column)
            column.y += 9
            if isEmpty { designer.gapLines([0.75, 0.9, 0.6], in: &column, indent: dates) } else { rows(&designer, &column) }
            designer.mark(section, from: start, to: column)
            column.y += 14
        }

        func row(_ period: String, _ title: String, _ place: String, _ details: String, _ designer: inout CVPageDesigner, _ column: inout Column) {
            designer.ensure(46, in: &column)
            let label = designer.text(CVPeriod.text(period.trimmed, in: designer.content.language), 9.5, .medium, Self.quiet)
            let height = designer.measure(label, width: dates - 10).height
            let start = (page: column.page, y: column.y)
            designer.add(.text(label, CGRect(x: column.x, y: column.y + 1, width: dates - 10, height: height)), page: column.page)
            designer.write(designer.text(title, 11, .bold, Self.black), in: &column, indent: dates)
            if !place.isEmpty { designer.write(designer.text(place, 10, .medium, Self.quiet), in: &column, indent: dates) }
            designer.bullets(details, in: &column, indent: dates)
            if column.page == start.page { column.y = max(column.y, start.y + height + 1) }
            column.y += 10
        }

        let summary = personal.summary.trimmed
        section(.profile, labels.profile, isEmpty: summary.isEmpty, &self, &column) { designer, column in
            designer.write(designer.text(summary, 10.2, .regular, spacing: 2.6), in: &column)
        }
        let jobs = experience, schools = education, known = languages, able = skills
        section(.experience, labels.experience, isEmpty: jobs.isEmpty, &self, &column) { designer, column in
            for item in jobs {
                let role = item.role.trimmed, company = item.company.trimmed
                row(item.period, role.isEmpty ? company : role, [role.isEmpty ? "" : company, item.location.trimmed].filter { !$0.isEmpty }.joined(separator: ", "),
                    item.achievements, &designer, &column)
            }
        }
        section(.education, labels.education, isEmpty: schools.isEmpty, &self, &column) { designer, column in
            for item in schools {
                let degree = item.degree.trimmed, school = item.school.trimmed
                row(item.period, degree.isEmpty ? school : degree, degree.isEmpty ? "" : school, item.details, &designer, &column)
            }
        }
        section(.languages, labels.languages, isEmpty: known.isEmpty, &self, &column) { designer, column in
            for item in known {
                designer.ensure(16, in: &column)
                let label = designer.text(item.name.trimmed, 10.2, .bold, Self.black)
                let size = designer.measure(label, width: dates - 10)
                let top = column.y, page = column.page
                designer.add(.text(label, CGRect(x: column.x, y: top, width: dates - 10, height: size.height)), page: page)
                designer.write(designer.text(designer.levelText(item), 10.2), in: &column, indent: dates)
                if column.page == page { column.y = max(column.y, top + size.height) }
                column.y += 4
            }
        }
        section(.skills, labels.skills, isEmpty: able.isEmpty, &self, &column) { designer, column in
            designer.write(designer.text(able.joined(separator: "   ·   "), 10.2, .regular, spacing: 3.5), in: &column)
        }
    }

    // MARK: Plain

    /// The same text that goes to the clipboard, so forms and programs read exactly what the person sees.
    private mutating func plain() {
        var column = Column(x: 56, width: CVPageLayout.size.width - 112, top: 54, bottom: CVPageLayout.size.height - 52)
        let written = CVDocumentFormatter().text(from: content.resume, language: content.language)
        let hasName = !personal.fullName.trimmed.isEmpty
        var part = CVSection.personal, start = (page: 0, y: CGFloat(36))
        let parts: [String: CVSection] = [labels.profile: .profile, labels.experience: .experience, labels.education: .education,
                                          labels.skills: .skills, labels.languages: .languages]
        if !hasName, content.showsGaps { write(text(content.nameHint, 20, .bold, Self.hint), in: &column) }
        for (index, line) in written.components(separatedBy: "\n").enumerated() {
            if index == 0, hasName {
                write(text(line, 20, .bold, Self.black), in: &column)
                column.y += 3
            } else if let next = parts[line] {
                mark(part, from: start, to: column)
                ensure(56, in: &column)
                part = next
                start = (column.page, column.y - 4)
                write(text(line, 11, .bold, Self.black, tracking: 0.3), in: &column)
                column.y += 4
            } else if line.isEmpty {
                column.y += 12
            } else {
                write(text(line, 11, .regular, Self.black, spacing: 2), in: &column)
                column.y += 3
            }
        }
        mark(part, from: start, to: column)
        guard content.showsGaps else { return }
        for (title, section) in [(labels.profile, CVSection.profile), (labels.experience, .experience), (labels.education, .education),
                                 (labels.skills, .skills), (labels.languages, .languages)] where sheet.places[section] == nil {
            column.y += 14
            ensure(70, in: &column)
            let start = (page: column.page, y: column.y - 4)
            write(text(title, 11, .bold, Self.hint, tracking: 0.3), in: &column)
            column.y += 6
            gapLines([0.8, 0.9, 0.55], in: &column)
            mark(section, from: start, to: column)
        }
    }
}
