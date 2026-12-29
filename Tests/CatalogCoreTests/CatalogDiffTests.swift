import CatalogCore
import XCTest

final class CatalogDiffTests: XCTestCase {
    private func listing(
        id: String = "com.example.focus",
        version: AppVersion = AppVersion(major: 2, minor: 1, patch: 0),
        price: PriceTier = .free,
        ageRating: AgeRating = .fourPlus,
        category: CatalogCore.Category = .productivity,
        developerName: String = "Example Labs",
        territories: Set<String> = [],
        metadata: [LocalizedMetadata]? = nil,
        lastUpdatedAt: Date = Date(timeIntervalSince1970: 1_760_000_000)
    ) -> AppListing {
        AppListing(
            id: AppID(id),
            developerID: DeveloperID("dev-1"),
            developerName: developerName,
            category: category,
            ageRating: ageRating,
            price: price,
            version: version,
            primaryLocale: "en-US",
            metadata: metadata ?? [
                LocalizedMetadata(locale: "en-US", name: "Focus Timer")
            ],
            availableTerritories: territories,
            firstReleasedAt: Date(timeIntervalSince1970: 1_700_000_000),
            lastUpdatedAt: lastUpdatedAt
        )
    }

    func testIdenticalSnapshotsDiffEmpty() {
        let snapshot = [listing(), listing(id: "com.example.notes")]
        XCTAssertTrue(CatalogDiff.between(old: snapshot, new: snapshot).isEmpty)
    }

    func testAddedAndRemovedAreSortedByID() {
        let diff = CatalogDiff.between(
            old: [listing(id: "com.example.zeta"), listing(id: "com.example.alpha")],
            new: [listing(id: "com.example.beta"), listing(id: "com.example.alpha")]
        )
        XCTAssertEqual(diff.added, [AppID("com.example.beta")])
        XCTAssertEqual(diff.removed, [AppID("com.example.zeta")])
        XCTAssertTrue(diff.changed.isEmpty)
    }

    func testFieldLevelChanges() {
        let diff = CatalogDiff.between(
            old: [listing()],
            new: [listing(
                version: AppVersion(major: 2, minor: 2, patch: 0),
                price: .paid(amountMinorUnits: 499, currencyCode: "USD"),
                ageRating: .twelvePlus,
                category: .utilities,
                developerName: "Example Labs, Inc.",
                territories: ["EG", "DE"]
            )]
        )
        XCTAssertEqual(diff.changed.count, 1)
        XCTAssertEqual(
            diff.changed[0].fields,
            [.version, .price, .ageRating, .category, .developerName, .territories]
        )
    }

    func testAddedLocaleIsNotReportedAsMetadataEdit() {
        let withArabic = listing(metadata: [
            LocalizedMetadata(locale: "en-US", name: "Focus Timer"),
            LocalizedMetadata(locale: "ar-EG", name: "مؤقت التركيز"),
        ])
        let diff = CatalogDiff.between(old: [listing()], new: [withArabic])
        XCTAssertEqual(diff.changed[0].fields, [.locales])
    }

    func testMetadataContentEditIsReported() {
        let edited = listing(metadata: [
            LocalizedMetadata(locale: "en-US", name: "Focus Timer Pro")
        ])
        let diff = CatalogDiff.between(old: [listing()], new: [edited])
        XCTAssertEqual(diff.changed[0].fields, [.metadata])
    }

    func testLastUpdatedAtAloneIsNotAChange() {
        let touched = listing(lastUpdatedAt: Date(timeIntervalSince1970: 1_770_000_000))
        XCTAssertTrue(CatalogDiff.between(old: [listing()], new: [touched]).isEmpty)
    }

    func testDuplicateIDsLastOccurrenceWins() {
        // The second copy of the listing in `new` matches `old`, so
        // applying the snapshot in order changes nothing.
        let bumped = listing(version: AppVersion(major: 3, minor: 0, patch: 0))
        let diff = CatalogDiff.between(old: [listing()], new: [bumped, listing()])
        XCTAssertTrue(diff.isEmpty)
    }

    func testChangedListingsAreSortedByID() {
        let diff = CatalogDiff.between(
            old: [listing(id: "com.example.zeta"), listing(id: "com.example.alpha")],
            new: [
                listing(id: "com.example.zeta", price: .paid(amountMinorUnits: 99, currencyCode: "USD")),
                listing(id: "com.example.alpha", price: .paid(amountMinorUnits: 99, currencyCode: "USD")),
            ]
        )
        XCTAssertEqual(
            diff.changed.map(\.id),
            [AppID("com.example.alpha"), AppID("com.example.zeta")]
        )
    }
}
