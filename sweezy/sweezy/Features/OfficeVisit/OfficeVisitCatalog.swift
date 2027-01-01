import Foundation

/// Text in the three app languages. Office content is short and bundled, so it works offline.
struct TriText: Hashable {
    let uk: String
    let en: String
    let de: String

    var text: String {
        switch AppLanguage.current {
        case .uk: return uk
        case .de: return de
        case .en: return en
        }
    }
}

/// A German sentence to show the clerk or play aloud, with its meaning in the app language.
struct OfficePhrase: Hashable, Identifiable {
    let german: String
    let meaning: TriText
    var id: String { german }
}

/// One kind of office: what it is for, what to bring, what to say.
struct OfficeGuide: Hashable, Identifiable {
    let id: String
    let country: ResidenceCountry
    /// Name as it appears on signs and websites, e.g. "Bürgeramt".
    let nativeName: String
    let title: TriText
    let purpose: TriText
    let icon: String
    let documents: [TriText]
    let phrases: [OfficePhrase]
    let tips: [TriText]
    /// Where the rules for this office are published, so the user can confirm details.
    let sourceURL: URL

    /// Common sentences first, then the ones for this office.
    var allPhrases: [OfficePhrase] { phrases + OfficeVisitCatalog.commonPhrases }

    /// Search term for Apple Maps.
    var mapQuery: String { nativeName.components(separatedBy: " / ").first ?? nativeName }

    /// Voice for the phrases: Swiss German spelling reads fine with a standard German voice.
    var speechLanguage: String { country == .austria ? "de-AT" : country == .switzerland ? "de-CH" : "de-DE" }
}

enum OfficeVisitCatalog {
    static func offices(for country: ResidenceCountry) -> [OfficeGuide] {
        all.filter { $0.country == country }
    }

    static let commonPhrases: [OfficePhrase] = [
        OfficePhrase(german: "Guten Tag, ich habe einen Termin um … Uhr.", meaning: TriText(uk: "Добрий день, у мене запис на … годину.", en: "Good day, I have an appointment at … o'clock.", de: "Guten Tag, ich habe einen Termin um … Uhr.")),
        OfficePhrase(german: "Ich spreche nur wenig Deutsch. Können Sie bitte langsamer sprechen?", meaning: TriText(uk: "Я погано говорю німецькою. Можете говорити повільніше?", en: "I only speak a little German. Could you speak more slowly, please?", de: "Ich spreche nur wenig Deutsch. Können Sie bitte langsamer sprechen?")),
        OfficePhrase(german: "Können Sie mir das bitte aufschreiben?", meaning: TriText(uk: "Можете мені це записати?", en: "Could you write that down for me, please?", de: "Können Sie mir das bitte aufschreiben?")),
        OfficePhrase(german: "Welche Unterlagen fehlen noch?", meaning: TriText(uk: "Яких документів ще бракує?", en: "Which documents are still missing?", de: "Welche Unterlagen fehlen noch?")),
        OfficePhrase(german: "Bis wann muss ich das einreichen?", meaning: TriText(uk: "До якого числа це треба подати?", en: "By when do I have to submit this?", de: "Bis wann muss ich das einreichen?")),
        OfficePhrase(german: "Kann ich bitte eine Bestätigung bekommen?", meaning: TriText(uk: "Можна мені підтвердження?", en: "Could I get a confirmation, please?", de: "Kann ich bitte eine Bestätigung bekommen?")),
        OfficePhrase(german: "Darf eine Person zum Übersetzen mitkommen?", meaning: TriText(uk: "Чи може зі мною прийти людина, яка перекладатиме?", en: "May someone come with me to translate?", de: "Darf eine Person zum Übersetzen mitkommen?")),
    ]

    private static let registerPhrase = OfficePhrase(german: "Ich möchte mich anmelden. Ich bin neu hier.", meaning: TriText(uk: "Я хочу зареєструватися. Я тут нещодавно.", en: "I would like to register. I am new here.", de: "Ich möchte mich anmelden. Ich bin neu hier."))
    private static let jobSeekerPhrase = OfficePhrase(german: "Ich möchte mich als arbeitssuchend melden.", meaning: TriText(uk: "Я хочу стати на облік як людина, що шукає роботу.", en: "I would like to register as a job seeker.", de: "Ich möchte mich als arbeitssuchend melden."))

    static let all: [OfficeGuide] = [
        // MARK: Switzerland
        OfficeGuide(
            id: "ch-residents-office",
            country: .switzerland,
            nativeName: "Einwohnerkontrolle / Einwohnerdienste",
            title: TriText(uk: "Громада: реєстрація адреси", en: "Municipality: address registration", de: "Gemeinde: Anmeldung"),
            purpose: TriText(
                uk: "Реєстрація проживання в громаді після переїзду. Зазвичай протягом 14 днів; точний строк дивіться на сайті своєї громади.",
                en: "Registering where you live after moving in. Usually within 14 days; check your municipality's website for the exact rule.",
                de: "Anmeldung des Wohnsitzes nach dem Umzug. Meist innert 14 Tagen; die genaue Frist steht auf der Website der Gemeinde."
            ),
            icon: "house.and.flag.fill",
            documents: [
                TriText(uk: "Паспорт або ID-картка", en: "Passport or ID card", de: "Pass oder Identitätskarte"),
                TriText(uk: "Дозвіл на проживання або рішення SEM (наприклад, статус S)", en: "Residence permit or SEM decision (e.g. status S)", de: "Aufenthaltsbewilligung oder SEM-Entscheid (z. B. Status S)"),
                TriText(uk: "Договір оренди або підтвердження від житлодавця", en: "Rental contract or confirmation from your host", de: "Mietvertrag oder Bestätigung der Unterkunft"),
                TriText(uk: "Свідоцтва про народження й шлюб для членів сім'ї", en: "Birth and marriage certificates for family members", de: "Geburts- und Eheschein für Familienangehörige"),
                TriText(uk: "Підтвердження медичного страхування, якщо вже є", en: "Proof of health insurance, if you have it", de: "Nachweis der Krankenversicherung, falls vorhanden"),
            ],
            phrases: [registerPhrase],
            tips: [
                TriText(uk: "Багато громад приймають лише за записом — перевірте сайт або зателефонуйте.", en: "Many municipalities work by appointment only; check the website or call ahead.", de: "Viele Gemeinden arbeiten nur mit Termin; Website prüfen oder vorher anrufen."),
                TriText(uk: "Візьміть копії документів — так швидше.", en: "Bring copies of your documents; it speeds things up.", de: "Kopien der Unterlagen mitnehmen; das geht schneller."),
            ],
            sourceURL: URL(string: "https://www.ch.ch/en/housing/moving/")!
        ),
        OfficeGuide(
            id: "ch-migration-office",
            country: .switzerland,
            nativeName: "Migrationsamt",
            title: TriText(uk: "Міграційна служба кантону", en: "Cantonal migration office", de: "Kantonales Migrationsamt"),
            purpose: TriText(
                uk: "Дозволи на проживання: продовження, зміна адреси чи роботи, біометрія, питання щодо статусу S.",
                en: "Residence permits: renewals, changes of address or job, biometrics, status S questions.",
                de: "Aufenthaltsbewilligungen: Verlängerung, Adress- oder Stellenwechsel, Biometrie, Fragen zum Status S."
            ),
            icon: "person.text.rectangle.fill",
            documents: [
                TriText(uk: "Паспорт", en: "Passport", de: "Pass"),
                TriText(uk: "Чинний дозвіл (картка S, B тощо)", en: "Current permit card (S, B, etc.)", de: "Aktueller Ausweis (S, B usw.)"),
                TriText(uk: "Лист-запрошення або номер справи", en: "Invitation letter or case number", de: "Einladung oder Dossiernummer"),
                TriText(uk: "Договір оренди", en: "Rental contract", de: "Mietvertrag"),
                TriText(uk: "Трудовий договір, якщо працюєте", en: "Employment contract, if you work", de: "Arbeitsvertrag, falls Sie arbeiten"),
            ],
            phrases: [
                OfficePhrase(german: "Ich möchte meine Bewilligung verlängern.", meaning: TriText(uk: "Я хочу продовжити свій дозвіл.", en: "I would like to renew my permit.", de: "Ich möchte meine Bewilligung verlängern.")),
                OfficePhrase(german: "Ich habe eine neue Arbeitsstelle. Was muss ich melden?", meaning: TriText(uk: "У мене нова робота. Що я маю повідомити?", en: "I have a new job. What do I need to report?", de: "Ich habe eine neue Arbeitsstelle. Was muss ich melden?")),
            ],
            tips: [
                TriText(uk: "Подавайте на продовження заздалегідь: додайте дату закінчення дозволу в «Мої терміни».", en: "Apply for renewal early: add your permit's expiry date to My deadlines.", de: "Verlängerung früh beantragen: Ablaufdatum unter «Meine Fristen» eintragen."),
                TriText(uk: "Зберігайте всі листи від служби — у них номер справи.", en: "Keep every letter from the office; it carries your case number.", de: "Alle Briefe aufbewahren; darauf steht die Dossiernummer."),
            ],
            sourceURL: URL(string: "https://www.sem.admin.ch/sem/en/home/sem/kontakt/kantonale_behoerden.html")!
        ),
        OfficeGuide(
            id: "ch-rav",
            country: .switzerland,
            nativeName: "RAV (Regionales Arbeitsvermittlungszentrum)",
            title: TriText(uk: "RAV: центр зайнятості", en: "RAV: job centre", de: "RAV: Arbeitsvermittlung"),
            purpose: TriText(
                uk: "Реєстрація як особи, що шукає роботу, консультації та курси. Після звільнення реєструйтеся якомога раніше.",
                en: "Registering as a job seeker, advice and courses. After losing a job, register as early as possible.",
                de: "Anmeldung als stellensuchend, Beratung und Kurse. Nach einer Kündigung möglichst früh anmelden."
            ),
            icon: "briefcase.fill",
            documents: [
                TriText(uk: "Паспорт і дозвіл на проживання", en: "Passport and residence permit", de: "Pass und Aufenthaltsbewilligung"),
                TriText(uk: "Картка AHV (номер соцстрахування)", en: "AHV card (social insurance number)", de: "AHV-Ausweis"),
                TriText(uk: "Резюме (CV) і дипломи", en: "CV and diplomas", de: "Lebenslauf und Diplome"),
                TriText(uk: "Трудовий договір і лист про звільнення, якщо є", en: "Employment contract and notice of termination, if any", de: "Arbeitsvertrag und Kündigung, falls vorhanden"),
                TriText(uk: "Підтвердження пошуку роботи (відгуки)", en: "Proof of job applications", de: "Nachweis der Arbeitsbemühungen"),
            ],
            phrases: [jobSeekerPhrase],
            tips: [
                TriText(uk: "Ведіть список відгуків на вакансії з датами — RAV його перевіряє.", en: "Keep a dated list of your job applications; the RAV checks it.", de: "Bewerbungen mit Datum notieren; das RAV prüft sie."),
            ],
            sourceURL: URL(string: "https://www.arbeit.swiss/secoalv/en/home.html")!
        ),

        // MARK: Germany
        OfficeGuide(
            id: "de-buergeramt",
            country: .germany,
            nativeName: "Bürgeramt / Bürgerbüro",
            title: TriText(uk: "Bürgeramt: реєстрація адреси (Anmeldung)", en: "Bürgeramt: address registration (Anmeldung)", de: "Bürgeramt: Anmeldung"),
            purpose: TriText(
                uk: "Anmeldung — реєстрація адреси протягом 2 тижнів після заселення. Після неї ви отримуєте Meldebescheinigung.",
                en: "Anmeldung: registering your address within 2 weeks of moving in. You receive a Meldebescheinigung.",
                de: "Anmeldung des Wohnsitzes innerhalb von 2 Wochen nach dem Einzug. Danach gibt es die Meldebescheinigung."
            ),
            icon: "house.and.flag.fill",
            documents: [
                TriText(uk: "Паспорт", en: "Passport", de: "Reisepass"),
                TriText(uk: "Wohnungsgeberbestätigung — підтвердження від власника житла", en: "Wohnungsgeberbestätigung (landlord's confirmation)", de: "Wohnungsgeberbestätigung"),
                TriText(uk: "Заповнений бланк Anmeldung", en: "Completed registration form", de: "Ausgefülltes Anmeldeformular"),
                TriText(uk: "Підтвердження запису (Termin)", en: "Appointment confirmation", de: "Terminbestätigung"),
                TriText(uk: "Свідоцтва про народження й шлюб для членів сім'ї", en: "Birth and marriage certificates for family members", de: "Geburts- und Heiratsurkunden der Familie"),
            ],
            phrases: [registerPhrase],
            tips: [
                TriText(uk: "Записи швидко розбирають: перевіряйте сайт міста вранці.", en: "Appointments go fast; check the city's booking site in the morning.", de: "Termine sind schnell weg; morgens auf der Website der Stadt schauen."),
                TriText(uk: "Без Wohnungsgeberbestätigung вас не зареєструють.", en: "Without the Wohnungsgeberbestätigung you cannot register.", de: "Ohne Wohnungsgeberbestätigung keine Anmeldung."),
            ],
            sourceURL: URL(string: "https://www.germany4ukraine.de/EN/startseite_node.html")!
        ),
        OfficeGuide(
            id: "de-auslaenderbehoerde",
            country: .germany,
            nativeName: "Ausländerbehörde",
            title: TriText(uk: "Ausländerbehörde: дозвіл на проживання", en: "Ausländerbehörde: residence permit", de: "Ausländerbehörde: Aufenthalt"),
            purpose: TriText(
                uk: "Видає й продовжує Aufenthaltserlaubnis (для українців — за §24), Fiktionsbescheinigung, дозвіл на роботу.",
                en: "Issues and renews the residence permit (for Ukrainians under §24), Fiktionsbescheinigung and work permission.",
                de: "Erteilt und verlängert die Aufenthaltserlaubnis (für Ukrainer nach §24), Fiktionsbescheinigung und Arbeitserlaubnis."
            ),
            icon: "person.text.rectangle.fill",
            documents: [
                TriText(uk: "Паспорт", en: "Passport", de: "Reisepass"),
                TriText(uk: "Чинний титул або Fiktionsbescheinigung", en: "Current permit or Fiktionsbescheinigung", de: "Aktueller Aufenthaltstitel oder Fiktionsbescheinigung"),
                TriText(uk: "Біометричне фото", en: "Biometric photo", de: "Biometrisches Passfoto"),
                TriText(uk: "Meldebescheinigung", en: "Meldebescheinigung (registration certificate)", de: "Meldebescheinigung"),
                TriText(uk: "Договір оренди", en: "Rental contract", de: "Mietvertrag"),
                TriText(uk: "Довідка про доходи або рішення Jobcenter", en: "Proof of income or Jobcenter decision", de: "Einkommensnachweis oder Bescheid vom Jobcenter"),
            ],
            phrases: [
                OfficePhrase(german: "Ich möchte meine Aufenthaltserlaubnis verlängern.", meaning: TriText(uk: "Я хочу продовжити свій дозвіл на проживання.", en: "I would like to extend my residence permit.", de: "Ich möchte meine Aufenthaltserlaubnis verlängern.")),
                OfficePhrase(german: "Darf ich mit diesem Dokument arbeiten?", meaning: TriText(uk: "Чи можу я працювати з цим документом?", en: "Am I allowed to work with this document?", de: "Darf ich mit diesem Dokument arbeiten?")),
            ],
            tips: [
                TriText(uk: "Якщо дозвіл закінчується, а запису немає — напишіть у відомство заздалегідь і збережіть лист.", en: "If your permit is expiring and you have no appointment, write to the office early and keep the email.", de: "Läuft der Titel ab und es gibt keinen Termin: früh schriftlich melden und die E-Mail aufbewahren."),
            ],
            sourceURL: URL(string: "https://www.germany4ukraine.de/EN/einreise-aufenthalt-und-rueckkehr/ukraine-aufenthaltserlaubnis/seite_node.html")!
        ),
        OfficeGuide(
            id: "de-jobcenter",
            country: .germany,
            nativeName: "Jobcenter",
            title: TriText(uk: "Jobcenter: допомога й робота", en: "Jobcenter: benefits and work", de: "Jobcenter: Grundsicherung und Arbeit"),
            purpose: TriText(
                uk: "Grundsicherung (раніше Bürgergeld), оплата житла, пошук роботи й курси. Подавайте документи вчасно — від цього залежать виплати.",
                en: "Grundsicherung (formerly Bürgergeld), housing costs, job search and courses. Submit documents on time; payments depend on it.",
                de: "Grundsicherung (früher Bürgergeld), Kosten der Unterkunft, Arbeitssuche und Kurse. Unterlagen rechtzeitig einreichen."
            ),
            icon: "eurosign.circle.fill",
            documents: [
                TriText(uk: "Паспорт і дозвіл на проживання", en: "Passport and residence permit", de: "Reisepass und Aufenthaltstitel"),
                TriText(uk: "Meldebescheinigung", en: "Meldebescheinigung", de: "Meldebescheinigung"),
                TriText(uk: "Договір оренди й рахунок за комунальні послуги", en: "Rental contract and utility costs", de: "Mietvertrag und Nebenkosten"),
                TriText(uk: "Виписки з банківського рахунку за останні місяці", en: "Recent bank statements", de: "Aktuelle Kontoauszüge"),
                TriText(uk: "Довідки про доходи, якщо працюєте", en: "Proof of income, if you work", de: "Einkommensnachweise, falls Sie arbeiten"),
                TriText(uk: "Підтвердження медичного страхування", en: "Proof of health insurance", de: "Nachweis der Krankenversicherung"),
            ],
            phrases: [
                jobSeekerPhrase,
                OfficePhrase(german: "Ich habe einen Brief bekommen und verstehe ihn nicht.", meaning: TriText(uk: "Я отримав(ла) лист і не розумію його.", en: "I received a letter and don't understand it.", de: "Ich habe einen Brief bekommen und verstehe ihn nicht.")),
            ],
            tips: [
                TriText(uk: "Здавайте документи під підпис або через онлайн-кабінет і зберігайте підтвердження.", en: "Hand in documents against a receipt or via the online portal and keep the confirmation.", de: "Unterlagen gegen Eingangsbestätigung oder online einreichen und Nachweis aufbewahren."),
                TriText(uk: "Незрозумілий лист? Сфотографуйте його в «Розбери лист».", en: "Letter you don't understand? Photograph it in Explain a letter.", de: "Brief unklar? Mit «Brief erklären» fotografieren."),
            ],
            sourceURL: URL(string: "https://www.arbeitsagentur.de/en/ukraine")!
        ),

        // MARK: Austria
        OfficeGuide(
            id: "at-meldeamt",
            country: .austria,
            nativeName: "Meldeservice / Meldeamt",
            title: TriText(uk: "Meldezettel: реєстрація адреси", en: "Meldezettel: address registration", de: "Meldezettel: Anmeldung"),
            purpose: TriText(
                uk: "Реєстрація проживання протягом 3 днів після заселення. Отримуєте Meldebestätigung.",
                en: "Registering where you live within 3 days of moving in. You receive a Meldebestätigung.",
                de: "Anmeldung des Wohnsitzes innerhalb von 3 Tagen nach dem Einzug. Sie erhalten eine Meldebestätigung."
            ),
            icon: "house.and.flag.fill",
            documents: [
                TriText(uk: "Паспорт", en: "Passport", de: "Reisepass"),
                TriText(uk: "Бланк Meldezettel, підписаний власником житла", en: "Meldezettel form signed by your landlord or host", de: "Meldezettel, vom Unterkunftgeber unterschrieben"),
                TriText(uk: "Свідоцтва про народження для дітей", en: "Children's birth certificates", de: "Geburtsurkunden der Kinder"),
            ],
            phrases: [registerPhrase],
            tips: [
                TriText(uk: "Підпис власника житла обов'язковий — візьміть його заздалегідь.", en: "The landlord's signature is required; get it before you go.", de: "Die Unterschrift des Unterkunftgebers ist Pflicht; vorher einholen."),
            ],
            sourceURL: URL(string: "https://www.oesterreich.gv.at/en/landingpages/meldewesen")!
        ),
        OfficeGuide(
            id: "at-residence",
            country: .austria,
            nativeName: "Bezirkshauptmannschaft / Magistrat",
            title: TriText(uk: "Відомство з питань перебування", en: "Residence authority", de: "Aufenthaltsbehörde"),
            purpose: TriText(
                uk: "Питання перебування й документів. Хто саме відповідає, залежить від землі та округу — перевірте на сайті.",
                en: "Residence and document matters. Which office is responsible depends on the state and district; check online.",
                de: "Fragen zu Aufenthalt und Dokumenten. Zuständigkeit hängt von Bundesland und Bezirk ab; online prüfen."
            ),
            icon: "person.text.rectangle.fill",
            documents: [
                TriText(uk: "Паспорт", en: "Passport", de: "Reisepass"),
                TriText(uk: "Чинна картка (наприклад, Ausweis für Vertriebene)", en: "Current card (e.g. Ausweis für Vertriebene)", de: "Aktueller Ausweis (z. B. Ausweis für Vertriebene)"),
                TriText(uk: "Meldebestätigung", en: "Meldebestätigung", de: "Meldebestätigung"),
                TriText(uk: "Біометричне фото", en: "Biometric photo", de: "Biometrisches Passfoto"),
                TriText(uk: "Підтвердження доходу й страхування", en: "Proof of income and insurance", de: "Einkommens- und Versicherungsnachweis"),
            ],
            phrases: [
                OfficePhrase(german: "Ich möchte meinen Aufenthaltstitel verlängern.", meaning: TriText(uk: "Я хочу продовжити свій дозвіл на перебування.", en: "I would like to extend my residence permit.", de: "Ich möchte meinen Aufenthaltstitel verlängern.")),
            ],
            tips: [
                TriText(uk: "Уточніть заздалегідь, чи потрібен запис і чи приймають у вашому окрузі.", en: "Check in advance whether you need an appointment and which district office handles your case.", de: "Vorher klären, ob ein Termin nötig ist und welche Bezirksstelle zuständig ist."),
            ],
            sourceURL: URL(string: "https://www.bbu.gv.at/ukraine-info-faq-ukrainian")!
        ),
        OfficeGuide(
            id: "at-ams",
            country: .austria,
            nativeName: "AMS (Arbeitsmarktservice)",
            title: TriText(uk: "AMS: служба зайнятості", en: "AMS: employment service", de: "AMS: Arbeitsmarktservice"),
            purpose: TriText(
                uk: "Реєстрація як особи, що шукає роботу, вакансії, курси німецької та перекваліфікація.",
                en: "Registering as a job seeker, vacancies, German courses and retraining.",
                de: "Anmeldung als arbeitssuchend, Stellen, Deutschkurse und Umschulungen."
            ),
            icon: "briefcase.fill",
            documents: [
                TriText(uk: "Паспорт і картка перебування", en: "Passport and residence card", de: "Reisepass und Aufenthaltsausweis"),
                TriText(uk: "Meldebestätigung", en: "Meldebestätigung", de: "Meldebestätigung"),
                TriText(uk: "Номер соцстрахування (e-card)", en: "Social insurance number (e-card)", de: "Sozialversicherungsnummer (e-card)"),
                TriText(uk: "Резюме (CV) і дипломи", en: "CV and diplomas", de: "Lebenslauf und Zeugnisse"),
            ],
            phrases: [jobSeekerPhrase],
            tips: [
                TriText(uk: "Попросіть направлення на курс німецької — для багатьох він безкоштовний.", en: "Ask about a referral to a German course; for many people it is free.", de: "Nach einem Deutschkurs fragen; für viele ist er kostenlos."),
            ],
            sourceURL: URL(string: "https://www.ams.at/arbeitsuchende/arbeitslos-was-tun")!
        ),
    ]
}
