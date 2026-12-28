import Foundation

/// Fetches salary data from BLS (Occupational Employment Statistics) and H1B LCA disclosure data.
actor SalaryDataService {
    private let network: NetworkManager

    init(network: NetworkManager = .shared) {
        self.network = network
    }

    // MARK: - BLS OES Data

    /// Maps role keywords to BLS SOC occupation codes.
    /// Order matters: more specific phrases must appear before generic ones,
    /// because matching uses first-hit on a length-sorted scan.
    /// Each tuple is (matchKeyword, socCode, blsLabel).
    private static let socCodeMap: [(keyword: String, code: String, label: String)] = [
        // Engineering leadership — must come before generic "engineer"
        ("vp of engineering",            "11-3021", "Computer & Information Systems Managers"),
        ("vp engineering",               "11-3021", "Computer & Information Systems Managers"),
        ("head of engineering",          "11-3021", "Computer & Information Systems Managers"),
        ("director of engineering",      "11-3021", "Computer & Information Systems Managers"),
        ("engineering manager",          "11-3021", "Computer & Information Systems Managers"),
        ("engineering director",         "11-3021", "Computer & Information Systems Managers"),
        ("cto",                          "11-3021", "Computer & Information Systems Managers"),
        ("chief technology officer",     "11-3021", "Computer & Information Systems Managers"),
        ("chief information officer",    "11-3021", "Computer & Information Systems Managers"),
        ("cio",                          "11-3021", "Computer & Information Systems Managers"),
        ("it manager",                   "11-3021", "Computer & Information Systems Managers"),
        ("technical lead",               "15-1252", "Software Developers"),
        ("tech lead",                    "15-1252", "Software Developers"),
        ("staff engineer",               "15-1252", "Software Developers"),
        ("principal engineer",           "15-1252", "Software Developers"),

        // Specific engineering roles — must come before generic "engineer"/"developer"
        ("machine learning engineer",    "15-2051", "Data Scientists"),
        ("ml engineer",                  "15-2051", "Data Scientists"),
        ("ai engineer",                  "15-2051", "Data Scientists"),
        ("data engineer",                "15-1252", "Software Developers"),
        ("site reliability engineer",    "15-1244", "Network & Computer Systems Administrators"),
        ("sre",                          "15-1244", "Network & Computer Systems Administrators"),
        ("devops engineer",              "15-1244", "Network & Computer Systems Administrators"),
        ("platform engineer",            "15-1244", "Network & Computer Systems Administrators"),
        ("security engineer",            "15-1212", "Information Security Analysts"),
        ("qa engineer",                  "15-1253", "Software Quality Assurance Analysts"),
        ("test engineer",                "15-1253", "Software Quality Assurance Analysts"),
        ("frontend engineer",            "15-1254", "Web Developers"),
        ("front-end engineer",           "15-1254", "Web Developers"),
        ("backend engineer",             "15-1252", "Software Developers"),
        ("back-end engineer",            "15-1252", "Software Developers"),
        ("full stack engineer",          "15-1252", "Software Developers"),
        ("fullstack engineer",           "15-1252", "Software Developers"),
        ("ios engineer",                 "15-1252", "Software Developers"),
        ("android engineer",             "15-1252", "Software Developers"),
        ("mobile engineer",              "15-1252", "Software Developers"),
        ("embedded engineer",            "15-1252", "Software Developers"),
        ("software engineer",            "15-1252", "Software Developers"),
        ("software developer",           "15-1252", "Software Developers"),
        ("web developer",                "15-1254", "Web Developers"),
        ("frontend developer",           "15-1254", "Web Developers"),
        ("backend developer",            "15-1252", "Software Developers"),
        ("full stack developer",         "15-1252", "Software Developers"),
        ("fullstack developer",          "15-1252", "Software Developers"),

        // Data / analytics
        ("data scientist",               "15-2051", "Data Scientists"),
        ("data analyst",                 "15-2051", "Data Scientists"),
        ("research scientist",           "15-2051", "Data Scientists"),
        ("business analyst",             "13-1111", "Management Analysts"),
        ("analytics engineer",           "15-1252", "Software Developers"),

        // Product / project / program
        ("product manager",              "13-1199", "Business Operations Specialists, All Other"),
        ("product owner",                "13-1199", "Business Operations Specialists, All Other"),
        ("technical product manager",    "13-1199", "Business Operations Specialists, All Other"),
        ("group product manager",        "11-2021", "Marketing Managers"),
        ("director of product",          "11-2021", "Marketing Managers"),
        ("vp of product",                "11-2021", "Marketing Managers"),
        ("project manager",              "13-1082", "Project Management Specialists"),
        ("program manager",              "13-1082", "Project Management Specialists"),
        ("technical program manager",    "13-1082", "Project Management Specialists"),
        ("scrum master",                 "13-1082", "Project Management Specialists"),

        // Design
        ("ux designer",                  "27-1024", "Graphic Designers"),
        ("ui designer",                  "27-1024", "Graphic Designers"),
        ("product designer",             "27-1024", "Graphic Designers"),
        ("graphic designer",             "27-1024", "Graphic Designers"),
        ("ux researcher",                "19-3033", "Industrial-Organizational Psychologists"),
        ("designer",                     "27-1024", "Graphic Designers"),

        // Security & infra
        ("security analyst",             "15-1212", "Information Security Analysts"),
        ("information security",         "15-1212", "Information Security Analysts"),
        ("cybersecurity",                "15-1212", "Information Security Analysts"),
        ("network engineer",             "15-1241", "Computer Network Architects"),
        ("network architect",            "15-1241", "Computer Network Architects"),
        ("systems administrator",        "15-1244", "Network & Computer Systems Administrators"),
        ("sysadmin",                     "15-1244", "Network & Computer Systems Administrators"),
        ("database administrator",       "15-1242", "Database Administrators"),
        ("dba",                          "15-1242", "Database Administrators"),
        ("solutions architect",          "15-1299", "Computer Occupations, All Other"),
        ("cloud architect",              "15-1299", "Computer Occupations, All Other"),
        ("devops",                       "15-1244", "Network & Computer Systems Administrators"),
        ("cloud engineer",               "15-1244", "Network & Computer Systems Administrators"),

        // Marketing / sales / ops
        ("marketing manager",            "11-2021", "Marketing Managers"),
        ("sales manager",                "11-2022", "Sales Managers"),
        ("account executive",            "41-3091", "Sales Reps, Services"),
        ("sales representative",         "41-3091", "Sales Reps, Services"),
        ("customer success",             "13-1199", "Business Operations Specialists, All Other"),
        ("operations manager",           "11-1021", "General & Operations Managers"),
        ("general manager",              "11-1021", "General & Operations Managers"),
        ("public relations",             "27-3031", "Public Relations Specialists"),
        ("copywriter",                   "27-3043", "Writers and Authors"),
        ("technical writer",             "27-3042", "Technical Writers"),

        // Healthcare — physicians/surgeons grouped under SOC 29-1210
        ("nurse practitioner",           "29-1171", "Nurse Practitioners"),
        ("registered nurse",             "29-1141", "Registered Nurses"),
        ("licensed practical nurse",     "29-2061", "Licensed Practical Nurses"),
        ("physician assistant",          "29-1071", "Physician Assistants"),
        ("anesthesiologist",             "29-1211", "Anesthesiologists"),
        ("psychiatrist",                 "29-1223", "Psychiatrists"),
        ("radiologist",                  "29-1224", "Radiologists"),
        ("surgeon",                      "29-1248", "Surgeons, Except Ophthalmologists"),
        ("physician",                    "29-1228", "Physicians, All Other"),
        ("medical doctor",               "29-1228", "Physicians, All Other"),
        ("dentist",                      "29-1021", "Dentists, General"),
        ("pharmacist",                   "29-1051", "Pharmacists"),
        ("physical therapist",           "29-1123", "Physical Therapists"),
        ("occupational therapist",       "29-1122", "Occupational Therapists"),
        ("speech therapist",             "29-1127", "Speech-Language Pathologists"),
        ("veterinarian",                 "29-1131", "Veterinarians"),
        ("optometrist",                  "29-1041", "Optometrists"),
        ("medical assistant",            "31-9092", "Medical Assistants"),
        ("dental hygienist",             "29-1292", "Dental Hygienists"),
        ("paramedic",                    "29-2042", "Paramedics"),
        ("dietitian",                    "29-1031", "Dietitians and Nutritionists"),

        // Finance / accounting
        ("financial analyst",            "13-2051", "Financial and Investment Analysts"),
        ("investment analyst",           "13-2051", "Financial and Investment Analysts"),
        ("financial advisor",            "13-2052", "Personal Financial Advisors"),
        ("accountant",                   "13-2011", "Accountants and Auditors"),
        ("auditor",                      "13-2011", "Accountants and Auditors"),
        ("controller",                   "11-3031", "Financial Managers"),
        ("financial manager",            "11-3031", "Financial Managers"),
        ("cfo",                          "11-3031", "Financial Managers"),
        ("chief financial officer",      "11-3031", "Financial Managers"),
        ("actuary",                      "15-2011", "Actuaries"),
        ("budget analyst",               "13-2031", "Budget Analysts"),
        ("loan officer",                 "13-2072", "Loan Officers"),
        ("tax preparer",                 "13-2082", "Tax Preparers"),
        ("bookkeeper",                   "43-3031", "Bookkeeping, Accounting & Auditing Clerks"),

        // Legal
        ("lawyer",                       "23-1011", "Lawyers"),
        ("attorney",                     "23-1011", "Lawyers"),
        ("paralegal",                    "23-2011", "Paralegals and Legal Assistants"),
        ("judge",                        "23-1023", "Judges, Magistrate Judges, and Magistrates"),
        ("legal assistant",              "23-2011", "Paralegals and Legal Assistants"),

        // Education
        ("elementary teacher",           "25-2021", "Elementary School Teachers"),
        ("high school teacher",          "25-2031", "Secondary School Teachers"),
        ("middle school teacher",        "25-2022", "Middle School Teachers"),
        ("preschool teacher",            "25-2011", "Preschool Teachers"),
        ("special education teacher",    "25-2050", "Special Education Teachers"),
        ("professor",                    "25-1099", "Postsecondary Teachers"),
        ("school principal",             "11-9032", "Education Administrators"),
        ("school counselor",             "21-1012", "Educational, Guidance, and Career Counselors"),
        ("librarian",                    "25-4022", "Librarians and Media Collections Specialists"),
        ("teacher",                      "25-2031", "Secondary School Teachers"),

        // Skilled trades / construction
        ("electrician",                  "47-2111", "Electricians"),
        ("plumber",                      "47-2152", "Plumbers, Pipefitters, and Steamfitters"),
        ("carpenter",                    "47-2031", "Carpenters"),
        ("welder",                       "51-4121", "Welders, Cutters, Solderers, and Brazers"),
        ("hvac technician",              "49-9021", "HVAC Mechanics and Installers"),
        ("construction manager",         "11-9021", "Construction Managers"),
        ("civil engineer",               "17-2051", "Civil Engineers"),
        ("mechanical engineer",          "17-2141", "Mechanical Engineers"),
        ("electrical engineer",          "17-2071", "Electrical Engineers"),
        ("chemical engineer",            "17-2041", "Chemical Engineers"),
        ("aerospace engineer",           "17-2011", "Aerospace Engineers"),
        ("industrial engineer",          "17-2112", "Industrial Engineers"),
        ("architect",                    "17-1011", "Architects, Except Landscape and Naval"),
        ("surveyor",                     "17-1022", "Surveyors"),

        // Science
        ("chemist",                      "19-2031", "Chemists"),
        ("biologist",                    "19-1029", "Biological Scientists, All Other"),
        ("physicist",                    "19-2012", "Physicists"),
        ("geologist",                    "19-2042", "Geoscientists"),
        ("environmental scientist",      "19-2041", "Environmental Scientists and Specialists"),
        ("epidemiologist",               "19-1041", "Epidemiologists"),
        ("microbiologist",               "19-1022", "Microbiologists"),
        ("statistician",                 "15-2041", "Statisticians"),

        // HR / admin
        ("human resources manager",      "11-3121", "Human Resources Managers"),
        ("hr manager",                   "11-3121", "Human Resources Managers"),
        ("recruiter",                    "13-1071", "Human Resources Specialists"),
        ("hr specialist",                "13-1071", "Human Resources Specialists"),
        ("training manager",             "11-3131", "Training and Development Managers"),
        ("executive assistant",          "43-6011", "Executive Secretaries and Administrative Assistants"),
        ("administrative assistant",     "43-6014", "Secretaries and Administrative Assistants"),
        ("office manager",               "43-1011", "First-Line Supervisors of Office Workers"),

        // Supply chain / logistics
        ("logistics manager",            "11-3071", "Transportation, Storage, and Distribution Managers"),
        ("supply chain manager",         "11-3071", "Transportation, Storage, and Distribution Managers"),
        ("warehouse manager",            "11-3071", "Transportation, Storage, and Distribution Managers"),
        ("truck driver",                 "53-3032", "Heavy and Tractor-Trailer Truck Drivers"),
        ("forklift operator",            "53-7051", "Industrial Truck and Tractor Operators"),
        ("buyer",                        "13-1023", "Purchasing Agents"),
        ("procurement",                  "13-1023", "Purchasing Agents"),

        // Media / arts
        ("journalist",                   "27-3023", "News Analysts, Reporters, and Journalists"),
        ("reporter",                     "27-3023", "News Analysts, Reporters, and Journalists"),
        ("editor",                       "27-3041", "Editors"),
        ("photographer",                 "27-4021", "Photographers"),
        ("videographer",                 "27-4032", "Film and Video Editors"),
        ("video editor",                 "27-4032", "Film and Video Editors"),
        ("musician",                     "27-2042", "Musicians and Singers"),
        ("actor",                        "27-2011", "Actors"),

        // Hospitality / service
        ("chef",                         "35-1011", "Chefs and Head Cooks"),
        ("cook",                         "35-2014", "Cooks, Restaurant"),
        ("bartender",                    "35-3011", "Bartenders"),
        ("server",                       "35-3031", "Waiters and Waitresses"),
        ("hotel manager",                "11-9081", "Lodging Managers"),
        ("event planner",                "13-1121", "Meeting, Convention, and Event Planners"),

        // Public service / safety
        ("police officer",               "33-3051", "Police and Sheriff's Patrol Officers"),
        ("firefighter",                  "33-2011", "Firefighters"),
        ("social worker",                "21-1021", "Child, Family, and School Social Workers"),
        ("paralegal",                    "23-2011", "Paralegals and Legal Assistants"),
        ("psychologist",                 "19-3033", "Clinical and Counseling Psychologists"),
        ("counselor",                    "21-1014", "Mental Health Counselors"),
        ("therapist",                    "21-1013", "Marriage and Family Therapists"),

        // Retail
        ("retail manager",               "41-1011", "First-Line Supervisors of Retail Sales Workers"),
        ("cashier",                      "41-2011", "Cashiers"),
        ("store manager",                "41-1011", "First-Line Supervisors of Retail Sales Workers"),

        // Generic fallthroughs — these MUST be at the very bottom because
        // they only fire if nothing more specific matched.
        ("engineer",                     "15-1252", "Software Developers"),
        ("developer",                    "15-1252", "Software Developers"),
        ("swe",                          "15-1252", "Software Developers"),
    ]

    /// Find matching SOC codes for user's target roles.
    /// Returns an empty array when nothing matches — callers should surface
    /// "couldn't match this title" rather than fall back to a wrong default,
    /// which produced misleading identical numbers for unrelated roles.
    func matchRoles(_ targetRoles: [String]) -> [(role: String, socCode: String, label: String)] {
        var matches: [(role: String, socCode: String, label: String)] = []
        var seen = Set<String>()

        for role in targetRoles {
            let lower = role.lowercased()
            // The map is already ordered most-specific first, so first match wins.
            for entry in Self.socCodeMap {
                if lower.contains(entry.keyword) && !seen.contains(entry.code) {
                    matches.append((role: role, socCode: entry.code, label: entry.label))
                    seen.insert(entry.code)
                    break
                }
            }
        }

        return matches
    }

    /// Fetch BLS salary percentiles for an occupation.
    /// Uses BLS OES annual mean wage series.
    /// `location` can be a city ("San Francisco, CA"), a state name ("California"),
    /// a state abbreviation ("CA"), or nil for national-level data.
    /// If a state is supplied but BLS has no data for that SOC × state combo,
    /// transparently falls back to national data with `areaLabel` reflecting it.
    /// Returns nil if both queries fail.
    func fetchBLSSalary(socCode: String, location: String? = nil) async -> BLSSalaryData? {
        let soc = socCode.replacingOccurrences(of: "-", with: "")

        // Try state-level data first if a recognizable location was provided.
        if let loc = location, let fips = Self.stateFIPS(for: loc) {
            let stateName = Self.stateName(forFIPS: fips) ?? loc
            if var stateData = await fetchBLSSeries(soc: soc, areaPrefix: "OEUS\(fips)00000") {
                stateData.areaLabel = stateName
                return stateData
            }
            // Fall through to national if state data is unavailable for this SOC.
        }

        if var national = await fetchBLSSeries(soc: soc, areaPrefix: "OEUN0000000") {
            national.areaLabel = "National"
            return national
        }
        return nil
    }

    /// Inner BLS API call for a given SOC and 11-char area prefix.
    /// `areaPrefix` is "OEU" + areaType(1) + areaCode(7) — i.e. 11 chars.
    /// We append the 6-char industry filter "000000", the 6-char SOC, and
    /// the 2-char datatype suffix to build each series ID.
    private func fetchBLSSeries(soc: String, areaPrefix: String) async -> BLSSalaryData? {
        // datatype: 04=mean wage, 08=25th, 12=median, 13=75th, 14=90th
        let base = "\(areaPrefix)000000"
        let seriesIds = [
            "\(base)\(soc)04",
            "\(base)\(soc)08",
            "\(base)\(soc)12",
            "\(base)\(soc)13",
            "\(base)\(soc)14",
        ]

        guard let url = URL(string: "https://api.bls.gov/publicAPI/v2/timeseries/data/") else { return nil }

        let payload: [String: Any] = [
            "seriesid": seriesIds,
            // Ask for a rolling window. BLS annual data is published with a
            // lag, so parsing the newest returned point is more reliable than
            // freezing the app to a historical pair of years.
            "startyear": String(max(2020, Calendar.current.component(.year, from: Date()) - 3)),
            "endyear": String(Calendar.current.component(.year, from: Date()) - 1),
        ]

        do {
            let body = try JSONSerialization.data(withJSONObject: payload)
            let data = try await network.postData(url, body: body)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard let results = json?["Results"] as? [String: Any],
                  let series = results["series"] as? [[String: Any]] else { return nil }

            var mean: Int?
            var p25: Int?
            var median: Int?
            var p75: Int?
            var p90: Int?
            var latestYear: String?

            for s in series {
                guard let seriesID = s["seriesID"] as? String,
                      let dataPoints = s["data"] as? [[String: Any]],
                      let latest = dataPoints.first,
                      let valueStr = latest["value"] as? String,
                      let value = Int(valueStr) else { continue }

                latestYear = latestYear ?? latest["year"] as? String

                if seriesID.hasSuffix("04") { mean = value }
                else if seriesID.hasSuffix("08") { p25 = value }
                else if seriesID.hasSuffix("12") { median = value }
                else if seriesID.hasSuffix("13") { p75 = value }
                else if seriesID.hasSuffix("14") { p90 = value }
            }

            guard let m = median else { return nil }

            return BLSSalaryData(
                mean: mean ?? m,
                p25: p25 ?? Int(Double(m) * 0.8),
                median: m,
                p75: p75 ?? Int(Double(m) * 1.25),
                p90: p90 ?? Int(Double(m) * 1.5),
                year: latestYear ?? String(Calendar.current.component(.year, from: Date()) - 1)
            )
        } catch {
            return nil
        }
    }

    /// Reverse lookup of FIPS → state display name.
    private static func stateName(forFIPS fips: String) -> String? {
        for (name, code) in stateFIPSByName where code == fips {
            return name.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }
        return nil
    }

    // MARK: - State FIPS resolution

    /// Maps a state name or 2-letter abbreviation to its 2-digit FIPS code.
    /// Accepts city strings like "San Francisco, CA" by extracting the
    /// trailing state abbreviation. Returns nil for unrecognized inputs
    /// (which causes BLS lookups to fall back to national data).
    static func stateFIPS(for location: String) -> String? {
        let trimmed = location.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased() == "remote" { return nil }

        // Try to extract a 2-letter state code from "City, ST" format first.
        if let commaIdx = trimmed.lastIndex(of: ",") {
            let tail = trimmed[trimmed.index(after: commaIdx)...]
                .trimmingCharacters(in: .whitespaces)
                .uppercased()
            if let fips = stateFIPSByAbbrev[tail] {
                return fips
            }
        }

        // Otherwise treat the whole string as either a state name or abbreviation.
        let upper = trimmed.uppercased()
        if let fips = stateFIPSByAbbrev[upper] {
            return fips
        }
        if let fips = stateFIPSByName[trimmed.lowercased()] {
            return fips
        }
        return nil
    }

    private static let stateFIPSByAbbrev: [String: String] = [
        "AL": "01", "AK": "02", "AZ": "04", "AR": "05", "CA": "06", "CO": "08",
        "CT": "09", "DE": "10", "DC": "11", "FL": "12", "GA": "13", "HI": "15",
        "ID": "16", "IL": "17", "IN": "18", "IA": "19", "KS": "20", "KY": "21",
        "LA": "22", "ME": "23", "MD": "24", "MA": "25", "MI": "26", "MN": "27",
        "MS": "28", "MO": "29", "MT": "30", "NE": "31", "NV": "32", "NH": "33",
        "NJ": "34", "NM": "35", "NY": "36", "NC": "37", "ND": "38", "OH": "39",
        "OK": "40", "OR": "41", "PA": "42", "RI": "44", "SC": "45", "SD": "46",
        "TN": "47", "TX": "48", "UT": "49", "VT": "50", "VA": "51", "WA": "53",
        "WV": "54", "WI": "55", "WY": "56",
    ]

    private static let stateFIPSByName: [String: String] = [
        "alabama": "01", "alaska": "02", "arizona": "04", "arkansas": "05",
        "california": "06", "colorado": "08", "connecticut": "09", "delaware": "10",
        "district of columbia": "11", "washington dc": "11", "florida": "12",
        "georgia": "13", "hawaii": "15", "idaho": "16", "illinois": "17",
        "indiana": "18", "iowa": "19", "kansas": "20", "kentucky": "21",
        "louisiana": "22", "maine": "23", "maryland": "24", "massachusetts": "25",
        "michigan": "26", "minnesota": "27", "mississippi": "28", "missouri": "29",
        "montana": "30", "nebraska": "31", "nevada": "32", "new hampshire": "33",
        "new jersey": "34", "new mexico": "35", "new york": "36", "north carolina": "37",
        "north dakota": "38", "ohio": "39", "oklahoma": "40", "oregon": "41",
        "pennsylvania": "42", "rhode island": "44", "south carolina": "45",
        "south dakota": "46", "tennessee": "47", "texas": "48", "utah": "49",
        "vermont": "50", "virginia": "51", "washington": "53", "west virginia": "54",
        "wisconsin": "55", "wyoming": "56",
    ]

    // MARK: - H1B Data

    /// Fetch H1B salary data for a job title from h1bdata.info.
    /// `location` may be a city ("San Francisco, CA"), a state, or nil.
    /// h1bdata.info only supports a *city* filter — state-only filtering returns
    /// zero rows. So when the caller passes a bare state name, we drop the
    /// filter and return nationwide H1B data instead of silently breaking the
    /// lookup. Cities embedded in "City, ST" form are extracted and passed.
    func fetchH1BSalaries(jobTitle: String, location: String? = nil) async -> H1BSalaryData? {
        let cityParam: String = {
            guard let loc = location?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !loc.isEmpty, loc.lowercased() != "remote" else { return "" }
            // "San Francisco, CA" → "San Francisco" (extract the city portion).
            if let commaIdx = loc.lastIndex(of: ",") {
                return String(loc[..<commaIdx]).trimmingCharacters(in: .whitespaces)
            }
            // Bare state name or 2-letter abbrev → no city filter, fall back
            // to nationwide H1B data so the user still gets *something*.
            if Self.stateFIPS(for: loc) != nil {
                return ""
            }
            // Otherwise treat the whole string as a city name.
            return loc
        }()

        var components = URLComponents(string: "https://h1bdata.info/index.php")!
        components.queryItems = [
            URLQueryItem(name: "em", value: ""),
            URLQueryItem(name: "job", value: jobTitle),
            URLQueryItem(name: "city", value: cityParam),
            URLQueryItem(name: "year", value: "2024"),
        ]
        guard let url = components.url else { return nil }

        do {
            let data = try await network.getData(url)
            guard let html = String(data: data, encoding: .utf8) else { return nil }
            return parseH1BPage(html: html, title: jobTitle)
        } catch {
            return nil
        }
    }

    /// Parse H1B salary entries from HTML table rows
    private func parseH1BPage(html: String, title: String) -> H1BSalaryData? {
        // Extract salary values from HTML table — look for $ amounts
        let pattern = "\\$[\\d,]+"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))

        var salaries: [Int] = []
        for match in matches.prefix(200) {
            if let range = Range(match.range, in: html) {
                let str = html[range].replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "")
                if let val = Int(str), val > 20000 && val < 500000 {
                    salaries.append(val)
                }
            }
        }

        guard salaries.count >= 3 else { return nil }

        salaries.sort()
        let count = salaries.count
        let median = salaries[count / 2]
        let p25 = salaries[count / 4]
        let p75 = salaries[count * 3 / 4]
        let avg = salaries.reduce(0, +) / count
        let min = salaries.first ?? 0
        let max = salaries.last ?? 0

        return H1BSalaryData(
            title: title,
            count: count,
            average: avg,
            median: median,
            p25: p25,
            p75: p75,
            min: min,
            max: max,
            year: "2024"
        )
    }
}

// MARK: - Models

struct BLSSalaryData: Sendable {
    let mean: Int
    let p25: Int
    let median: Int
    let p75: Int
    let p90: Int
    let year: String
    /// Display label describing the geographic scope of these numbers
    /// (e.g. "National", "California"). Set by fetchBLSSalary based on
    /// what was actually requested and returned.
    var areaLabel: String = "National"
}

struct H1BSalaryData: Sendable {
    let title: String
    let count: Int
    let average: Int
    let median: Int
    let p25: Int
    let p75: Int
    let min: Int
    let max: Int
    let year: String
}

struct SalaryInsight: Identifiable, Sendable {
    let id = UUID()
    let role: String
    let blsLabel: String
    let bls: BLSSalaryData?
    let h1b: H1BSalaryData?
    /// Geographic scope the user requested for this lookup.
    /// nil for cached/target-role results that don't track location.
    var locationLabel: String? = nil
}
