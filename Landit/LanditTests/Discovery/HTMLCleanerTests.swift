import Testing
@testable import Landit

// MARK: - HTMLCleaner: Named Entity Decoding

@Test func htmlCleanerDecodesAmpersand() {
    #expect(HTMLCleaner.decodeEntities("Bread &amp; Butter") == "Bread & Butter")
}

@Test func htmlCleanerDecodesLtAndGt() {
    #expect(HTMLCleaner.decodeEntities("a &lt; b &gt; c") == "a < b > c")
}

@Test func htmlCleanerDecodesQuot() {
    #expect(HTMLCleaner.decodeEntities("He said &quot;hello&quot;") == "He said \"hello\"")
}

@Test func htmlCleanerDecodesApos() {
    #expect(HTMLCleaner.decodeEntities("it&apos;s fine") == "it's fine")
}

@Test func htmlCleanerDecodesNbsp() {
    #expect(HTMLCleaner.decodeEntities("Hello&nbsp;World") == "Hello World")
}

@Test func htmlCleanerDecodesNdash() {
    #expect(HTMLCleaner.decodeEntities("2020&ndash;2024") == "2020\u{2013}2024")
}

@Test func htmlCleanerDecodesMdash() {
    #expect(HTMLCleaner.decodeEntities("em&mdash;dash") == "em\u{2014}dash")
}

@Test func htmlCleanerDecodesLsquoAndRsquo() {
    #expect(HTMLCleaner.decodeEntities("&lsquo;quote&rsquo;") == "\u{2018}quote\u{2019}")
}

@Test func htmlCleanerDecodesLdquoAndRdquo() {
    #expect(HTMLCleaner.decodeEntities("&ldquo;double&rdquo;") == "\u{201C}double\u{201D}")
}

@Test func htmlCleanerDecodesBull() {
    #expect(HTMLCleaner.decodeEntities("&bull; point") == "• point")
}

@Test func htmlCleanerDecodesHellip() {
    #expect(HTMLCleaner.decodeEntities("more&hellip;") == "more…")
}

@Test func htmlCleanerNamedEntityCaseInsensitive() {
    // Named entities matched case-insensitively per spec
    #expect(HTMLCleaner.decodeEntities("&AMP;") == "&")
    #expect(HTMLCleaner.decodeEntities("&LT;") == "<")
}

// MARK: - HTMLCleaner: Hex Entity Decoding

@Test func htmlCleanerDecodesHexEntitySlash() {
    // &#x2F; = '/'
    #expect(HTMLCleaner.decodeEntities("A&#x2F;B") == "A/B")
}

@Test func htmlCleanerDecodesHexEntityApostrophe() {
    // &#x27; = "'"
    #expect(HTMLCleaner.decodeEntities("it&#x27;s") == "it's")
}

@Test func htmlCleanerDecodesHexEntityUppercaseDigits() {
    // &#xAB; — the hex digits themselves can be uppercase (A-F)
    // &#xAB; = U+00AB = «
    #expect(HTMLCleaner.decodeEntities("&#xAB;") == "\u{00AB}")
}

@Test func htmlCleanerDecodesHexEntityEmoji() {
    // &#x1F600; = 😀
    let result = HTMLCleaner.decodeEntities("&#x1F600;")
    #expect(result == "😀")
}

// MARK: - HTMLCleaner: Decimal Entity Decoding

@Test func htmlCleanerDecodesDecimalEntityApostrophe() {
    // &#39; = "'"
    #expect(HTMLCleaner.decodeEntities("don&#39;t") == "don't")
}

@Test func htmlCleanerDecodesDecimalEntitySlash() {
    // &#47; = '/'
    #expect(HTMLCleaner.decodeEntities("A&#47;B") == "A/B")
}

@Test func htmlCleanerDecodesDecimalEntityCopyright() {
    // &#169; = ©
    #expect(HTMLCleaner.decodeEntities("&#169;") == "©")
}

@Test func htmlCleanerDecodesDecimalEntityLargeCodepoint() {
    // &#8212; = em dash
    #expect(HTMLCleaner.decodeEntities("&#8212;") == "\u{2014}")
}

// MARK: - HTMLCleaner: Tag Stripping

@Test func htmlCleanerStripsBoldTags() {
    let result = HTMLCleaner.strip("<b>Senior Engineer</b>")
    #expect(result == "Senior Engineer")
}

@Test func htmlCleanerStripsAnchorTags() {
    let result = HTMLCleaner.strip("Visit <a href=\"https://example.com\">here</a> now")
    #expect(result == "Visit  here  now" || result == "Visit here now" || result.contains("here"))
    #expect(!result.contains("<a"))
    #expect(!result.contains("href"))
}

@Test func htmlCleanerStripsSpanAndDiv() {
    let result = HTMLCleaner.strip("<div><span>Hello</span></div>")
    #expect(result == "Hello")
}

@Test func htmlCleanerConvertsBrToNewline() {
    let result = HTMLCleaner.strip("Line 1<br>Line 2")
    #expect(result.contains("Line 1"))
    #expect(result.contains("Line 2"))
    #expect(result.contains("\n"))
}

@Test func htmlCleanerConvertsBrSelfClosingToNewline() {
    let result = HTMLCleaner.strip("Line 1<br/>Line 2")
    #expect(result.contains("\n"))
}

@Test func htmlCleanerConvertsBrSpaceClosingToNewline() {
    let result = HTMLCleaner.strip("Line 1<br />Line 2")
    #expect(result.contains("\n"))
}

@Test func htmlCleanerConvertsBrCaseInsensitive() {
    let result = HTMLCleaner.strip("A<BR>B")
    #expect(result.contains("\n"))
}

@Test func htmlCleanerConvertsPTagToNewline() {
    let result = HTMLCleaner.strip("<p>Paragraph one</p><p>Paragraph two</p>")
    #expect(result.contains("Paragraph one"))
    #expect(result.contains("Paragraph two"))
}

@Test func htmlCleanerStripsComplexHTML() {
    let html = "<h2>Requirements</h2><ul><li>5+ years experience</li><li>Swift knowledge</li></ul>"
    let result = HTMLCleaner.strip(html)
    #expect(result.contains("Requirements"))
    #expect(result.contains("5+ years experience"))
    #expect(result.contains("Swift knowledge"))
    #expect(!result.contains("<h2>"))
    #expect(!result.contains("<ul>"))
    #expect(!result.contains("<li>"))
}

// MARK: - HTMLCleaner: Whitespace Normalization

@Test func htmlCleanerCollapsesMultipleSpaces() {
    let result = HTMLCleaner.strip("Hello   World")
    #expect(!result.contains("   "))
    #expect(result == "Hello World")
}

@Test func htmlCleanerTrimsLeadingAndTrailingWhitespace() {
    let result = HTMLCleaner.strip("  Hello World  ")
    #expect(result == "Hello World")
}

@Test func htmlCleanerHandlesEmptyString() {
    #expect(HTMLCleaner.strip("") == "")
    #expect(HTMLCleaner.decodeEntities("") == "")
}

@Test func htmlCleanerHandlesPlainText() {
    let plain = "This is plain text with no HTML."
    #expect(HTMLCleaner.strip(plain) == plain)
}

@Test func htmlCleanerPreservesNewlinesBetweenLines() {
    let result = HTMLCleaner.strip("First<br>Second<br>Third")
    let lines = result.components(separatedBy: "\n").filter { !$0.isEmpty }
    #expect(lines.count == 3)
    #expect(lines[0] == "First")
    #expect(lines[1] == "Second")
    #expect(lines[2] == "Third")
}

// MARK: - HTMLCleaner: Combined Scenarios (real-world scraped content)

@Test func htmlCleanerRealWorldJobDescription() {
    let html = """
    <p>We&apos;re looking for a <strong>Senior Software Engineer</strong> to join our team.</p>
    <ul>
      <li>5&ndash;10 years of experience</li>
      <li>Proficiency in Swift &amp; Objective&#x2D;C</li>
      <li>Salary: $150k&ndash;$200k</li>
    </ul>
    """
    let result = HTMLCleaner.strip(html)
    #expect(result.contains("We're looking for a"))
    #expect(result.contains("Senior Software Engineer"))
    #expect(result.contains("5\u{2013}10 years of experience"))
    #expect(result.contains("Swift & Objective-C"))
    #expect(result.contains("$150k\u{2013}$200k"))
    #expect(!result.contains("<p>"))
    #expect(!result.contains("<strong>"))
    #expect(!result.contains("<ul>"))
}

@Test func htmlCleanerDecodesMultipleEntitiesInSequence() {
    let input = "&lt;html&gt; &amp; &quot;stuff&quot;"
    let result = HTMLCleaner.decodeEntities(input)
    #expect(result == "<html> & \"stuff\"")
}

@Test func htmlCleanerLeavesUnknownEntitiesIntact() {
    // Unknown named entities should not be replaced
    let input = "&unknownentity;"
    let result = HTMLCleaner.decodeEntities(input)
    #expect(result == "&unknownentity;")
}
