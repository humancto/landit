import Testing
@testable import Landit

// MARK: - QueryExpander: Normalize

@Test func queryExpanderNormalizeLowercase() {
    #expect(QueryExpander.normalize("Software Engineer") == "software engineer")
}

@Test func queryExpanderNormalizeTrimsWhitespace() {
    #expect(QueryExpander.normalize("  frontend developer  ") == "frontend developer")
}

@Test func queryExpanderNormalizeCollapsesMultipleSpaces() {
    #expect(QueryExpander.normalize("data  scientist") == "data scientist")
}

@Test func queryExpanderNormalizeEmptyString() {
    #expect(QueryExpander.normalize("") == "")
}

@Test func queryExpanderNormalizeTabsAndNewlines() {
    #expect(QueryExpander.normalize("backend\tengineer\n") == "backend engineer")
}

// MARK: - QueryExpander: Expand — basic synonym matching

@Test func queryExpanderExpandSoftwareEngineer() {
    let result = QueryExpander.expand(["software engineer"])
    // Original must be first
    #expect(result.first == "software engineer")
    // Must include synonyms
    #expect(result.contains("software developer"))
    #expect(result.contains("software eng"))
    // No duplicates
    #expect(result.count == Set(result.map { QueryExpander.normalize($0) }).count)
}

@Test func queryExpanderExpandFrontendEngineer() {
    let result = QueryExpander.expand(["frontend engineer"])
    #expect(result.first == "frontend engineer")
    #expect(result.contains("frontend developer"))
    #expect(result.contains("ui engineer"))
}

@Test func queryExpanderExpandBackendEngineer() {
    let result = QueryExpander.expand(["backend engineer"])
    #expect(result.first == "backend engineer")
    #expect(result.contains("backend developer"))
    #expect(result.contains("server engineer"))
}

@Test func queryExpanderExpandDataScientist() {
    let result = QueryExpander.expand(["data scientist"])
    #expect(result.first == "data scientist")
    #expect(result.contains("ml engineer"))
    #expect(result.contains("machine learning engineer"))
}

@Test func queryExpanderExpandDevOps() {
    let result = QueryExpander.expand(["devops engineer"])
    #expect(result.first == "devops engineer")
    #expect(result.contains("sre"))
    #expect(result.contains("site reliability engineer"))
    #expect(result.contains("platform engineer"))
}

@Test func queryExpanderExpandIOSEngineer() {
    let result = QueryExpander.expand(["ios engineer"])
    #expect(result.first == "ios engineer")
    #expect(result.contains("ios developer"))
    #expect(result.contains("swift developer"))
    #expect(result.contains("mobile engineer"))
}

@Test func queryExpanderExpandProductManager() {
    let result = QueryExpander.expand(["product manager"])
    #expect(result.first == "product manager")
    #expect(result.contains("product lead"))
}

@Test func queryExpanderExpandEngineeringManager() {
    let result = QueryExpander.expand(["engineering manager"])
    #expect(result.first == "engineering manager")
    #expect(result.contains("engineering director"))
    #expect(result.contains("director of engineering"))
}

@Test func queryExpanderExpandSecurityEngineer() {
    let result = QueryExpander.expand(["security engineer"])
    #expect(result.first == "security engineer")
    #expect(result.contains("cybersecurity engineer"))
    #expect(result.contains("infosec engineer"))
}

@Test func queryExpanderExpandQAEngineer() {
    let result = QueryExpander.expand(["qa engineer"])
    #expect(result.first == "qa engineer")
    #expect(result.contains("quality assurance engineer"))
    #expect(result.contains("sdet"))
}

// MARK: - QueryExpander: Expand — original always first

@Test func queryExpanderOriginalAlwaysFirst() {
    let queries = ["data engineer", "frontend developer"]
    let result = QueryExpander.expand(queries)
    #expect(result[0] == "data engineer")
    #expect(result[1] == "frontend developer")
}

@Test func queryExpanderNoDuplicatesInExpansion() {
    let result = QueryExpander.expand(["software engineer", "software developer"])
    let normalized = result.map { QueryExpander.normalize($0) }
    let unique = Set(normalized)
    // No two entries should normalize to the same string
    #expect(normalized.count == unique.count)
}

// MARK: - QueryExpander: Expand — cap at maxExpandedQueries

@Test func queryExpanderCapAtMaxExpandedQueries() {
    // Provide 5 diverse queries that would each expand to full groups
    let queries = [
        "software engineer",
        "frontend engineer",
        "backend engineer",
        "data scientist",
        "devops engineer",
    ]
    let result = QueryExpander.expand(queries)
    #expect(result.count <= QueryExpander.maxExpandedQueries)
}

@Test func queryExpanderMaxUserQueriesCapApplied() {
    // Provide 10 queries — only first 5 (maxUserQueries) should be used
    let queries = (0..<10).map { "query \($0)" }
    let result = QueryExpander.expand(queries)
    // All results should originate from the first 5 queries
    // The result must not be empty (the first 5 are plain and pass through)
    #expect(!result.isEmpty)
    #expect(result.count <= QueryExpander.maxExpandedQueries)
}

// MARK: - QueryExpander: Expand — no match returns original only

@Test func queryExpanderNoMatchReturnsOriginal() {
    // A query with no synonym group match returns just itself
    let result = QueryExpander.expand(["nuclear submarine engineer"])
    #expect(result == ["nuclear submarine engineer"])
}

@Test func queryExpanderEmptyInputReturnsEmpty() {
    #expect(QueryExpander.expand([]).isEmpty)
}

@Test func queryExpanderBlankInputFiltered() {
    let result = QueryExpander.expand(["   ", "software engineer"])
    // The blank entry should be filtered; software engineer should still expand
    #expect(result.contains("software engineer"))
    #expect(!result.contains("   "))
}

// MARK: - QueryExpander: Expand — substring matching

@Test func queryExpanderSubstringMatchTriggersGroup() {
    // "senior software engineer" contains "software engineer" → should expand
    let result = QueryExpander.expand(["senior software engineer"])
    #expect(result.first == "senior software engineer")
    // Should have more than just the original
    #expect(result.count > 1)
}

// MARK: - QueryExpander: expandToKeywords

@Test func queryExpanderExpandToKeywordsNormalized() {
    let keywords = QueryExpander.expandToKeywords(["Software Engineer"])
    // All keywords must be lowercase/normalized
    for kw in keywords {
        #expect(kw == QueryExpander.normalize(kw))
    }
}

@Test func queryExpanderExpandToKeywordsContainsOriginal() {
    let keywords = QueryExpander.expandToKeywords(["data scientist"])
    #expect(keywords.contains("data scientist"))
}

@Test func queryExpanderExpandToKeywordsNoDuplicates() {
    let keywords = QueryExpander.expandToKeywords(["software engineer", "software developer"])
    let unique = Set(keywords)
    #expect(keywords.count == unique.count)
}

// MARK: - QueryExpander: expansionCount

@Test func queryExpanderExpansionCountOriginalIsInput() {
    let (original, _) = QueryExpander.expansionCount(for: ["software engineer", "data scientist"])
    #expect(original == 2)
}

@Test func queryExpanderExpansionCountExpandedIsGeOrEqOriginal() {
    let (original, expanded) = QueryExpander.expansionCount(for: ["software engineer"])
    #expect(expanded >= original)
}

@Test func queryExpanderExpansionCountEmptyInput() {
    let (original, expanded) = QueryExpander.expansionCount(for: [])
    #expect(original == 0)
    #expect(expanded == 0)
}

// MARK: - QueryExpander: matchesAnyKeyword

@Test func queryExpanderMatchesAnyKeywordExactSubstring() {
    #expect(QueryExpander.matchesAnyKeyword("Software Engineer at Stripe", keywords: ["software engineer"]))
}

@Test func queryExpanderMatchesAnyKeywordCaseInsensitive() {
    #expect(QueryExpander.matchesAnyKeyword("BACKEND DEVELOPER", keywords: ["backend developer"]))
}

@Test func queryExpanderMatchesAnyKeywordNoMatchReturnsFalse() {
    #expect(!QueryExpander.matchesAnyKeyword("Marketing Analyst", keywords: ["software engineer"]))
}

@Test func queryExpanderMatchesAnyKeywordEmptyKeywordsReturnsTrue() {
    // Empty keyword list = no filter = pass everything through
    #expect(QueryExpander.matchesAnyKeyword("Any job title", keywords: []))
}

@Test func queryExpanderMatchesAnyKeywordAnyOneKeywordSuffices() {
    #expect(QueryExpander.matchesAnyKeyword("iOS Developer", keywords: ["android engineer", "ios developer"]))
}

@Test func queryExpanderMatchesAnyKeywordFuzzyTypo() {
    // "engnieer" is a common typo for "engineer" — fuzzy matching should catch it
    // levenshtein("engineer", "engnieer") = 2, maxDist for length 8 = 2 → match
    #expect(QueryExpander.matchesAnyKeyword("Software Engnieer", keywords: ["software engineer"]))
}

// MARK: - QueryExpander: Levenshtein distance

@Test func levenshteinIdenticalStrings() {
    #expect(QueryExpander.levenshtein("engineer", "engineer") == 0)
}

@Test func levenshteinEmptyVsNonEmpty() {
    #expect(QueryExpander.levenshtein("", "abc") == 3)
    #expect(QueryExpander.levenshtein("abc", "") == 3)
}

@Test func levenshteinBothEmpty() {
    #expect(QueryExpander.levenshtein("", "") == 0)
}

@Test func levenshteinOneSubstitution() {
    // "kitten" → "sitten": 1 substitution
    #expect(QueryExpander.levenshtein("kitten", "sitten") == 1)
}

@Test func levenshteinClassicKittenSitting() {
    // "kitten" → "sitting": 3 operations
    // k→s, e→i, +g = 3
    #expect(QueryExpander.levenshtein("kitten", "sitting") == 3)
}

@Test func levenshteinSingleCharDifference() {
    #expect(QueryExpander.levenshtein("abc", "abcd") == 1)
    #expect(QueryExpander.levenshtein("abcd", "abc") == 1)
}

@Test func levenshteinTypoEngnieer() {
    // "engineer" vs "engnieer" — transposition-like, should be 2 edits
    let dist = QueryExpander.levenshtein("engineer", "engnieer")
    #expect(dist <= 2)
}

@Test func levenshteinVeryDifferentStrings() {
    // Lengths differ by more than 3, returns abs(m-n) early
    let dist = QueryExpander.levenshtein("a", "abcde")
    #expect(dist == 4)
}
