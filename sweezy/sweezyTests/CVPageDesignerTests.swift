import PDFKit
import XCTest
@testable import sweezy

final class CVPageDesignerTests: XCTestCase {
    func testEveryTemplateKeepsAllTextSelectable() throws {
        for template in CVTemplate.allCases {
            let document = try pdf(Self.resume, template: template)
            let text = try XCTUnwrap(document.string).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            for expected in ["Olena Kovalenko", "Marketing Manager", "olena@example.com", "Helvetia Digital AG", "03.2022 – heute",
                             "Universität Zürich", "Google Ads", "Deutsch", "BERUFSERFAHRUNG", "Leitung eines Teams"] {
                XCTAssertTrue(text.contains(expected), "\(template) lost \(expected)")
            }
        }
    }

    func testLongCareerRunsOverSeveralPagesWithoutLosingText() throws {
        var resume = Self.resume
        resume.experience = (1...14).map { number in
            CVExperience(role: "Rolle \(number)", company: "Firma \(number)", period: "2010 – 2012", location: "Bern",
                         achievements: (1...6).map { "Punkt \(number).\($0) mit einem Satz, der über mehr als eine einzige Zeile reicht und deshalb umbricht" }.joined(separator: "\n"))
        }
        resume.skills = (1...60).map { "Fähigkeit \($0)" }
        for template in CVTemplate.allCases {
            let document = try pdf(resume, template: template)
            XCTAssertGreaterThan(document.pageCount, 1)
            let text = try XCTUnwrap(document.string)
            for number in 1...14 {
                XCTAssertTrue(text.contains("Rolle \(number)"), "\(template) lost job \(number)")
                XCTAssertTrue(text.contains("Punkt \(number).6"), "\(template) lost a line of job \(number)")
            }
            XCTAssertTrue(text.contains("Fähigkeit 60"), "\(template) lost a skill")
        }
    }

    func testOneParagraphLongerThanAPageIsSplitAndNotCut() throws {
        var resume = Self.resume
        resume.personal.summary = (1...900).map { "Wort\($0)" }.joined(separator: " ")
        for template in CVTemplate.allCases {
            let text = try XCTUnwrap(try pdf(resume, template: template).string)
            XCTAssertTrue(text.contains("Wort1 ") && text.contains("Wort450") && text.contains("Wort900"), "\(template)")
        }
    }

    func testNothingIsDrawnOutsideThePage() {
        var resume = Self.resume
        resume.personal.fullName = "Oleksandra-Anastasiia Kovalenko-Shevchenko"
        resume.personal.title = "Senior Marketing and Communications Manager for Central Europe"
        resume.personal.email = "oleksandra.kovalenko-shevchenko@longcompanyname.example.com"
        let page = CGRect(origin: .zero, size: CVPageLayout.size)
        for template in CVTemplate.allCases {
            let layout = CVPageDesigner.layout(CVPageContent(resume: resume, language: .german, design: CVDesign(template: template)))
            for item in layout.pages.flatMap({ $0 }) {
                switch item {
                case .text(_, let rect), .box(let rect, _, _), .outline(let rect, _, _, _), .photo(_, let rect, _):
                    XCTAssertTrue(page.insetBy(dx: -0.5, dy: -0.5).contains(rect), "\(template): \(rect)")
                }
            }
        }
    }

    func testEmptySectionsStayOutOfTheFileAndShowOnScreen() {
        for template in CVTemplate.allCases {
            let design = CVDesign(template: template)
            let file = CVPageDesigner.layout(CVPageContent(resume: .empty, language: .german, design: design))
            XCTAssertNil(file.places[.experience])
            let screen = CVPageDesigner.layout(CVPageContent(resume: .empty, language: .german, design: design, showsGaps: true, nameHint: "Name", titleHint: "Beruf"))
            XCTAssertEqual(Set(screen.places.keys), Set(CVSection.allCases), "\(template)")
        }
    }

    private func pdf(_ resume: CVResume, template: CVTemplate) throws -> PDFDocument {
        let url = try CVPageDesigner.layout(CVPageContent(resume: resume, language: .german, design: CVDesign(template: template)))
            .writePDF(filename: "\(template)-\(UUID().uuidString).pdf", title: "CV")
        defer { try? FileManager.default.removeItem(at: url) }
        return try XCTUnwrap(PDFDocument(data: Data(contentsOf: url)))
    }

    static let resume: CVResume = {
        var resume = CVResume.empty
        resume.personal = CVPersonal(
            fullName: "Olena Kovalenko", title: "Marketing Manager", email: "olena@example.com", phone: "+41 79 123 45 67",
            location: "Zürich, ZH", summary: "Marketing Managerin mit sechs Jahren Erfahrung in digitalen Kampagnen für Handel und Finanzbranche. Schwerpunkte sind bezahlte Suche, Webanalyse und die Führung kleiner Teams."
        )
        resume.experience = [
            CVExperience(role: "Marketing Manager", company: "Helvetia Digital AG", period: "03.2022 – дотепер", location: "Zürich",
                         achievements: "• Leitung eines Teams von vier Personen\n• Anfragen über Google Ads um 38 % gesteigert\n• Jahresbudget von 240 000 CHF verantwortet"),
            CVExperience(role: "Online Marketing Specialist", company: "Rozetka", period: "06.2018 – 02.2022", location: "Kyjiw",
                         achievements: "Aufbau der Webanalyse\nNewsletter mit 120 000 Empfängern betreut")
        ]
        resume.education = [CVEducation(school: "Universität Zürich", degree: "CAS Digital Marketing", period: "2023", details: ""),
                            CVEducation(school: "KNEU Kyjiw", degree: "Master in Wirtschaft", period: "2012 – 2017", details: "Schwerpunkt Marketing")]
        resume.skills = ["Google Ads", "Webanalyse", "SEO", "Teamführung", "E-Mail-Marketing", "Figma"]
        resume.languages = [CVLanguage(name: "Ukrainisch", level: "Muttersprache"), CVLanguage(name: "Deutsch", level: "B2"), CVLanguage(name: "Englisch", level: "C1")]
        return resume
    }()
}
