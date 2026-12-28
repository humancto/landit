import Foundation

/// Release notes for the version this binary ships as, compiled into the app.
///
/// `markdown` must be a verbatim copy of the newest release section of the
/// repository's `CHANGELOG.md`. `BundledReleaseNotesTests` fails when the two
/// drift, and `scripts/build-dmg.sh` refuses to package a version whose notes
/// are not bundled here. This is a string constant (not a resource) because SPM
/// resource bundles are not reliably available in the packaged app.
enum BundledReleaseNotes {
    static let markdown = """
    ## [2.4.1] - 2026-12-28

    ### Fixed

    - Find jobs remembers your company boards. Choose separately whether to include them in scheduled searches.
    - The starter list now uses current job boards, including Plaid on Ashby. If Indeed declines a search, you can open it in your browser and keep earlier results.
    - Context graph fits the window, separates labels and handles duplicate roles. Click a node to see its full name.
    """

    /// The parsed bundled entry, or nil if the constant is malformed.
    static let current: ReleaseNotes? = ReleaseNotes.parseAll(changelog: markdown).first
}
