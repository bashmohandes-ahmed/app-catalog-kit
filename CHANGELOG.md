# Changelog

All notable changes to this project are documented here.
Format follows [Keep a Changelog](https://keepachangelog.com/);
versioning follows [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added
- `CatalogCore`: `CatalogDiff` — deterministic, field-level diffs
  between catalog snapshots (added/removed/changed listings, with
  price, age-rating, territory, locale and metadata changes told
  apart). See `docs/catalog-diff.md`.

### Fixed
- `SearchEngine`: Arabic names match with or without vowel marks
  (tashkeel) and tatweel, in the listing or in the query.
- `SearchEngine`: the package builds with the macOS SDK, where
  `Category` was ambiguous with the Objective-C runtime's type.

## [0.1.0] - 2026-12-26

### Added
- `CatalogCore`: listing model, collect-all submission validation with
  stable issue codes, UTF-8 keyword budget, localization fallback chain.
- `SearchEngine`: inverted index with BM25, field weights, last-term
  prefix matching, length-budgeted typo tolerance, score explanations.
- `RankingEngine`: chart ranking over decayed velocity, Bayesian rating,
  retention, and freshness; install-burst detection for human review.
- `ReviewIntegrity`: verified/recency-weighted rating aggregation,
  Wilson helpfulness ordering, shingle-based near-duplicate detection,
  moderation prioritization.
- `PrivacyLabels`: declaration validation, nutrition-label derivation,
  privacy expansion diffs between versions.
- `catalogctl` CLI: `validate`, `search`, `chart`, `privacy`.
- Architecture doc and three ADRs.
