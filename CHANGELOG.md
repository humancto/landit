# Changelog

All notable user-facing changes to Landit are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Each release section is bundled into the app's What's New sheet and embedded in
the Sparkle appcast, so keep entries short, plain-text, single-line bullets.

## [Unreleased]

## [2.4.1] - 2026-12-28

### Fixed

- Find jobs remembers your company boards. Choose separately whether to include them in scheduled searches.
- The starter list now uses current job boards, including Plaid on Ashby. If Indeed declines a search, you can open it in your browser and keep earlier results.
- Context graph fits the window, separates labels and handles duplicate roles. Click a node to see its full name.

## [2.4.0] - 2026-12-28

### Added

- Today shows your next interview, follow-ups and new jobs. Press Command-K to find any section.
- Save a search or look for remote roles on Himalayas without an API key. JobSpy is optional.
- Add jobs by hand, edit notes and reminders, and move applications between stages in My jobs and Pipeline.
- Choose an installed model such as Gemma in Ollama for text practice, job scoring and writing. Voice and video interviews still require Gemini.
- Enter offers by hand and compare salary, equity and bonuses.

### Privacy

- Automatic update checks, background searches and AI scoring require your permission. Review previously enabled settings after updating.
- Contact cards use initials. Salary data refreshes when you ask for it.
- Himalayas listings stay out of AI scoring, cover letters and bulk exports. Follow-ups for those listings use local templates.

### Fixed

- Skipping notifications during setup takes you to the first practice interview.
- Routine cleanup preserves active applications, manually added jobs and jobs with notes.

## [2.3.4] - 2026-12-27

### Privacy

- Landit for Mac no longer includes a usage analytics SDK or sends usage events.
- Landit stores saved API keys in the macOS Keychain. Settings shows which providers are configured without displaying saved keys.
- Live interviews keep your API key out of the connection URL. Provider errors no longer display raw responses.

### Added

- Try a three-question practice interview during setup or explore Landit with sample data that you can remove in Cleanup.
- Review your job search each week on the Dashboard and set a Sunday reminder.
- Share offer comparisons with company names hidden. Save or share interview scorecards with the option to hide your role.
- View recent crash reports and copy a redacted report in Settings > Diagnostics.
- Choose a local model in Ollama or LM Studio for supported AI tasks. Setup explains how to install a model or choose a cloud provider.
- Landit keeps seven daily database backups on your Mac. You can also create or restore a backup in Settings.
- Landit checks the database when it starts and saves a backup before changing the database format.

### Changed

- Empty sections suggest a next step.

### Fixed

- Follow-up and ghost alerts now open the Follow-ups section.
- The practice streak counts completed practice sessions.

## [2.3.3] - 2026-08-14

### Added

- What's New sheet that shows these release notes once after Landit updates.
- Settings now explains why Landit stores provider credentials in the macOS Keychain and when macOS will ask for access.
- Offers can be saved on their own, without linking them to a tracked application.
- Offer details (salary, equity, bonus, PTO, vesting, remote policy) are extracted locally when AI is unavailable.
- Completed interview sessions now feed your on-device personal benchmarks.
- Supervised application assistance keeps you in control of every submission step.

### Changed

- Downloads and updates now come from humancto.com instead of GitHub releases.
- Salary Insights uses a rolling BLS data window and shows the year the data actually covers.
- JSON import validates the whole bundle before writing, so a bad file can no longer partially change your data.
- Document and resume replacement is staged and rolls back cleanly on failure.
- The Community sidebar entry is now called Insights.
- JobSpy is fully optional: Landit no longer installs Python packages on your behalf and reports JobSpy problems clearly.

### Fixed

- Manually created and imported offers no longer fail to save.
- Malformed equity vesting periods no longer crash the compensation comparison.
- Discovery retries can no longer overwrite applications you have already edited.
- Stopping and restarting background work no longer shows stale results or overlaps scheduled runs.
- Deleting a recording no longer removes audio or video files that another session still uses.

### Removed

- All analytics and telemetry. Landit collects no usage data.
- Unused cloud proxy and sidecar components.

## [2.3.2] - 2026-08-13

### Fixed

- The installer disk image is now signed before notarization, so Gatekeeper accepts the download.

## [2.3.1] - 2026-08-13

### Added

- Signed, notarized distribution with automatic updates through Sparkle.

### Fixed

- Moving data out of the old sandboxed location never overwrites a database that already contains your records.
- Camera, recording, and live interview sessions recover more reliably from device and permission errors.

## [2.3.0] - 2026-04-15

### Added

- Offers: import offer letter PDFs and let AI extract base, equity, bonus, PTO, and remote policy.
- Offers: Ask AI to Pick when you have two or more offers.

### Changed

- Sidebar navigation is consolidated into grouped sections with new icons and a cleaner Settings entry.
- Studio merges the library, sessions, and analytics into one tabbed view.
- Discovery copy now explains that discovery pulls jobs and scoring runs separately.

### Fixed

- Scoring unscored jobs now keeps running when you navigate away.
- Recording Studio asks for camera permission up front, so the preview no longer stays black.

[2.3.3]: https://github.com/humancto/land-it/compare/v2.3.0...v2.3.3
[2.3.2]: https://github.com/humancto/land-it/compare/v2.3.0...v2.3.2
[2.3.1]: https://github.com/humancto/land-it/compare/v2.3.0...v2.3.1
[2.3.0]: https://github.com/humancto/land-it/releases/tag/v2.3.0
