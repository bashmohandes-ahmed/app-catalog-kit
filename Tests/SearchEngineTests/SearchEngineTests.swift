import CatalogCore
import SearchEngine
import XCTest

final class SearchEngineTests: XCTestCase {
    private func app(
        _ id: String,
        name: String,
        subtitle: String = "",
        keywords: String = "",
        description: String = "",
        developer: String = "Example Labs",
        category: CatalogCore.Category = .productivity,
        age: AgeRating = .fourPlus,
        price: PriceTier = .free
    ) -> AppListing {
        AppListing(
            id: AppID(id),
            developerID: DeveloperID("dev"),
            developerName: developer,
            category: category,
            ageRating: age,
            price: price,
            version: AppVersion(major: 1, minor: 0, patch: 0),
            primaryLocale: "en-US",
            metadata: [LocalizedMetadata(
                locale: "en-US", name: name, subtitle: subtitle,
                description: description, keywords: keywords
            )],
            firstReleasedAt: Date(timeIntervalSince1970: 1_700_000_000),
            lastUpdatedAt: Date(timeIntervalSince1970: 1_760_000_000)
        )
    }

    private var catalog: [AppListing] {
        [
            app("com.example.focus", name: "Focus Timer",
                subtitle: "Pomodoro study sessions", keywords: "pomodoro,concentration",
                description: "A calm timer for deep work."),
            app("com.example.notes", name: "Notes",
                subtitle: "Write and organize",
                description: "Notes with folders, tags, and a focus mode for writing."),
            app("com.example.cafe", name: "Café Finder",
                subtitle: "Coffee near you", category: .foodDrinkPlaceholder),
            app("com.example.budget", name: "Budget Planner",
                subtitle: "Track spending", category: .finance,
                price: .paid(amountMinorUnits: 499, currencyCode: "USD")),
        ]
    }

    func testNameMatchOutranksDescriptionMatch() {
        let index = SearchIndex(listings: catalog, locale: "en-US")
        let hits = index.search("focus")
        XCTAssertEqual(hits.first?.listing.id.rawValue, "com.example.focus")
        XCTAssertEqual(hits.count, 2)
    }

    func testDiacriticsFoldBothWays() {
        let index = SearchIndex(listings: catalog, locale: "en-US")
        XCTAssertEqual(index.search("cafe").first?.listing.id.rawValue, "com.example.cafe")
        XCTAssertEqual(index.search("café").first?.listing.id.rawValue, "com.example.cafe")
    }

    func testPrefixMatchesLastTermOnly() {
        let index = SearchIndex(listings: catalog, locale: "en-US")
        // Type-ahead: partial last term still finds the app.
        XCTAssertEqual(index.search("focu").first?.listing.id.rawValue, "com.example.focus")
        // A partial *first* term is treated as complete: "focu timer" must
        // not prefix-expand "focu" (it still matches via "timer").
        let hits = index.search("focu timer")
        XCTAssertEqual(hits.first?.listing.id.rawValue, "com.example.focus")
        let focuMatches = hits.first?.explanation.matches.filter { $0.queryTerm == "focu" } ?? []
        // It may still typo-match "focus" (1 edit) — but never prefix-expand.
        XCTAssertTrue(focuMatches.allSatisfy { !$0.isPrefixMatch })
    }

    func testPrefixAndTypoDoNotDoubleCount() {
        // "focu" reaches "focus" by prefix (0.6) and by typo (0.5);
        // only the stronger route may contribute.
        let index = SearchIndex(listings: catalog, locale: "en-US")
        let hit = index.search("focu").first
        let focusMatches = hit?.explanation.matches.filter { $0.matchedTerm == "focus" } ?? []
        XCTAssertEqual(focusMatches.count, 1)
        XCTAssertEqual(focusMatches.first?.isPrefixMatch, true)
    }

    func testTypoTolerance() {
        let index = SearchIndex(listings: catalog, locale: "en-US")
        // One substitution in a 6-letter term.
        XCTAssertEqual(index.search("budjet").first?.listing.id.rawValue, "com.example.budget")
        // Correctly spelled terms are not "corrected" into neighbours.
        let hits = index.search("notes")
        XCTAssertEqual(hits.first?.explanation.matches.first?.typoDistance, 0)
    }

    func testArabicDefiniteArticle() {
        // Listing says "التركيز"; users search "تركيز".
        var arabic = app("com.example.focus", name: "Focus Timer")
        arabic.primaryLocale = "ar-EG"
        arabic.metadata = [LocalizedMetadata(
            locale: "ar-EG", name: "مؤقت التركيز", subtitle: "جلسات مذاكرة")]
        let index = SearchIndex(listings: [arabic], locale: "ar-EG")
        XCTAssertEqual(index.search("تركيز").first?.listing.id.rawValue,
                       "com.example.focus")
        XCTAssertEqual(index.search("التركيز").first?.listing.id.rawValue,
                       "com.example.focus")
        XCTAssertEqual(Tokenizer.tokenize("الى"), ["الى"])  // short: untouched
    }

    /// Asserts that `query` finds the listing named `name` as an exact term,
    /// so typo tolerance cannot stand in for normalization.
    private func assertArabicName(
        _ name: String, isFoundExactlyBy query: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let index = SearchIndex(listings: [arabicApp(name: name)], locale: "ar-EG")
        let hit = index.search(query).first
        XCTAssertEqual(hit?.listing.id.rawValue, "com.example.arabic", file: file, line: line)
        XCTAssertEqual(hit?.explanation.matches.map(\.typoDistance), [0], file: file, line: line)
        XCTAssertEqual(hit?.explanation.matches.map(\.isPrefixMatch), [false], file: file, line: line)
    }

    private func arabicApp(name: String) -> AppListing {
        var listing = app("com.example.arabic", name: name)
        listing.primaryLocale = "ar-EG"
        listing.metadata = [LocalizedMetadata(locale: "ar-EG", name: name)]
        return listing
    }

    func testArabicDiacriticsInQueryMatchPlainName() {
        assertArabicName("محمد", isFoundExactlyBy: "مُحَمَّد")
    }

    func testPlainArabicQueryMatchesNameWithDiacritics() {
        assertArabicName("مُحَمَّد", isFoundExactlyBy: "محمد")
    }

    func testTatweelInArabicQueryMatchesPlainName() {
        assertArabicName("محمد", isFoundExactlyBy: "محمــد")
    }

    func testDifferentArabicNameDoesNotMatch() {
        let index = SearchIndex(listings: [arabicApp(name: "محمد")], locale: "ar-EG")
        XCTAssertTrue(index.search("خالد").isEmpty)
        // Hamza is part of the letter, not a vowel mark, so it is kept.
        XCTAssertNotEqual(Tokenizer.tokenize("سأل"), Tokenizer.tokenize("سال"))
    }

    func testFilters() {
        let index = SearchIndex(listings: catalog, locale: "en-US")
        XCTAssertTrue(index.search("budget", filters: SearchFilters(freeOnly: true)).isEmpty)
        XCTAssertEqual(
            index.search("budget", filters: SearchFilters(categories: [.finance])).count, 1)
        XCTAssertTrue(
            index.search("budget", filters: SearchFilters(categories: [.games])).isEmpty)
    }

    func testExplanationAccountsForScore() {
        let index = SearchIndex(listings: catalog, locale: "en-US")
        let hit = index.search("focus timer").first
        XCTAssertNotNil(hit)
        let explained = hit!.explanation.matches.reduce(0) { $0 + $1.contribution }
        XCTAssertEqual(explained, hit!.score, accuracy: 1e-9)
    }

    func testDeterministicOrdering() {
        let twins = [
            app("com.example.bbb", name: "Timer"),
            app("com.example.aaa", name: "Timer"),
        ]
        let index = SearchIndex(listings: twins, locale: "en-US")
        let first = index.search("timer").map(\.listing.id.rawValue)
        let second = index.search("timer").map(\.listing.id.rawValue)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first, ["com.example.aaa", "com.example.bbb"])  // id tie-break
    }

    func testEmptyQueryAndLimit() {
        let index = SearchIndex(listings: catalog, locale: "en-US")
        XCTAssertTrue(index.search("").isEmpty)
        XCTAssertTrue(index.search("   !!!  ").isEmpty)
        XCTAssertEqual(index.search("focus", limit: 1).count, 1)
    }

    func testEditDistanceBounds() {
        XCTAssertEqual(EditDistance.bounded("kitten", "sitting", maxDistance: 3), 3)
        XCTAssertNil(EditDistance.bounded("kitten", "sitting", maxDistance: 2))
        XCTAssertEqual(EditDistance.bounded("", "ab", maxDistance: 2), 2)
        XCTAssertEqual(EditDistance.allowedTypos(forTermLength: 3), 0)
        XCTAssertEqual(EditDistance.allowedTypos(forTermLength: 5), 1)
        XCTAssertEqual(EditDistance.allowedTypos(forTermLength: 9), 2)
    }
}

// Category has no food/drink case in this taxonomy; alias used above so the
// fixture reads naturally. (Kept in the test target, not the library.)
private extension CatalogCore.Category {
    static var foodDrinkPlaceholder: CatalogCore.Category { .lifestyle }
}
