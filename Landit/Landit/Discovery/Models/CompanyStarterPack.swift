import Foundation

/// Starter boards checked against the public listings on each provider.
enum CompanyStarterPack {
    static let topTech: [(slug: String, platform: ATSPlatform)] = [
        ("airbnb", .greenhouse),
        ("stripe", .greenhouse),
        ("dropbox", .greenhouse),
        ("pinterest", .greenhouse),
        ("reddit", .greenhouse),
        ("robinhood", .greenhouse),
        ("coinbase", .greenhouse),
        ("brex", .greenhouse),
        ("figma", .greenhouse),
        ("vercel", .greenhouse),
        ("discord", .greenhouse),
        ("instacart", .greenhouse),
        ("doordashusa", .greenhouse),
        ("samsara", .greenhouse),
        ("anthropic", .greenhouse),
        ("scaleai", .greenhouse),
        ("palantir", .lever),
        ("plaid", .ashby),
        ("ramp", .ashby),
        ("notion", .ashby),
        ("openai", .ashby),
        ("perplexity", .ashby),
        ("replit", .ashby),
        ("cohere", .ashby),
    ]

    static func resolveTopTech() -> [CompanySlug] {
        topTech.compactMap { entry in
            CompanyDatabase.allCompanies.first { $0.slug == entry.slug && $0.platform == entry.platform }
        }
    }
}
