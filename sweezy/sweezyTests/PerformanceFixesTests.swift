import XCTest
@testable import sweezy

/// Guards the rules that keep scrolling smooth: photos are decoded at the size they are drawn,
/// uploads are really smaller, and a page is told about a scroll only when something changes.
@MainActor
final class PerformanceFixesTests: XCTestCase {
    private func photo(_ width: Int, _ height: Int) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    private func pixels(_ image: UIImage) -> CGSize {
        CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
    }

    func testPhotoIsDecodedAtTheSizeItIsDrawn() throws {
        let data = try XCTUnwrap(photo(4032, 3024).jpegData(compressionQuality: 0.8))
        XCTAssertEqual(pixels(try XCTUnwrap(CachedImageLoader.decode(data, size: .thumbnail))), CGSize(width: 360, height: 270))
        XCTAssertEqual(pixels(try XCTUnwrap(CachedImageLoader.decode(data, size: .card))), CGSize(width: 1200, height: 900))
        XCTAssertEqual(pixels(try XCTUnwrap(CachedImageLoader.decode(data, size: .cover))), CGSize(width: 1800, height: 1350))
    }

    func testSmallPhotoIsNotBlownUp() throws {
        let data = try XCTUnwrap(photo(300, 200).jpegData(compressionQuality: 0.8))
        XCTAssertEqual(pixels(try XCTUnwrap(CachedImageLoader.decode(data, size: .cover))), CGSize(width: 300, height: 200))
    }

    func testHugeOrBrokenPictureIsRefused() throws {
        let data = try XCTUnwrap(photo(8300, 20).pngData())
        XCTAssertNil(CachedImageLoader.decode(data, size: .card))
        XCTAssertNil(CachedImageLoader.decode(Data("not a picture".utf8), size: .card))
    }

    func testCacheKeepsEachSizeAndOffersAnyAsStandIn() throws {
        let url = try XCTUnwrap(URL(string: "https://example.test/\(UUID().uuidString).jpg"))
        let card = photo(120, 80)
        ImageMemoryCache.shared.insert(card, for: url, size: .card)
        XCTAssertNil(ImageMemoryCache.shared.image(for: url, size: .cover))
        XCTAssertTrue(ImageMemoryCache.shared.anyImage(for: url) === card)
        XCTAssertTrue(CachedImageLoader(url: url, size: .cover).image === card)
    }

    func testUploadIsSmallerThanTheCameraPicture() {
        XCTAssertEqual(pixels(photo(4000, 3000).businessResized(maxSide: 1600)), CGSize(width: 1600, height: 1200))
        XCTAssertEqual(pixels(photo(800, 600).businessResized(maxSide: 1600)), CGSize(width: 800, height: 600))
    }

    func testScrollTrackerReportsTheCover() {
        let tracker = ScrollTracker(coverHeight: 600)
        tracker.update(offset: -40, collapsesAt: 480)
        XCTAssertEqual(tracker.pull, 40)
        XCTAssertEqual(tracker.travelled, 0)
        tracker.update(offset: 300, collapsesAt: 480)
        XCTAssertEqual(tracker.pull, 0)
        XCTAssertEqual(tracker.travelled, 300)
        XCTAssertTrue(tracker.isCoverVisible)
        XCTAssertFalse(tracker.isCollapsed)
        tracker.update(offset: 5_000, collapsesAt: 480)
        XCTAssertEqual(tracker.travelled, 600)
        XCTAssertFalse(tracker.isCoverVisible)
        XCTAssertTrue(tracker.isCollapsed)
    }

    func testScrollTrackerIsSilentOnceTheCoverIsGone() {
        let tracker = ScrollTracker(coverHeight: 600)
        tracker.update(offset: 900, collapsesAt: 480)
        var changes = 0
        withObservationTracking {
            _ = (tracker.pull, tracker.travelled, tracker.isCollapsed, tracker.isCoverVisible)
        } onChange: { changes += 1 }
        for offset in stride(from: CGFloat(901), to: 1_400, by: 7) { tracker.update(offset: offset, collapsesAt: 480) }
        XCTAssertEqual(changes, 0)
    }

    // MARK: - Who is signed in

    /// The account is remembered between reads, so it has to follow every save and delete at once.
    @MainActor
    func testAccountFollowsSignInAndSignOut() throws {
        if KeychainStore.get("access_token") != nil {
            throw XCTSkip("Somebody is signed in on this simulator, and their session is not for tests")
        }
        let keys = ["access_token", "user_id", "user_email"]
        let before = keys.map { KeychainStore.get($0) }
        defer {
            for (key, value) in zip(keys, before) {
                if let value { try? KeychainStore.save(value, for: key) } else { KeychainStore.delete(key) }
            }
        }
        do { try KeychainStore.save("first", for: "user_id") } catch {
            throw XCTSkip("This build has no Keychain")
        }
        try KeychainStore.save("made-up", for: "access_token")
        XCTAssertEqual(AccountScopedStorage.currentAccountKey(), "first")
        try KeychainStore.save("second", for: "user_id")
        XCTAssertEqual(KeychainStore.get("user_id"), "second")
        XCTAssertEqual(AccountScopedStorage.currentAccountKey(), "second")
        KeychainStore.delete("access_token")
        XCTAssertEqual(AccountScopedStorage.currentAccountKey(), "guest")
        KeychainStore.delete("user_id")
        XCTAssertNil(KeychainStore.get("user_id"))
    }

    /// The sign-in screens save the tokens first. The stores must still hear that the guest has become somebody,
    /// or the next letter of the account is written over with the list of the guest.
    @MainActor
    func testStoresHearAboutASignIn() throws {
        try XCTSkipIf(KeychainStore.get("access_token") != nil, "Somebody is signed in on this simulator")
        try XCTSkipIf(AnalyticsConsentStore.isGranted, "A made-up sign-in must not get into the statistics")
        let session = SessionManager(lockManager: AppLockManager())
        let keys = ["access_token", "user_id", "user_email", "user_name"]
        let before = keys.map { KeychainStore.get($0) }
        defer {
            for (key, value) in zip(keys, before) {
                if let value { try? KeychainStore.save(value, for: key) } else { KeychainStore.delete(key) }
            }
            AccountScopedStorage.notifyScopeChange(from: "signintest")
        }
        do { try KeychainStore.save("signintest", for: "user_id") } catch { throw XCTSkip("This build has no Keychain") }
        try KeychainStore.save("made-up", for: "access_token")

        var scopes: [[String?]] = []
        let observer = NotificationCenter.default.addObserver(forName: .accountScopeDidChange, object: nil, queue: nil) {
            scopes.append([$0.userInfo?["oldScope"] as? String, $0.userInfo?["newScope"] as? String])
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        session.activateAuthenticatedSession(userID: "signintest", email: "sign-in@example.com", name: nil)
        XCTAssertEqual(scopes, [["guest", "signintest"]])
    }

    @MainActor
    func testEverySaveAndDeleteIsNoticed() {
        let before = KeychainStore.revision
        KeychainStore.delete("performance-test-key-that-never-existed")
        XCTAssertEqual(KeychainStore.revision, before + 1)
    }

    // MARK: - Pictures that ship with the app

    @MainActor
    func testBundledPictureIsMadeSmallAndKept() async throws {
        let name = "business-cover-legal"
        let made = await BundledPicture.make(name, .thumbnail)
        let picture = try XCTUnwrap(made)
        XCTAssertEqual(max(picture.size.width, picture.size.height) * picture.scale, 360, accuracy: 1)
        XCTAssertTrue(BundledPicture.ready(name, .thumbnail) === picture)
        let missing = await BundledPicture.make("no-such-picture", .thumbnail)
        XCTAssertNil(missing)
    }
}
