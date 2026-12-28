import Foundation

/// Curated job roles across all major domains for typeahead suggestions.
enum JobRoles {

    enum Domain: String, CaseIterable {
        case tech = "Tech"
        case healthcare = "Healthcare"
        case finance = "Finance"
        case marketing = "Marketing"
        case sales = "Sales"
        case design = "Design"
        case operations = "Operations"
        case hr = "HR"
        case legal = "Legal"
        case education = "Education"
        case construction = "Construction"
        case executive = "Executive"
        case data = "Data"
        case product = "Product"
        case science = "Science"
        case media = "Media"
        case consulting = "Consulting"
        case supply = "Supply Chain"
        case government = "Government"
        case retail = "Retail"
    }

    struct Role: Identifiable, Hashable {
        let id: String
        let title: String
        let domain: Domain

        init(title: String, domain: Domain) {
            self.id = "\(domain.rawValue)_\(title)"
            self.title = title
            self.domain = domain
        }
    }

    static let allRoles: [Role] = {
        var roles: [Role] = []

        // MARK: - Tech / Engineering
        let tech: [String] = [
            "Software Engineer", "Senior Software Engineer", "Staff Software Engineer", "Principal Software Engineer",
            "Frontend Engineer", "Frontend Developer", "Backend Engineer", "Backend Developer",
            "Fullstack Engineer", "Fullstack Developer", "Full Stack Developer",
            "iOS Engineer", "iOS Developer", "Android Engineer", "Android Developer", "Mobile Engineer",
            "DevOps Engineer", "Site Reliability Engineer", "SRE", "Platform Engineer", "Infrastructure Engineer",
            "Cloud Engineer", "Cloud Architect", "Solutions Architect", "Systems Architect",
            "Security Engineer", "Cybersecurity Engineer", "Application Security Engineer", "Security Analyst",
            "QA Engineer", "Quality Assurance Engineer", "Test Engineer", "SDET", "Automation Engineer",
            "Embedded Systems Engineer", "Firmware Engineer", "Hardware Engineer",
            "Network Engineer", "Systems Administrator", "IT Manager", "IT Director",
            "Database Administrator", "DBA", "Release Engineer", "Build Engineer",
            "Technical Lead", "Tech Lead", "Engineering Manager", "Director of Engineering",
            "VP of Engineering", "Head of Engineering", "CTO", "Chief Technology Officer",
            "Blockchain Engineer", "Smart Contract Developer", "Web3 Engineer",
            "Game Developer", "Game Engineer", "Unity Developer", "Unreal Developer",
            "AR/VR Engineer", "Computer Vision Engineer", "Robotics Engineer",
            "API Engineer", "Integration Engineer", "Middleware Engineer",
            "Performance Engineer", "Reliability Engineer",
            "Support Engineer", "Technical Support Engineer", "Solutions Engineer", "Sales Engineer",
            "Developer Advocate", "Developer Relations Engineer", "Technical Writer",
        ]
        roles += tech.map { Role(title: $0, domain: .tech) }

        // MARK: - Data
        let data: [String] = [
            "Data Scientist", "Senior Data Scientist", "Staff Data Scientist",
            "Data Engineer", "Senior Data Engineer", "Data Platform Engineer",
            "Data Analyst", "Senior Data Analyst", "Business Intelligence Analyst",
            "Machine Learning Engineer", "ML Engineer", "Senior ML Engineer",
            "AI Engineer", "AI Research Scientist", "AI/ML Engineer",
            "Deep Learning Engineer", "NLP Engineer", "Computer Vision Researcher",
            "MLOps Engineer", "Data Architect", "Analytics Engineer",
            "Quantitative Analyst", "Quantitative Researcher", "Quant Developer",
            "Research Scientist", "Applied Scientist", "Research Engineer",
            "Data Operations Manager", "Head of Data", "VP of Data",
            "Chief Data Officer", "Director of Data Science", "Director of Analytics",
            "ETL Developer", "Data Warehouse Engineer", "BI Developer",
            "Statistician", "Biostatistician",
        ]
        roles += data.map { Role(title: $0, domain: .data) }

        // MARK: - Product
        let product: [String] = [
            "Product Manager", "Senior Product Manager", "Staff Product Manager",
            "Principal Product Manager", "Group Product Manager",
            "Product Owner", "Technical Product Manager",
            "Director of Product", "VP of Product", "Head of Product",
            "Chief Product Officer", "Product Analyst",
            "Product Operations Manager", "Product Marketing Manager",
            "Growth Product Manager", "Platform Product Manager",
        ]
        roles += product.map { Role(title: $0, domain: .product) }

        // MARK: - Design
        let design: [String] = [
            "Product Designer", "Senior Product Designer", "Staff Product Designer",
            "UX Designer", "Senior UX Designer", "UI Designer", "UX/UI Designer",
            "UX Researcher", "Senior UX Researcher", "Design Researcher",
            "Interaction Designer", "Visual Designer", "Motion Designer",
            "Brand Designer", "Graphic Designer", "Creative Director",
            "Design Manager", "Head of Design", "VP of Design",
            "Design Systems Designer", "Design Technologist",
            "Service Designer", "Content Designer",
            "User Interface Engineer", "Design Engineer",
            "Art Director", "Creative Lead",
            "Industrial Designer", "3D Designer",
        ]
        roles += design.map { Role(title: $0, domain: .design) }

        // MARK: - Marketing
        let marketing: [String] = [
            "Marketing Manager", "Senior Marketing Manager", "Marketing Director",
            "Growth Marketing Manager", "Growth Hacker", "Growth Lead",
            "Content Marketing Manager", "Content Strategist", "Content Writer",
            "SEO Specialist", "SEO Manager", "SEM Specialist", "SEM Manager",
            "Social Media Manager", "Social Media Strategist",
            "Digital Marketing Manager", "Performance Marketing Manager",
            "Email Marketing Manager", "Marketing Automation Specialist",
            "Brand Manager", "Brand Strategist", "Brand Marketing Manager",
            "Communications Manager", "PR Manager", "Public Relations Specialist",
            "Demand Generation Manager", "Field Marketing Manager",
            "Marketing Analyst", "Marketing Operations Manager",
            "VP of Marketing", "CMO", "Chief Marketing Officer", "Head of Marketing",
            "Copywriter", "Senior Copywriter", "Creative Copywriter",
            "Event Marketing Manager", "Partner Marketing Manager",
            "Product Marketing Manager", "Product Marketing Lead",
        ]
        roles += marketing.map { Role(title: $0, domain: .marketing) }

        // MARK: - Sales
        let sales: [String] = [
            "Account Executive", "Senior Account Executive", "Enterprise Account Executive",
            "Sales Development Representative", "SDR", "Business Development Representative", "BDR",
            "Account Manager", "Senior Account Manager", "Key Account Manager",
            "Sales Manager", "Regional Sales Manager", "Sales Director",
            "VP of Sales", "Head of Sales", "Chief Revenue Officer", "CRO",
            "Inside Sales Representative", "Outside Sales Representative",
            "Sales Operations Manager", "Sales Operations Analyst", "Revenue Operations Manager",
            "Sales Engineer", "Solutions Consultant", "Pre-Sales Engineer",
            "Customer Success Manager", "Senior Customer Success Manager",
            "Customer Success Director", "VP of Customer Success",
            "Business Development Manager", "Partnerships Manager",
            "Channel Sales Manager", "Enterprise Sales Manager",
            "Territory Manager", "Sales Enablement Manager",
        ]
        roles += sales.map { Role(title: $0, domain: .sales) }

        // MARK: - Healthcare
        let healthcare: [String] = [
            "Registered Nurse", "Nurse Practitioner", "Licensed Practical Nurse",
            "Physician", "Physician Assistant", "Medical Doctor",
            "Surgeon", "Anesthesiologist", "Radiologist", "Psychiatrist",
            "Pharmacist", "Clinical Pharmacist", "Pharmacy Technician",
            "Physical Therapist", "Occupational Therapist", "Speech Therapist",
            "Medical Assistant", "Certified Nursing Assistant", "CNA",
            "Dental Hygienist", "Dentist", "Orthodontist",
            "Clinical Research Coordinator", "Clinical Research Associate",
            "Medical Director", "Chief Medical Officer", "CMO",
            "Health Informatics Specialist", "Healthcare Data Analyst",
            "Hospital Administrator", "Healthcare Administrator",
            "Mental Health Counselor", "Psychologist", "Social Worker",
            "Emergency Medical Technician", "EMT", "Paramedic",
            "Lab Technician", "Medical Technologist", "Pathologist",
            "Respiratory Therapist", "Dietitian", "Nutritionist",
            "Home Health Aide", "Hospice Nurse",
            "Biomedical Engineer", "Clinical Engineer",
            "Health Coach", "Wellness Coordinator",
            "Epidemiologist", "Public Health Analyst",
            "Veterinarian", "Veterinary Technician",
        ]
        roles += healthcare.map { Role(title: $0, domain: .healthcare) }

        // MARK: - Finance
        let finance: [String] = [
            "Financial Analyst", "Senior Financial Analyst", "FP&A Analyst",
            "Investment Banker", "Investment Analyst", "Portfolio Manager",
            "Accountant", "Senior Accountant", "Staff Accountant", "CPA",
            "Controller", "VP of Finance", "CFO", "Chief Financial Officer",
            "Tax Accountant", "Tax Manager", "Tax Director",
            "Auditor", "Internal Auditor", "External Auditor",
            "Compliance Officer", "Compliance Analyst", "Compliance Manager",
            "Risk Analyst", "Risk Manager", "Credit Analyst",
            "Financial Advisor", "Wealth Manager", "Financial Planner",
            "Treasurer", "Treasury Analyst",
            "Actuary", "Underwriter", "Insurance Agent",
            "Loan Officer", "Mortgage Specialist", "Bank Manager",
            "Private Equity Associate", "Venture Capital Analyst",
            "Hedge Fund Analyst", "Equity Research Analyst",
            "Revenue Accountant", "Billing Specialist", "Collections Specialist",
            "Payroll Specialist", "Payroll Manager",
            "Bookkeeper", "Accounts Payable Specialist", "Accounts Receivable Specialist",
        ]
        roles += finance.map { Role(title: $0, domain: .finance) }

        // MARK: - Operations
        let operations: [String] = [
            "Operations Manager", "Senior Operations Manager", "Director of Operations",
            "VP of Operations", "COO", "Chief Operating Officer",
            "Business Operations Manager", "Business Operations Analyst",
            "Project Manager", "Senior Project Manager", "Program Manager",
            "Scrum Master", "Agile Coach",
            "Process Improvement Manager", "Lean Six Sigma Black Belt",
            "Facilities Manager", "Office Manager",
            "Executive Assistant", "Chief of Staff",
            "Business Analyst", "Senior Business Analyst",
            "Strategy Analyst", "Strategy Manager", "Corporate Strategy",
            "Change Management Consultant", "Transformation Lead",
        ]
        roles += operations.map { Role(title: $0, domain: .operations) }

        // MARK: - HR / People
        let hr: [String] = [
            "Recruiter", "Senior Recruiter", "Technical Recruiter",
            "Talent Acquisition Manager", "Talent Acquisition Partner",
            "HR Manager", "HR Director", "VP of People", "CHRO",
            "HR Business Partner", "HRBP",
            "People Operations Manager", "People Operations Specialist",
            "Compensation Analyst", "Benefits Manager", "Total Rewards Manager",
            "Learning & Development Manager", "L&D Specialist",
            "Organizational Development Manager",
            "Diversity & Inclusion Manager", "DEI Lead",
            "Employee Relations Manager", "HR Generalist",
            "Talent Management Director", "Workforce Planning Analyst",
            "Executive Recruiter", "Sourcer",
        ]
        roles += hr.map { Role(title: $0, domain: .hr) }

        // MARK: - Legal
        let legal: [String] = [
            "Corporate Counsel", "General Counsel", "In-House Counsel",
            "Attorney", "Lawyer", "Associate Attorney",
            "Paralegal", "Legal Assistant", "Legal Secretary",
            "Contracts Manager", "Contract Specialist",
            "Compliance Counsel", "Regulatory Counsel",
            "IP Attorney", "Patent Attorney", "Trademark Attorney",
            "Privacy Counsel", "Data Privacy Officer", "DPO",
            "Litigation Attorney", "Trial Attorney",
            "Legal Operations Manager", "Chief Legal Officer", "CLO",
            "Employment Attorney", "Immigration Attorney",
            "Real Estate Attorney", "Tax Attorney",
        ]
        roles += legal.map { Role(title: $0, domain: .legal) }

        // MARK: - Education
        let education: [String] = [
            "Teacher", "High School Teacher", "Elementary Teacher",
            "Professor", "Associate Professor", "Assistant Professor",
            "Instructional Designer", "Curriculum Developer",
            "School Principal", "School Administrator",
            "Academic Advisor", "Guidance Counselor",
            "Tutor", "Teaching Assistant", "Research Assistant",
            "Training Manager", "Corporate Trainer",
            "Education Consultant", "Education Technology Specialist",
            "Dean", "Provost", "School Superintendent",
            "Special Education Teacher", "ESL Teacher",
            "Librarian", "Library Technician",
        ]
        roles += education.map { Role(title: $0, domain: .education) }

        // MARK: - Construction / Trades
        let construction: [String] = [
            "Construction Manager", "Construction Project Manager",
            "General Contractor", "Superintendent",
            "Civil Engineer", "Structural Engineer", "Mechanical Engineer",
            "Electrical Engineer", "Chemical Engineer", "Environmental Engineer",
            "Architect", "Senior Architect", "Landscape Architect",
            "Estimator", "Cost Estimator", "Quantity Surveyor",
            "Safety Manager", "HSE Manager",
            "Plumber", "Electrician", "HVAC Technician",
            "Welder", "Carpenter", "Mason",
            "Surveyor", "CAD Technician", "BIM Manager",
            "Property Manager", "Real Estate Developer",
            "Interior Designer", "Space Planner",
        ]
        roles += construction.map { Role(title: $0, domain: .construction) }

        // MARK: - Executive / C-Suite
        let executive: [String] = [
            "CEO", "Chief Executive Officer",
            "President", "Co-Founder", "Founder",
            "Managing Director", "General Manager",
            "Board Member", "Board Director",
            "Executive Vice President", "SVP", "Senior Vice President",
        ]
        roles += executive.map { Role(title: $0, domain: .executive) }

        // MARK: - Science / Research
        let science: [String] = [
            "Research Scientist", "Senior Research Scientist",
            "Lab Manager", "Lab Technician",
            "Chemist", "Biochemist", "Biologist", "Microbiologist",
            "Physicist", "Materials Scientist",
            "Clinical Scientist", "Pharmaceutical Scientist",
            "Environmental Scientist", "Geologist",
            "R&D Manager", "Director of Research",
            "Science Writer", "Medical Writer",
        ]
        roles += science.map { Role(title: $0, domain: .science) }

        // MARK: - Media / Content
        let media: [String] = [
            "Journalist", "Reporter", "Editor", "Managing Editor",
            "Video Producer", "Video Editor", "Videographer",
            "Photographer", "Photo Editor",
            "Podcast Producer", "Audio Engineer",
            "Social Media Content Creator", "Influencer Marketing Manager",
            "Publisher", "Editorial Director",
            "Screenwriter", "Script Writer",
            "Animator", "Motion Graphics Designer",
        ]
        roles += media.map { Role(title: $0, domain: .media) }

        // MARK: - Consulting
        let consulting: [String] = [
            "Management Consultant", "Strategy Consultant",
            "IT Consultant", "Technology Consultant",
            "Business Consultant", "Senior Consultant",
            "Consultant", "Associate Consultant", "Principal Consultant",
            "Partner", "Managing Partner",
            "Implementation Consultant", "ERP Consultant", "SAP Consultant",
            "Salesforce Consultant", "Salesforce Administrator", "Salesforce Developer",
        ]
        roles += consulting.map { Role(title: $0, domain: .consulting) }

        // MARK: - Supply Chain / Logistics
        let supply: [String] = [
            "Supply Chain Manager", "Supply Chain Analyst",
            "Logistics Manager", "Logistics Coordinator",
            "Procurement Manager", "Procurement Specialist", "Buyer",
            "Warehouse Manager", "Warehouse Supervisor",
            "Inventory Manager", "Inventory Analyst",
            "Demand Planner", "Supply Planner",
            "Transportation Manager", "Fleet Manager",
            "Import/Export Specialist", "Customs Broker",
        ]
        roles += supply.map { Role(title: $0, domain: .supply) }

        // MARK: - Government / Public Sector
        let government: [String] = [
            "Policy Analyst", "Policy Advisor",
            "Government Affairs Director", "Lobbyist",
            "City Planner", "Urban Planner",
            "Grant Writer", "Program Officer",
            "Intelligence Analyst", "Foreign Service Officer",
            "Park Ranger", "Conservation Scientist",
        ]
        roles += government.map { Role(title: $0, domain: .government) }

        // MARK: - Retail / Hospitality
        let retail: [String] = [
            "Store Manager", "Retail Manager", "District Manager",
            "Merchandiser", "Visual Merchandiser", "Buyer",
            "Hotel Manager", "Restaurant Manager", "Chef", "Executive Chef",
            "Bartender", "Sommelier",
            "Event Planner", "Event Manager", "Catering Manager",
            "Travel Agent", "Tourism Manager",
            "Customer Service Representative", "Customer Service Manager",
            "Call Center Manager",
        ]
        roles += retail.map { Role(title: $0, domain: .retail) }

        return roles
    }()

    /// SF Symbol icon name for a domain — shared across role typeahead UIs.
    static func icon(for domain: Domain) -> String {
        switch domain {
        case .tech: return "laptopcomputer"
        case .healthcare: return "heart.text.square"
        case .finance: return "dollarsign.circle"
        case .marketing: return "megaphone"
        case .sales: return "chart.line.uptrend.xyaxis"
        case .design: return "paintbrush"
        case .operations: return "gearshape.2"
        case .hr: return "person.2"
        case .legal: return "scale.3d"
        case .education: return "graduationcap"
        case .construction: return "hammer"
        case .executive: return "crown"
        case .data: return "chart.bar.xaxis"
        case .product: return "shippingbox"
        case .science: return "atom"
        case .media: return "play.rectangle"
        case .consulting: return "lightbulb"
        case .supply: return "shippingbox"
        case .government: return "building.columns"
        case .retail: return "bag"
        }
    }

    /// Domain → display color (RGB triple). Lives here so non-Discovery views
    /// can pick the same colors without dragging RoleTypeaheadField in.
    static func colorRGB(for domain: Domain) -> (Double, Double, Double) {
        switch domain {
        case .tech: return (0.39, 0.58, 0.93)        // landitBlue-ish
        case .healthcare: return (0.93, 0.40, 0.40)  // red
        case .finance: return (0.40, 0.85, 0.55)     // green
        case .marketing: return (0.70, 0.50, 0.95)   // purple
        case .sales: return (0.95, 0.60, 0.30)       // orange
        case .design: return (0.95, 0.40, 0.70)      // pink
        case .operations: return (0.95, 0.85, 0.40)  // yellow
        case .hr: return (0.40, 0.80, 0.70)          // teal
        case .legal: return (0.70, 0.70, 0.90)       // lavender
        case .education: return (0.90, 0.70, 0.30)   // gold
        case .construction: return (0.95, 0.60, 0.30)
        case .executive: return (0.95, 0.85, 0.40)
        case .data: return (0.39, 0.58, 0.93)
        case .product: return (0.70, 0.50, 0.95)
        case .science: return (0.30, 0.80, 0.90)     // cyan
        case .media: return (0.90, 0.50, 0.50)       // salmon
        case .consulting: return (0.39, 0.58, 0.93)
        case .supply: return (0.40, 0.85, 0.55)
        case .government: return (0.50, 0.60, 0.80)  // steel blue
        case .retail: return (0.95, 0.60, 0.30)
        }
    }

    /// Search roles by query — matches title prefix, substring, and domain name
    static func search(_ query: String, limit: Int = 8) -> [Role] {
        guard !query.isEmpty else { return [] }
        let q = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

        var scored: [(role: Role, score: Int)] = []
        for role in allRoles {
            let title = role.title.lowercased()
            let domain = role.domain.rawValue.lowercased()

            if title == q {
                scored.append((role, 100))
            } else if title.hasPrefix(q) {
                scored.append((role, 90))
            } else if title.contains(q) {
                scored.append((role, 60))
            } else if domain.hasPrefix(q) {
                // Searching by domain name (e.g. "health" shows healthcare roles)
                scored.append((role, 40))
            }
        }

        scored.sort { $0.score > $1.score }
        return Array(scored.prefix(limit).map(\.role))
    }
}
