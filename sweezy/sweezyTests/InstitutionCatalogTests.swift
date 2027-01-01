import XCTest
@testable import sweezy

final class InstitutionCatalogTests: XCTestCase {
    private func names(_ text: String, limit: Int = 5) async -> [String] {
        await InstitutionCatalog.shared.matches(text, limit: limit).map(\.name)
    }

    func testCityIsFoundInUkrainianRussianAndLatinLetters() async {
        for typed in ["Київ", "Киев", "киев", "Kiev", "Kiew"] {
            let found = await InstitutionCatalog.shared.matches(typed)
            XCTAssertEqual(found.count, 5, typed)
            XCTAssertTrue(found.allSatisfy { $0.city == "Київ" || $0.name.contains("Київ") }, "\(typed): \(found.map(\.name))")
        }
    }

    func testShortNamesComeFirst() async {
        let kneu = await names("КНЕУ")
        XCTAssertEqual(kneu.first, "Київський національний економічний університет імені Вадима Гетьмана")
        let eth = await names("ETHZ")
        XCTAssertEqual(eth.first, "ETH Zürich")
        let zhaw = await names("zhaw")
        XCTAssertEqual(zhaw.first, "Zürcher Hochschule für Angewandte Wissenschaften")
    }

    func testRussianSpellingFindsTheUkrainianName() async {
        let shevchenko = await names("киевский университет Шевченко")
        XCTAssertTrue(shevchenko.contains("Київський національний університет імені Тараса Шевченка"), "\(shevchenko)")
        let politech = await names("львовская политехника")
        XCTAssertTrue(politech.contains("Національний університет \"Львівська політехніка\""), "\(politech)")
        let medical = await names("харьковский медицинский университет")
        XCTAssertTrue(medical.contains { $0.contains("Харківський") && $0.contains("медичний") }, "\(medical)")
    }

    func testNeighbouringCountries() async {
        let zurich = await names("цюрих")
        XCTAssertTrue(zurich.contains("Universität Zürich"), "\(zurich)")
        let vienna = await names("Universität Wien")
        XCTAssertEqual(vienna.first, "Universität Wien")
        let munich = await names("Munchen")
        XCTAssertFalse(munich.isEmpty)
    }

    func testNothingForOneLetterOrNonsense() async {
        for typed in ["", " ", "К", "ывапролд", "qqqq"] {
            let found = await names(typed)
            XCTAssertTrue(found.isEmpty, typed)
        }
    }

    func testCityIsWrittenOnlyWhenTheNameDoesNotSayIt() {
        XCTAssertEqual(Institution(country: "UA", rank: 0, name: "Академія добробут", city: "Київ").written, "Академія добробут, Київ")
        XCTAssertEqual(Institution(country: "UA", rank: 0, name: "Київський міжнародний університет", city: "Київ").written, "Київський міжнародний університет")
        XCTAssertEqual(Institution(country: "CH", rank: 0, name: "Klubschule Migros", city: "").written, "Klubschule Migros")
    }

    func testFileIsCompleteAndFastToSearch() async {
        await InstitutionCatalog.shared.prepare()
        let all = await InstitutionCatalog.shared.matches("університет", limit: 10_000)
        XCTAssertGreaterThan(all.count, 300)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count, "rows of a list need different ids")
        let start = Date()
        for typed in ["ки", "харків університет", "hochschule", "медичн"] { _ = await names(typed) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.2, "four searches in a debug build")
    }
}
