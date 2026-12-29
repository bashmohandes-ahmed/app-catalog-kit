import CatalogCore
import Foundation

/// Fields a listing is indexed under, with their relevance weights.
///
/// Name matches dominate because storefront search is overwhelmingly
/// navigational ("find the app whose name I half-remember"); description
/// matches are the weakest signal and mostly break ties.
public enum SearchField: String, Sendable, CaseIterable {
    case name
    case subtitle
    case keywords
    case developer
    case description

    public var weight: Double {
        switch self {
        case .name: return 8.0
        case .subtitle: return 4.0
        case .keywords: return 3.0
        case .developer: return 2.0
        case .description: return 1.0
        }
    }
}

public struct SearchFilters: Sendable, Equatable {
    public var categories: Set<CatalogCore.Category> = []
    public var maxAgeRating: AgeRating?
    public var freeOnly: Bool = false
    /// ISO territory the results must be distributable in.
    public var territory: String?

    public init(
        categories: Set<CatalogCore.Category> = [],
        maxAgeRating: AgeRating? = nil,
        freeOnly: Bool = false,
        territory: String? = nil
    ) {
        self.categories = categories
        self.maxAgeRating = maxAgeRating
        self.freeOnly = freeOnly
        self.territory = territory
    }

    func accepts(_ listing: AppListing) -> Bool {
        if !categories.isEmpty,
           !categories.contains(listing.category),
           !(listing.secondaryCategory.map(categories.contains) ?? false) {
            return false
        }
        if let maxAgeRating, listing.ageRating > maxAgeRating { return false }
        if freeOnly, !listing.price.isFree { return false }
        if let territory, !listing.isAvailable(inTerritory: territory) { return false }
        return true
    }
}

/// Why a document scored what it scored. Relevance debugging without an
/// explanation surface is guesswork, so every hit carries its breakdown.
public struct ScoreExplanation: Sendable, Equatable {
    public struct TermMatch: Sendable, Equatable {
        public var queryTerm: String
        public var matchedTerm: String
        public var field: SearchField
        public var isPrefixMatch: Bool
        public var typoDistance: Int
        public var contribution: Double
    }

    public var totalScore: Double
    public var matches: [TermMatch]
}

public struct SearchHit: Sendable {
    public var listing: AppListing
    public var score: Double
    public var explanation: ScoreExplanation
}

/// In-memory inverted index over catalog listings with BM25 scoring.
///
/// Design notes (docs/adr/0002):
/// - One index per storefront locale; metadata is resolved through
///   `MetadataResolver` at build time so fallback text is what gets indexed.
/// - Prefix matching applies to the *last* query term only, matching
///   type-ahead behaviour where earlier terms are already complete.
/// - Typo tolerance expands a query term to vocabulary terms within the
///   edit budget, discounted by distance, and only when the exact term
///   is absent from the vocabulary — correcting a correctly-spelled term
///   into its neighbours is how search starts returning nonsense.
/// - Results are deterministic: score desc, then app id asc. The same
///   query over the same index always returns the same order, which
///   pagination and A/B analysis both depend on.
public struct SearchIndex: Sendable {
    private struct Posting: Sendable {
        var document: Int
        var field: SearchField
        var termFrequency: Int
    }

    private var listings: [AppListing] = []
    private var postings: [String: [Posting]] = [:]
    private var documentLengths: [Int] = []
    private var averageDocumentLength: Double = 0

    // BM25 saturation / length-normalization constants (standard values).
    private static let k1 = 1.2
    private static let b = 0.75
    private static let prefixDiscount = 0.6
    private static let typoDiscountPerEdit = 0.5

    public init(listings: [AppListing], locale: String) {
        self.listings = listings
        var totalLength = 0
        for (document, listing) in listings.enumerated() {
            let metadata = MetadataResolver.resolve(for: listing, requestedLocale: locale)
            let fields: [(SearchField, String)] = [
                (.name, metadata?.name ?? ""),
                (.subtitle, metadata?.subtitle ?? ""),
                (.keywords, metadata?.keywords ?? ""),
                (.developer, listing.developerName),
                (.description, metadata?.description ?? ""),
            ]
            var length = 0
            for (field, text) in fields {
                var frequencies: [String: Int] = [:]
                for token in Tokenizer.tokenize(text) {
                    frequencies[token, default: 0] += 1
                    length += 1
                }
                for (term, frequency) in frequencies {
                    postings[term, default: []].append(
                        Posting(document: document, field: field, termFrequency: frequency)
                    )
                }
            }
            documentLengths.append(length)
            totalLength += length
        }
        averageDocumentLength = listings.isEmpty
            ? 0
            : Double(totalLength) / Double(listings.count)
    }

    public var documentCount: Int { listings.count }
    public var vocabularySize: Int { postings.count }

    public func search(
        _ query: String,
        filters: SearchFilters = SearchFilters(),
        limit: Int = 20
    ) -> [SearchHit] {
        let queryTerms = Tokenizer.tokenize(query)
        guard !queryTerms.isEmpty, limit > 0 else { return [] }

        var scores: [Int: Double] = [:]
        var matches: [Int: [ScoreExplanation.TermMatch]] = [:]

        for (position, term) in queryTerms.enumerated() {
            let isLastTerm = position == queryTerms.count - 1
            for expansion in expansions(for: term, allowPrefix: isLastTerm) {
                guard let termPostings = postings[expansion.term] else { continue }
                let idf = inverseDocumentFrequency(documentFrequency: documentFrequency(of: expansion.term))
                for posting in termPostings {
                    let listing = listings[posting.document]
                    guard filters.accepts(listing) else { continue }
                    let contribution = expansion.discount
                        * posting.field.weight
                        * idf
                        * bm25TermFrequency(
                            frequency: posting.termFrequency,
                            documentLength: documentLengths[posting.document]
                        )
                    scores[posting.document, default: 0] += contribution
                    matches[posting.document, default: []].append(.init(
                        queryTerm: term,
                        matchedTerm: expansion.term,
                        field: posting.field,
                        isPrefixMatch: expansion.isPrefix,
                        typoDistance: expansion.typoDistance,
                        contribution: contribution
                    ))
                }
            }
        }

        return scores
            .map { document, score in
                SearchHit(
                    listing: listings[document],
                    score: score,
                    explanation: ScoreExplanation(
                        totalScore: score,
                        matches: (matches[document] ?? [])
                            .sorted { $0.contribution > $1.contribution }
                    )
                )
            }
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                return $0.listing.id.rawValue < $1.listing.id.rawValue
            }
            .prefix(limit)
            .map { $0 }
    }

    // MARK: - Term expansion

    private struct Expansion {
        var term: String
        var discount: Double
        var isPrefix: Bool
        var typoDistance: Int
    }

    private func expansions(for term: String, allowPrefix: Bool) -> [Expansion] {
        var result: [Expansion] = []
        let exactExists = postings[term] != nil
        if exactExists {
            result.append(Expansion(term: term, discount: 1.0, isPrefix: false, typoDistance: 0))
        }
        if allowPrefix, term.count >= 2 {
            for candidate in postings.keys where candidate != term && candidate.hasPrefix(term) {
                result.append(Expansion(
                    term: candidate, discount: Self.prefixDiscount,
                    isPrefix: true, typoDistance: 0
                ))
            }
        }
        if !exactExists {
            let budget = EditDistance.allowedTypos(forTermLength: term.count)
            if budget > 0 {
                for candidate in postings.keys {
                    if let distance = EditDistance.bounded(term, candidate, maxDistance: budget),
                       distance > 0 {
                        result.append(Expansion(
                            term: candidate,
                            discount: pow(Self.typoDiscountPerEdit, Double(distance)),
                            isPrefix: false, typoDistance: distance
                        ))
                    }
                }
            }
        }
        // One expansion per vocabulary term: "focu" both prefix-matches and
        // typo-matches "focus", and counting both would double-score it.
        // Keep the strongest (least discounted) route to each term.
        var bestByTerm: [String: Expansion] = [:]
        for expansion in result {
            if let existing = bestByTerm[expansion.term],
               existing.discount >= expansion.discount {
                continue
            }
            bestByTerm[expansion.term] = expansion
        }
        // Deterministic expansion order keeps floating-point summation
        // reproducible run over run.
        return bestByTerm.values.sorted { $0.term < $1.term }
    }

    // MARK: - BM25

    private func documentFrequency(of term: String) -> Int {
        guard let termPostings = postings[term] else { return 0 }
        return Set(termPostings.map(\.document)).count
    }

    private func inverseDocumentFrequency(documentFrequency df: Int) -> Double {
        let n = Double(listings.count)
        let df = Double(df)
        // Robertson IDF, floored at a small positive value so terms present
        // in every document still contribute ordering signal via tf/fields.
        return max(log(1 + (n - df + 0.5) / (df + 0.5)), 0.01)
    }

    private func bm25TermFrequency(frequency: Int, documentLength: Int) -> Double {
        let tf = Double(frequency)
        let lengthRatio = averageDocumentLength > 0
            ? Double(documentLength) / averageDocumentLength
            : 1.0
        return tf * (Self.k1 + 1)
            / (tf + Self.k1 * (1 - Self.b + Self.b * lengthRatio))
    }
}
