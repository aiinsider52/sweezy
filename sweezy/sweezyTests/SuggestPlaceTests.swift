import Testing
@testable import sweezy

/// The form for a new place on the map: what is still missing, the category guessed from the name, the ready phrases.
@MainActor
struct SuggestPlaceTests {
    @Test func theNamePicksTheCategoryUntilSomebodyDoes() {
        var draft = SuggestPlaceDraft(country: .switzerland)
        #expect(draft.category == .community)
        draft.name = "Українська суботня школа"
        #expect(draft.category == .school)
        draft.choose(.social)
        draft.name = "Православна церква"
        #expect(draft.category == .social, "a choice made by hand stays")

        #expect(PlaceSuggestionCategory.guess(from: "Православна церква") == .religious)
        #expect(PlaceSuggestionCategory.guess(from: "Мовна школа Migros") == .language)
        #expect(PlaceSuggestionCategory.guess(from: "Безкоштовна юридична допомога") == .legalAid)
        #expect(PlaceSuggestionCategory.guess(from: "Tafel Zürich") == .food)
        #expect(PlaceSuggestionCategory.guess(from: "Ukrainischer Verein Bern") == .community)
        #expect(PlaceSuggestionCategory.guess(from: "Dnipro") == nil)
    }

    @Test func namesWhatIsMissing() {
        var draft = SuggestPlaceDraft(country: .germany)
        #expect(draft.missing == [.name, .postcode, .town, .street, .about])
        draft.name = "Kita Sonne"
        draft.address = PostalAddress(street: "Hauptstrasse 1", postcode: "8001", town: "Berlin")
        #expect(draft.missing == [.postcode, .about], "a German postcode has five digits")
        #expect(draft.isDone(.name) && !draft.isDone(.address))
        draft.address.postcode = "10115"
        #expect(draft.isDone(.address))
        draft.about = "Kostenlos."
        #expect(draft.missing.isEmpty)
        draft.phone.enter("30")
        #expect(draft.missing == [.phone], "half a phone is not sent")
        draft.phone.enter("30 1234567")
        #expect(draft.missing.isEmpty)
        let payload = draft.payload(subdivision: "DE-BE")
        #expect(payload.phone == "+49 30 1234567")
        #expect(payload.website == nil)
        #expect(payload.countryCode == "DE" && payload.subdivisionCode == "DE-BE")
    }

    @Test func readyPhrasesComeAndGo() {
        var draft = SuggestPlaceDraft(country: .switzerland)
        draft.toggle("Безкоштовно")
        #expect(draft.about == "Безкоштовно.")
        draft.toggle("Потрібен запис")
        #expect(draft.about == "Безкоштовно. Потрібен запис.")
        draft.toggle("Безкоштовно")
        #expect(draft.about == "Потрібен запис.")
        draft.toggle("Потрібен запис")
        #expect(draft.about.isEmpty)
        draft.about = "Уроки щосуботи"
        draft.toggle("Безкоштовно")
        #expect(draft.about == "Уроки щосуботи. Безкоштовно.")
        #expect(draft.has("безкоштовно"))
    }
}
