import Foundation

/// Top US cities + all 50 states + DC for location typeahead.
/// Each entry is "City, ST" or "State Name" for state-wide search.
enum USLocations {
    /// All 50 states + DC with abbreviations
    static let states: [(name: String, abbrev: String)] = [
        ("Alabama", "AL"), ("Alaska", "AK"), ("Arizona", "AZ"), ("Arkansas", "AR"),
        ("California", "CA"), ("Colorado", "CO"), ("Connecticut", "CT"), ("Delaware", "DE"),
        ("District of Columbia", "DC"), ("Florida", "FL"), ("Georgia", "GA"), ("Hawaii", "HI"),
        ("Idaho", "ID"), ("Illinois", "IL"), ("Indiana", "IN"), ("Iowa", "IA"),
        ("Kansas", "KS"), ("Kentucky", "KY"), ("Louisiana", "LA"), ("Maine", "ME"),
        ("Maryland", "MD"), ("Massachusetts", "MA"), ("Michigan", "MI"), ("Minnesota", "MN"),
        ("Mississippi", "MS"), ("Missouri", "MO"), ("Montana", "MT"), ("Nebraska", "NE"),
        ("Nevada", "NV"), ("New Hampshire", "NH"), ("New Jersey", "NJ"), ("New Mexico", "NM"),
        ("New York", "NY"), ("North Carolina", "NC"), ("North Dakota", "ND"), ("Ohio", "OH"),
        ("Oklahoma", "OK"), ("Oregon", "OR"), ("Pennsylvania", "PA"), ("Rhode Island", "RI"),
        ("South Carolina", "SC"), ("South Dakota", "SD"), ("Tennessee", "TN"), ("Texas", "TX"),
        ("Utah", "UT"), ("Vermont", "VT"), ("Virginia", "VA"), ("Washington", "WA"),
        ("West Virginia", "WV"), ("Wisconsin", "WI"), ("Wyoming", "WY"),
    ]

    /// Top ~380 US cities by population/tech relevance, grouped by state
    static let cities: [String] = [
        // Remote option
        "Remote",
        // Alabama
        "Birmingham, AL", "Huntsville, AL", "Montgomery, AL", "Mobile, AL",
        // Alaska
        "Anchorage, AK", "Fairbanks, AK",
        // Arizona
        "Phoenix, AZ", "Tucson, AZ", "Mesa, AZ", "Scottsdale, AZ", "Chandler, AZ", "Tempe, AZ", "Gilbert, AZ",
        // Arkansas
        "Little Rock, AR", "Fayetteville, AR", "Fort Smith, AR",
        // California
        "San Francisco, CA", "Los Angeles, CA", "San Diego, CA", "San Jose, CA", "Sacramento, CA",
        "Oakland, CA", "Palo Alto, CA", "Mountain View, CA", "Sunnyvale, CA", "Santa Clara, CA",
        "Cupertino, CA", "Menlo Park, CA", "Redwood City, CA", "Fremont, CA", "Irvine, CA",
        "Santa Monica, CA", "Pasadena, CA", "Long Beach, CA", "Burbank, CA", "Culver City, CA",
        "Berkeley, CA", "San Mateo, CA", "Santa Barbara, CA", "Fresno, CA", "Riverside, CA",
        "Anaheim, CA", "Carlsbad, CA", "Walnut Creek, CA", "Pleasanton, CA", "El Segundo, CA",
        // Colorado
        "Denver, CO", "Boulder, CO", "Colorado Springs, CO", "Aurora, CO", "Fort Collins, CO", "Broomfield, CO",
        // Connecticut
        "Hartford, CT", "Stamford, CT", "New Haven, CT", "Bridgeport, CT", "Greenwich, CT",
        // Delaware
        "Wilmington, DE", "Dover, DE",
        // DC
        "Washington, DC",
        // Florida
        "Miami, FL", "Tampa, FL", "Orlando, FL", "Jacksonville, FL", "Fort Lauderdale, FL",
        "St. Petersburg, FL", "Boca Raton, FL", "West Palm Beach, FL", "Naples, FL", "Sarasota, FL",
        "Tallahassee, FL", "Gainesville, FL",
        // Georgia
        "Atlanta, GA", "Savannah, GA", "Augusta, GA", "Athens, GA", "Alpharetta, GA", "Marietta, GA",
        // Hawaii
        "Honolulu, HI",
        // Idaho
        "Boise, ID",
        // Illinois
        "Chicago, IL", "Naperville, IL", "Evanston, IL", "Schaumburg, IL", "Champaign, IL", "Springfield, IL",
        // Indiana
        "Indianapolis, IN", "Fort Wayne, IN", "Bloomington, IN", "Carmel, IN",
        // Iowa
        "Des Moines, IA", "Cedar Rapids, IA", "Iowa City, IA",
        // Kansas
        "Kansas City, KS", "Overland Park, KS", "Wichita, KS",
        // Kentucky
        "Louisville, KY", "Lexington, KY",
        // Louisiana
        "New Orleans, LA", "Baton Rouge, LA",
        // Maine
        "Portland, ME",
        // Maryland
        "Baltimore, MD", "Bethesda, MD", "Rockville, MD", "Columbia, MD", "Silver Spring, MD",
        // Massachusetts
        "Boston, MA", "Cambridge, MA", "Somerville, MA", "Worcester, MA", "Waltham, MA", "Burlington, MA",
        // Michigan
        "Detroit, MI", "Ann Arbor, MI", "Grand Rapids, MI", "Lansing, MI", "Troy, MI",
        // Minnesota
        "Minneapolis, MN", "St. Paul, MN", "Rochester, MN", "Bloomington, MN", "Eden Prairie, MN",
        // Mississippi
        "Jackson, MS",
        // Missouri
        "Kansas City, MO", "St. Louis, MO", "Springfield, MO", "Columbia, MO",
        // Montana
        "Billings, MT", "Missoula, MT",
        // Nebraska
        "Omaha, NE", "Lincoln, NE",
        // Nevada
        "Las Vegas, NV", "Reno, NV", "Henderson, NV",
        // New Hampshire
        "Manchester, NH", "Nashua, NH",
        // New Jersey
        "Newark, NJ", "Jersey City, NJ", "Hoboken, NJ", "Princeton, NJ", "Trenton, NJ",
        // New Mexico
        "Albuquerque, NM", "Santa Fe, NM",
        // New York
        "New York, NY", "Brooklyn, NY", "Manhattan, NY", "Buffalo, NY", "Rochester, NY",
        "Albany, NY", "Syracuse, NY", "White Plains, NY",
        // North Carolina
        "Charlotte, NC", "Raleigh, NC", "Durham, NC", "Chapel Hill, NC", "Greensboro, NC",
        "Winston-Salem, NC", "Asheville, NC",
        // North Dakota
        "Fargo, ND", "Bismarck, ND",
        // Ohio
        "Columbus, OH", "Cleveland, OH", "Cincinnati, OH", "Dayton, OH", "Akron, OH",
        // Oklahoma
        "Oklahoma City, OK", "Tulsa, OK",
        // Oregon
        "Portland, OR", "Eugene, OR", "Beaverton, OR", "Hillsboro, OR", "Salem, OR",
        // Pennsylvania
        "Philadelphia, PA", "Pittsburgh, PA", "Harrisburg, PA", "Allentown, PA", "King of Prussia, PA",
        // Rhode Island
        "Providence, RI",
        // South Carolina
        "Charleston, SC", "Columbia, SC", "Greenville, SC",
        // South Dakota
        "Sioux Falls, SD",
        // Tennessee
        "Nashville, TN", "Memphis, TN", "Knoxville, TN", "Chattanooga, TN",
        // Texas
        "Austin, TX", "Dallas, TX", "Houston, TX", "San Antonio, TX", "Fort Worth, TX",
        "Plano, TX", "Irving, TX", "Frisco, TX", "Richardson, TX", "Arlington, TX",
        "Round Rock, TX", "McKinney, TX", "El Paso, TX",
        // Utah
        "Salt Lake City, UT", "Provo, UT", "Lehi, UT", "Draper, UT", "Sandy, UT",
        // Vermont
        "Burlington, VT",
        // Virginia
        "Arlington, VA", "Reston, VA", "McLean, VA", "Tysons, VA", "Richmond, VA",
        "Virginia Beach, VA", "Herndon, VA", "Fairfax, VA", "Alexandria, VA", "Norfolk, VA",
        // Washington
        "Seattle, WA", "Bellevue, WA", "Redmond, WA", "Kirkland, WA", "Tacoma, WA",
        "Spokane, WA", "Vancouver, WA",
        // West Virginia
        "Charleston, WV",
        // Wisconsin
        "Milwaukee, WI", "Madison, WI",
        // Wyoming
        "Cheyenne, WY",
    ]

    /// All searchable entries: cities + "StateName (state-wide)" + "Remote"
    static let allEntries: [LocationEntry] = {
        var entries: [LocationEntry] = []

        // Remote first
        entries.append(LocationEntry(display: "Remote", searchValue: "Remote", type: .remote))

        // States — for state-wide search
        for state in states {
            entries.append(LocationEntry(
                display: "\(state.name) (state-wide)",
                searchValue: state.name,
                type: .state
            ))
        }

        // Cities
        for city in cities where city != "Remote" {
            entries.append(LocationEntry(display: city, searchValue: city, type: .city))
        }

        return entries
    }()

    /// Search entries by query — matches city name, state name, or state abbreviation
    static func search(_ query: String, limit: Int = 8) -> [LocationEntry] {
        guard !query.isEmpty else { return [] }
        let q = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

        // Score each entry
        var scored: [(entry: LocationEntry, score: Int)] = []
        for entry in allEntries {
            let display = entry.display.lowercased()
            let searchVal = entry.searchValue.lowercased()

            if display.hasPrefix(q) || searchVal.hasPrefix(q) {
                // Prefix match — highest priority
                scored.append((entry, entry.type == .remote ? 100 : 90))
            } else if display.contains(q) || searchVal.contains(q) {
                // Substring match
                scored.append((entry, 50))
            } else {
                // Check state abbreviation match (e.g. "ca" matches California cities)
                if q.count == 2 {
                    let abbrev = stateAbbrevForEntry(entry)
                    if abbrev?.lowercased() == q {
                        scored.append((entry, entry.type == .state ? 80 : 40))
                    }
                }
            }
        }

        scored.sort { $0.score > $1.score }
        return Array(scored.prefix(limit).map(\.entry))
    }

    private static func stateAbbrevForEntry(_ entry: LocationEntry) -> String? {
        switch entry.type {
        case .remote: return nil
        case .state:
            return states.first { $0.name == entry.searchValue }?.abbrev
        case .city:
            // Extract state abbrev from "City, ST"
            let parts = entry.searchValue.components(separatedBy: ", ")
            return parts.count > 1 ? parts.last : nil
        }
    }
}

struct LocationEntry: Identifiable, Hashable {
    let id: String
    let display: String
    let searchValue: String
    let type: LocationType

    init(display: String, searchValue: String, type: LocationType) {
        self.id = "\(type)_\(searchValue)"
        self.display = display
        self.searchValue = searchValue
        self.type = type
    }

    enum LocationType: Hashable {
        case city, state, remote
    }
}
