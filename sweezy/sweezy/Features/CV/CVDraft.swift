import SwiftUI
import ImageIO
import Vision

/// The CV being written: it is saved while the person types and comes back the next time.
@MainActor
final class CVDraft: ObservableObject {
    /// A German version belongs to the text it was made from. Any change to that text makes it out of date.
    private struct Translation: Codable {
        let source: CVResume
        let german: CVResume
    }

    @Published var resume = CVResume.empty {
        didSet { if resume != oldValue { changed() } }
    }
    @Published private(set) var photo: UIImage?
    @Published private var translation: Translation?

    /// Where a second CV lies: one was written before signing in and the account has its own. Only the person can say which one stays.
    @Published private(set) var other: String?

    private var owner = CVDraft.guest
    /// What lies on the phone, or what the screen opened with. A CV nobody has touched is not saved, so that it does not count as one.
    private var lastSaved = CVResume.empty
    private var isLoaded = false
    private var saving: Task<Void, Never>?

    private static let guest = "guest"
    private static func owner(email: String) -> String { email.isEmpty ? guest : email.lowercased() }
    private static func key(_ owner: String) -> String { "cv_saved_data_\(owner)" }
    private static func translationKey(_ owner: String) -> String { "cv_german_\(owner)" }

    func load(email: String, name: String) {
        guard !isLoaded else { return }
        let account = Self.owner(email: email)
        if account != Self.guest, Self.isWritten(Self.guest) {
            // Written before signing in: it moves to the account, unless there is a CV already.
            let isMoved = !Self.isWritten(account) && Self.moveGuest(to: account)
            if !isMoved { other = Self.guest }
        }
        open(account, email: email, name: name)
        isLoaded = true
    }

    private func open(_ owner: String, email: String = "", name: String = "") {
        self.owner = owner
        let saved = Self.stored(owner)
        var draft = saved ?? .empty
        if saved == nil {
            draft.personal.fullName = name.trimmed
            // A forwarding address made by Apple says nothing to an employer.
            if email.contains("@"), !email.hasSuffix("privaterelay.appleid.com") { draft.personal.email = email }
            draft.languages = [CVLanguage(name: CVLanguageCatalog.name("uk"), level: CVLanguageLevel.native.stored)]
        }
        lastSaved = draft
        resume = draft
        translation = ProtectedLocalStore.data(for: Self.translationKey(owner)).flatMap { try? JSONDecoder().decode(Translation.self, from: $0) }
        photo = Self.photoURL(owner).flatMap { try? Data(contentsOf: $0) }.flatMap { CVPhoto.prepare($0) }
    }

    // MARK: Signing in

    var isOfAccount: Bool { owner != Self.guest }

    /// Signing in is possible while the CV is open. What was written so far goes along, or waits for an answer when the account has a CV.
    func signIn(email: String, name: String) {
        let account = Self.owner(email: email)
        guard isLoaded, owner == Self.guest, account != Self.guest else { return }
        save()
        guard resume == lastSaved else { return }
        if Self.isWritten(Self.guest), Self.isWritten(account) {
            other = account
        } else {
            // A photo can be there before the first word.
            if let url = Self.photoURL(account), !FileManager.default.fileExists(atPath: url.path) { Self.movePhoto(to: account) }
            isLoaded = false
            load(email: email, name: name)
        }
    }

    func showOther() {
        guard let next = other else { return }
        save()
        guard resume == lastSaved else { return }
        other = owner
        open(next)
    }

    /// The CV on the screen stays, the other one is deleted.
    func keepShown() {
        guard let other else { return }
        if isOfAccount {
            Self.erase(other)
        } else {
            save()
            guard Self.moveGuest(to: other) else { return }
            if photo == nil { Self.erasePhoto(other) }
            owner = other
        }
        self.other = nil
    }

    /// False when the CV could not be written. Then everything is still where it was.
    private static func moveGuest(to account: String) -> Bool {
        guard let cv = ProtectedLocalStore.data(for: key(guest)), (try? ProtectedLocalStore.write(cv, for: key(account))) != nil else { return false }
        if let german = ProtectedLocalStore.data(for: translationKey(guest)) {
            try? ProtectedLocalStore.write(german, for: translationKey(account))
        } else {
            ProtectedLocalStore.remove(translationKey(account))
        }
        movePhoto(to: account)
        erase(guest)
        return true
    }

    private static func movePhoto(to account: String) {
        guard let from = photoURL(guest), let to = photoURL(account), let picture = try? Data(contentsOf: from) else { return }
        writePhoto(picture, to: to)
        erasePhoto(guest)
    }

    private static func erase(_ owner: String) {
        ProtectedLocalStore.remove(key(owner))
        ProtectedLocalStore.remove(translationKey(owner))
        erasePhoto(owner)
    }

    /// The app itself fills in the first language, and earlier versions saved a CV that was only opened.
    private static func isWritten(_ owner: String) -> Bool {
        guard let cv = stored(owner) else { return false }
        let person = cv.personal
        let texts = [person.fullName, person.title, person.email, person.phone, person.location, person.summary, cv.link] + cv.skills + cv.hobbies
        return !cv.experience.isEmpty || !cv.education.isEmpty || cv.languages.count > 1 || texts.contains { !$0.trimmed.isEmpty }
    }

    /// Whether a CV with something in it is kept on this phone for this account.
    static func isSaved(email: String) -> Bool {
        stored(owner(email: email)).map { $0 != CVResume() } ?? false
    }

    /// The CV as it lies on this phone, for pages that only read it.
    static func saved(email: String) -> CVResume? { stored(owner(email: email)) }

    private static func stored(_ owner: String) -> CVResume? {
        let key = key(owner)
        guard var cv = ProtectedLocalStore.data(for: key, migratingFrom: key).flatMap({ try? JSONDecoder().decode(CVResume.self, from: $0) }) else { return nil }
        // Earlier versions kept empty rows for the form.
        cv.experience.removeAll { $0.role.trimmed.isEmpty && $0.company.trimmed.isEmpty && $0.achievements.trimmed.isEmpty }
        cv.education.removeAll { $0.school.trimmed.isEmpty && $0.degree.trimmed.isEmpty }
        return cv
    }

    private func changed() {
        guard isLoaded else { return }
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { self?.save() }
        }
    }

    func save() {
        saving?.cancel()
        guard isLoaded, resume != lastSaved, let data = try? JSONEncoder().encode(resume),
              (try? ProtectedLocalStore.write(data, for: Self.key(owner))) != nil else { return }
        lastSaved = resume
    }

    // MARK: Languages

    var isTranslated: Bool { translation?.source == resume }

    func document(in language: CVDocumentLanguage) -> CVResume {
        let translated = language == .german && isTranslated ? translation?.german : nil
        return CVLocalTerms.apply(to: translated ?? resume, in: language)
    }

    /// False when the text changed while it was being translated.
    func keep(german: CVResume, of source: CVResume) -> Bool {
        guard source == resume else { return false }
        let fresh = Translation(source: source, german: german)
        translation = fresh
        if let data = try? JSONEncoder().encode(fresh) { try? ProtectedLocalStore.write(data, for: Self.translationKey(owner)) }
        return true
    }

    // MARK: Entries

    func put(_ job: CVExperience) {
        var jobs = resume.experience
        if let index = jobs.firstIndex(where: { $0.id == job.id }) { jobs[index] = job } else { jobs.insert(job, at: 0) }
        resume.experience = Self.newestFirst(jobs.filter { !$0.role.trimmed.isEmpty || !$0.company.trimmed.isEmpty }, period: \.period)
    }

    /// Better wording for a job. False when its text has changed since it was sent, or the job is gone.
    func improve(_ job: CVExperience, to text: String) -> Bool {
        guard let index = resume.experience.firstIndex(where: { $0.id == job.id && $0.achievements == job.achievements }) else { return false }
        resume.experience[index].achievements = text
        return true
    }

    func put(_ school: CVEducation) {
        var schools = resume.education
        if let index = schools.firstIndex(where: { $0.id == school.id }) { schools[index] = school } else { schools.insert(school, at: 0) }
        resume.education = Self.newestFirst(schools.filter { !$0.school.trimmed.isEmpty || !$0.degree.trimmed.isEmpty }, period: \.period)
    }

    /// Only when every date can be read. Otherwise the order of the person stays.
    private static func newestFirst<Entry>(_ entries: [Entry], period: KeyPath<Entry, String>) -> [Entry] {
        let dated = entries.enumerated().compactMap { index, entry in CVPeriod(entry[keyPath: period]).map { (entry, $0.order, index) } }
        guard dated.count == entries.count else { return entries }
        return dated.sorted { $0.1 == $1.1 ? $0.2 < $1.2 : $0.1 > $1.1 }.map(\.0)
    }

    // MARK: Photo

    /// False when the picture cannot be read.
    func setPhoto(_ data: Data) async -> Bool {
        guard let image = await Task.detached(priority: .userInitiated, operation: { CVPhoto.portrait(from: data) }).value else { return false }
        photo = image
        guard let url = Self.photoURL(owner), let file = image.jpegData(compressionQuality: 0.9) else { return true }
        Self.writePhoto(file, to: url)
        return true
    }

    func removePhoto() {
        photo = nil
        Self.erasePhoto(owner)
    }

    private static func writePhoto(_ file: Data, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? file.write(to: url, options: [.atomic, .completeFileProtection])
        ProtectedLocalStore.protectExistingFile(at: url)
    }

    private static func erasePhoto(_ owner: String) {
        if let url = photoURL(owner) { try? FileManager.default.removeItem(at: url) }
    }

    private static func photoURL(_ owner: String) -> URL? {
        let name = owner.map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined()
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("CVPhotos", isDirectory: true)
            .appendingPathComponent("\(name).jpg", isDirectory: false)
    }
}

/// Turns any picture into a portrait with the face in the middle. All of it happens on the phone.
enum CVPhoto {
    static func prepare(_ data: Data, longestSide: Int = 1_400) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    static func portrait(from data: Data) -> UIImage? {
        guard let image = prepare(data, longestSide: 2_400)?.cgImage else { return nil }
        let size = CGSize(width: image.width, height: image.height)
        let request = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: image).perform([request])
        let boxes: [CGRect] = (request.results ?? []).map(\.boundingBox)
        let largest = boxes.max { (a: CGRect, b: CGRect) -> Bool in a.width * a.height < b.width * b.height }
        // Vision counts from the bottom, pictures from the top.
        let face = largest.map { box in
            CGRect(x: box.minX * size.width, y: (1 - box.maxY) * size.height, width: box.width * size.width, height: box.height * size.height)
        }
        guard let cut = image.cropping(to: frame(in: size, face: face)) else { return UIImage(cgImage: image) }
        return UIImage(cgImage: cut)
    }

    /// Four to five, like a passport picture. Without a face the upper middle of the picture is taken.
    static func frame(in size: CGSize, face: CGRect?) -> CGRect {
        let widest = min(size.width, size.height * 0.8)
        let width = face.map { min(widest, $0.width * 2.5) } ?? widest
        let height = width * 1.25
        let center = face.map { CGPoint(x: $0.midX, y: $0.midY + $0.height * 0.12) } ?? CGPoint(x: size.width / 2, y: height / 2)
        let x = min(max(0, center.x - width / 2), size.width - width)
        let y = min(max(0, center.y - height / 2), size.height - height)
        return CGRect(x: x, y: y, width: width, height: height).integral.intersection(CGRect(origin: .zero, size: size))
    }
}

/// A first version of the profile from what is already filled in. It only repeats facts, it invents nothing.
enum CVProfileDraft {
    static func text(from resume: CVResume, language: AppLanguage = .current, today: Date = Date()) -> String? {
        let title = resume.personal.title.trimmed.isEmpty ? resume.experience.first?.role.trimmed ?? "" : resume.personal.title.trimmed
        guard !title.isEmpty else { return nil }
        let years = CVPeriod.years(in: resume.experience.compactMap { CVPeriod($0.period) }, today: today)
        let company = years == 0 ? nil : resume.experience.first { !$0.company.trimmed.isEmpty }?.company.trimmed
        let skills = resume.skills.prefix(4).joined(separator: ", ")
        let languages = resume.languages.compactMap { item -> String? in
            guard !item.name.trimmed.isEmpty, let level = CVLanguageLevel(item.level) else { return nil }
            return "\(item.name.trimmed) (\(level == .native ? level.stored.lowercased() : level.code))"
        }.joined(separator: ", ")

        var sentences: [String] = []
        switch language {
        case .uk:
            var first = title
            if years > 0 { first += ", \(years) \(yearWord(years)) досвіду" }
            sentences.append(first + (company.map { ", зокрема в \($0)" } ?? "") + ".")
            if !skills.isEmpty { sentences.append("Сильні сторони: \(skills).") }
            if !languages.isEmpty { sentences.append("Мови: \(languages).") }
        case .de:
            var first = title
            if years > 0 { first += " mit \(years) \(years == 1 ? "Jahr" : "Jahren") Berufserfahrung" }
            sentences.append(first + (company.map { ", unter anderem bei \($0)" } ?? "") + ".")
            if !skills.isEmpty { sentences.append("Stärken: \(skills).") }
            if !languages.isEmpty { sentences.append("Sprachen: \(languages).") }
        case .en:
            var first = title
            if years > 0 { first += " with \(years) \(years == 1 ? "year" : "years") of experience" }
            sentences.append(first + (company.map { ", including at \($0)" } ?? "") + ".")
            if !skills.isEmpty { sentences.append("Strengths: \(skills).") }
            if !languages.isEmpty { sentences.append("Languages: \(languages).") }
        }
        return sentences.joined(separator: " ")
    }

    static func yearWord(_ years: Int) -> String {
        let last = years % 10, lastTwo = years % 100
        if last == 1, lastTwo != 11 { return "рік" }
        return (2...4).contains(last) && !(12...14).contains(lastTwo) ? "роки" : "років"
    }
}

#if DEBUG
extension CVDraft {
    func fillWithSample() {
        var sample = CVResume.empty
        sample.personal = CVPersonal(fullName: "Olena Kovalenko", title: "Маркетологиня", email: "olena@example.com", phone: "+41 79 123 45 67", location: "Zürich, ZH", summary: "")
        sample.experience = [
            CVExperience(role: "Marketing Manager", company: "Helvetia Digital AG", period: "03.2022 – дотепер", location: "Zürich",
                         achievements: "Керую командою з 4 людей\nЗбільшила кількість заявок з Google Ads на 38 %"),
            CVExperience(role: "Маркетологиня", company: "Rozetka", period: "06.2018 – 02.2022", location: "Київ", achievements: "Запустила вебаналітику з нуля")
        ]
        sample.education = [CVEducation(school: "КНЕУ, Київ", degree: "Магістр, економіка", period: "2012 – 2017")]
        sample.skills = ["Соціальні мережі", "Google Ads", "Вебаналітика", "SEO", "Планування кампаній"]
        sample.languages = [CVLanguage(name: CVLanguageCatalog.name("uk"), level: CVLanguageLevel.native.stored), CVLanguage(name: CVLanguageCatalog.name("de"), level: "B2"),
                            CVLanguage(name: CVLanguageCatalog.name("en"), level: "C1")]
        start(with: sample)
    }

    /// The first visit, whatever an earlier test run has left behind.
    func fillWithNothing() {
        var empty = CVResume.empty
        empty.languages = [CVLanguage(name: CVLanguageCatalog.name("uk"), level: CVLanguageLevel.native.stored)]
        start(with: empty)
    }

    /// Kept apart from the CV of the person who uses this phone: changes made here are saved under another key.
    private func start(with resume: CVResume) {
        saving?.cancel()
        owner = "ui-test"
        translation = nil
        photo = nil
        other = nil
        lastSaved = resume
        self.resume = resume
    }
}
#endif
