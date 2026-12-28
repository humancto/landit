<p align="center">
  <a href="https://humancto.com/landit/"><img src="screenshots/landit-for-mac.png" width="100%" alt="Landit for Mac — Your job search, organized. A job application with notes and a follow-up reminder."></a>
</p>

<p align="center">
  <a href="https://humancto.com/downloads/landit/latest/Landit.dmg"><img src="screenshots/download-for-mac.png" width="276" alt="Download Landit for Mac (.dmg)"></a>
</p>

<p align="center">
  <a href="https://humancto.com/landit/">App tour</a> ·
  <a href="https://github.com/humancto/landit/releases/latest">Latest release</a> ·
  <a href="#install-landit">Install</a> ·
  <a href="#build-from-source">Build</a>
</p>

<p align="center">
  <a href="#install-landit"><img src="screenshots/macos.png" width="108" alt="macOS 14 or later"></a>
  <a href="#install-landit"><img src="screenshots/universal.png" width="162" alt="Apple silicon and Intel"></a>
  <a href="#privacy-and-ai"><img src="screenshots/privacy.png" width="121" alt="No telemetry"></a>
  <a href="LICENSE"><img src="screenshots/license.png" width="109" alt="MIT license"></a>
</p>

## Landit for Mac

Landit is a free, open-source job tracker for macOS. Save a role, keep the job description next to your notes, and set a reminder to follow up. When you get an interview, practice for that role without leaving the app. No account required.

| Find jobs | Plan your day |
| :--- | :--- |
| [![Remote software engineering search](screenshots/search.webp)](screenshots/search.webp) | [![Today with an upcoming interview](screenshots/today.webp)](screenshots/today.webp) |
| Search [Himalayas](https://himalayas.app/) and company boards without an API key. | See interviews and follow-ups due next. |
| **Track applications** | **Practice interviews** |
| [![Application board from shortlist to offer](screenshots/pipeline.webp)](screenshots/pipeline.webp) | [![Mock interview practice](screenshots/practice.webp)](screenshots/practice.webp) |
| Move jobs through your pipeline and [keep notes on each role](screenshots/jobs.webp). | Rehearse answers for a specific job in a mock interview. |
| **Compare offers** | **Use a local model** |
| [![Two compensation packages side by side](screenshots/compare.webp)](screenshots/compare.webp) | [![Selecting an installed model for local AI](screenshots/ai.webp)](screenshots/ai.webp) |
| Compare salary, bonus and equity side by side. | Use an installed model like Gemma with Ollama or LM Studio. |

## Install Landit

[Download the latest Mac installer](https://humancto.com/downloads/landit/latest/Landit.dmg), open the disk image and drag **Landit** into **Applications**. The app is signed with Developer ID and notarized by Apple. It runs on Apple silicon and Intel Macs with macOS 14 or later.

Prefer Homebrew?

~~~sh
brew install --cask humancto/tap/landit
~~~

[Release notes and SHA-256 checksum](https://github.com/humancto/landit/releases/latest) · [Changelog](CHANGELOG.md)

## Privacy and AI

- Applications, notes and recordings stay on your Mac. Landit collects no usage analytics.
- Job searches contact the boards you select. [Himalayas](https://himalayas.app/terms) provides remote listings. JobSpy is optional and requires a separate Python installation. Salary lookups and update checks also use the internet.
- You can track applications without AI. For text practice and writing, select a local model in Ollama or LM Studio.
- Cloud AI sends relevant inputs to your chosen provider and may cost extra. Live voice and video interviews require your own Gemini key. Credentials are stored in macOS Keychain.

## Build from source

Landit uses SwiftUI and SQLite. The 2.4.1 release was built with Xcode 26.6. From the repository root on a Mac, run

~~~sh
cd Landit
swift build -c release --disable-automatic-resolution
swift test --disable-automatic-resolution --disable-xctest --enable-swift-testing --no-parallel
~~~

Swift Package Manager fetches pinned dependencies on the first build. Use a separate macOS test account to keep your own job search and credentials separate. These commands build and test the executable. Packaging, signing and notarization happen separately.

[MIT license](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.md)

## About me

I’m [Archy Rapaka](https://humancto.com/), the developer behind Landit. I build Mac apps and developer tools. Landit brings the job listing, your notes and the next step together on your Mac.

[More projects](https://humancto.com/projects/) · [GitHub](https://github.com/humancto) · [LinkedIn](https://www.linkedin.com/in/archithr/) · [Landit support](mailto:support@humancto.com?subject=Landit%20support)

[#macOS](https://github.com/topics/macos) [#SwiftUI](https://github.com/topics/swiftui) [#JobSearch](https://github.com/topics/job-search) [#InterviewPrep](https://github.com/topics/interview-preparation) [#LocalFirst](https://github.com/topics/local-first) [#Ollama](https://github.com/topics/ollama)
