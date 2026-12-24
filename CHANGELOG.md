# Changelog

## 1.2.1 - 2026-12-24

### Changed

- Charts, listens, social, and vault rows on the Mac can be opened with VoiceOver
  and the keyboard, not only with the pointer.
- VoiceOver skips decorative artwork and stays inside an open detail panel.
- The iOS Discover screen names its search button and reads each figure with its
  label.
- Reduce Motion also applies to the iOS introduction.
- Advanced macOS to version `1.2.1` build `15`.

### Fixed

- The dashboard names the artist of the current track when MusicBrainz does not
  answer. It said "Unknown artist".

### Removed

- Screens that could no longer be opened, and the client for the service used
  before ListenBrainz, whose address did not exist. Listens that old versions
  queued for that service still load and can be sent to ListenBrainz.

## 1.2.0 - 2026-12-24

### Added

- Pinning a saved obsession on ListenBrainz is now a separate choice. Saving
  stays on the Mac and no longer publishes the note.
- The queue shows listens that ListenBrainz refused, belong to another account,
  or could not be read, with actions to retry, send, or remove them.
- iOS stores the ListenBrainz token in the Keychain and has a privacy manifest.
- Installation and privacy guides, and a SHA-256 file for each download.

### Fixed

- Pausing and resuming a track keeps its listen count and original start time.
  Long tracks are no longer counted twice, and neither is a track that was
  playing when the app restarted.
- Deleting, loving, and pinning listens works again after ListenBrainz moved the
  recording identifier in its responses.
- Love, share, and save apply to the track on screen right after it changes.
- Queued listens stay with the account that heard them, and one failing listen
  no longer delays the others. Rate limits from ListenBrainz are respected.
- Damaged queue and vault files are kept as a copy instead of being overwritten.
- The scrobbling and submission switches apply immediately and are remembered.
- Clearing the queue or turning scrobbling off stops a submission in progress.
- Apple Music tracks longer than 16 minutes, sleep, and pauses in another player
  are measured correctly.
- Changing item, range, or account quickly no longer shows data from the
  previous one, and leaving a page is not reported as an error.
- Playing a paused track again from the start counts as a new listen, and jumping
  within a track does not. A track followed by a podcast or stream is no longer
  counted as if it had kept playing.
- Two running copies of the app no longer drop each other's queued listens.
- Charts use the correct dates, show one period, and label all-time totals.
- Social no longer crashes on duplicate artists, and playlists can be created
  from recommendations. They are private by default.
- All requests use the manual proxy, proxy passwords work, and an incomplete
  proxy sends nothing.
- iOS keeps working after a failed refresh, keeps the current token until a new
  one is verified, and skips listens that are already on ListenBrainz.
- Listens that iOS saved without their account can be sent or deleted.
- iOS widgets are readable in dark mode and refresh after account changes.
- An invalid ListenBrainz token pauses submissions until it is replaced.
- MusicBrainz requests are limited to one per second and retried after a 503.

### Changed

- Revised the translations in all 11 languages. Review by native speakers is
  welcome.
- Destructive actions ask for confirmation, and failed ones say so.
- Improved VoiceOver labels and support for Reduce Motion.
- Listens report the running app version to ListenBrainz.
- Test launches no longer use the real player, account, token, or queue.
- Pull requests also build the iOS app and the signed release app.
- Advanced macOS to version `1.2.0` build `14`.

### Security

- The macOS app is built with the hardened runtime and without the debugging
  entitlement that let other programs of the same user read its memory.
- The queue, session, and proxy password files are readable only by their owner.
- Imported vault entries accept only web links.
- iOS no longer writes usernames or track titles to the public system log.

## 1.1.7 - 2026-12-04

### Fixed

- Queued listens are retried as soon as the network comes back, the Mac wakes
  from sleep, or proxy settings change, instead of waiting out a retry backoff
  of up to two hours.
- Proxy changes now apply to ListenBrainz, MusicBrainz, and artwork requests
  without restarting the app.
- A track that finished playing while the queue was being submitted is no
  longer dropped from the queue.

### Changed

- Added a GitHub Actions workflow that runs the macOS test suite on every pull
  request and push to `main`.
- Advanced macOS to version `1.1.7` build `13`.

## 1.1.6 - 2026-09-16

### Fixed

- Corrected the published translations and App Shortcut phrases across all
  supported macOS languages, including terminology, placeholders, whitespace,
  and machine-translation artifacts.

### Changed

- Added automated localization coverage and a native-speaker QA handoff plan.
- Advanced macOS to version `1.1.6` build `12`.

## 1.1.5 - 2026-08-13

### Added

- Centralized artwork resolution with typed provider provenance, source URLs,
  entity-level fallback rules, and credential-free automatic providers.
- Artwork propagation across macOS and iOS listening, artist, chart, queue,
  profile, social, sharing, and vault surfaces.

### Fixed

- ListenBrainz charts now retry automatically when validation finishes after
  the Charts view has already appeared.
- Artwork fallback no longer crosses track, release, EP, and artist entity
  boundaries or displays credential-backed and legacy provider URLs
  automatically.

### Changed

- Advanced macOS to version `1.1.5` build `11`.

## 1.1.4 - 2026-08-12

### Added

- Resilient artwork retrieval with provider-aware fallback resolution across
  artist, track, album, and EP levels.
- Artwork propagation to the dashboard, listening history, track detail, and
  submission queue, with consistent image sizing and placeholders.

### Fixed

- Empty artwork URLs now correctly fall back to the next available artwork
  source instead of suppressing the image.
- All-time listening charts now show month and year labels so the selected
  range remains distinguishable across locales.

### Changed

- Stabilized macOS UI test startup and coverage for artwork-bearing listening
  surfaces.
- Advanced macOS to version `1.1.4` build `10`.

## 1.1.3 - 2026-08-11

### Added

- Complete multilingual localization across macOS, iOS, widgets, services,
  App Shortcuts, and system permission prompts.
- Runtime language selection with a system-language option, shared persistence,
  BCP-47 locale resolution, and plural-aware catalogs for all supported locales.

### Changed

- Language changes apply atomically on the next app launch so every surface
  uses the same locale.
- Expanded localization coverage to English, German, Spanish, French, Italian,
  Japanese, Polish, Portuguese, Russian, Swedish, Turkish, and Simplified Chinese.
- Advanced macOS to version `1.1.3` build `9`.

## 1.1.2 - 2026-08-08

### Added

- Localized app content and shortcuts across the supported languages.
- Richer listening insights, artist detail, activity charts, and social views.
- Recognition and scrobble mock documentation plus expanded behavioral tests.

### Fixed

- Improved current-track metadata normalization and MusicBrainz matching so the
  song playing in supported players is displayed and scrobbled more reliably.

### Changed

- Advanced macOS to version `1.1.2` build `8`.

## 1.1.1 - 2026-07-15

### Added

- Startup detection for tracks already playing in Spotify, Apple Music, or
  iTunes, including their current playback position without launching players
  that are closed.
- macOS and iOS smoke UI-test targets for primary navigation, submission queue,
  listens, and Add Listen reachability.
- macOS menu commands and keyboard shortcuts for the submission queue, listens,
  refresh, and diagnostics.
- Documented ListenBrainz listen deletion in the user guide and integration
  notes, including the `recording_msid` requirement and ListenBrainz's
  asynchronous cleanup behavior.

### Changed

- Simplified macOS navigation to a single grouped sidebar and replaced the
  duplicate bottom tab bar with a global account/submission/monitor status strip.
- Reworked the empty Dashboard into an actionable connection, monitoring, and
  queue state.
- Improved primary accessibility labels, iOS form keyboard focus, cross-platform
  Listen terminology, and compact iPhone title scaling.
- Verified the refreshed UI at compact macOS, iPhone 17 Pro, iPhone SE, and iPad
  regular widths.
- Corrected the macOS generated `Info.plist` so Apple Events permission and
  native application metadata are no longer contaminated by the iOS widget.
- Advanced macOS to version `1.1.1` build `7` and the unreleased iOS `1.0.0`
  line to build `2`.

## 1.1.0 - 2026-06-13

### Added

- First iOS target with ListenBrainz connection, recent listens, current pin,
  manual scrobble submission, Music library play-count delta scanning, and a
  persistent retry queue for failed mobile submissions.
- Shared mobile core services and tests for ListenBrainz connection, manual
  submission, Music library differ behavior, scan-engine retry behavior, and
  pending queue persistence.
- Official ListenBrainz/MetaBrainz app icon, in-app image assets, and macOS
  menu bar icon parity generated from documented source assets.
- Physical-device validation script for building, installing, launching, and
  tracing the iOS app once Apple Developer provisioning is available.
- iOS source integration, cross-platform UI/UX, and repository release plans.
- Source-aware ListenBrainz submission metadata for future iOS imports,
  including `music_service`, `origin_url`, `spotify_id`, `duration_played`, and
  `original_submission_client`.
- Apple Music and YouTube Music source-metadata fixtures alongside Spotify so
  the iOS import contract is covered before provider UI work begins.
- iOS App Shortcuts for opening ListenScrobbler destinations, opening the manual
  scrobble form with optional draft metadata, and refreshing ListenBrainz
  through the app route.
- iOS direct manual scrobble App Intent for Shortcuts, including title, artist,
  album, duration, listened-at, and ListenScrobbler source metadata.
- iOS repeat recent listen App Intent for Shortcuts, reusing the latest
  ListenBrainz listen with an explicit duration fallback and source metadata.
- iOS WidgetKit extension with status, recent listen, and discovery widgets
  backed by the mobile ListenBrainz snapshot.
- iOS widget refresh App Intent for Shortcuts.
- Shared iOS intent routing so system actions can drive tab selection and
  manual-scrobble presentation without duplicating view logic.
- iOS beta diagnostics export from Account with app/build version, device/OS
  context, ListenBrainz state, Music library scan summary, pending retries, last
  error, and source metadata for queued items.
- iOS ListenBrainz stats on Home with week/month/year/all-time ranges, top
  artists, top releases, top tracks, total listens, and independent stats
  refresh state.
- iOS Discover recommendations backed by the shared ListenBrainz
  recommendation client, with independent loading status and refresh controls.
- iOS Discover social feed backed by ListenBrainz followers, following, similar
  users, and neighbor recent listens.

### Changed

- Bumped macOS to version `1.1.0` build `6`.
- Set the first iOS release target to version `1.0.0` build `1`.
- Documented the physical-device validation path and remaining beta gates.

### Verified

- `xcodebuild test -project ListenScrobbler.xcodeproj -scheme ListenScrobbler -destination 'platform=macOS'`
- `xcodebuild build -project ListenScrobbler.xcodeproj -scheme ListenScrobbleriOS -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.5' CODE_SIGNING_ALLOWED=NO`
- `xcodebuild build -project ListenScrobbler.xcodeproj -scheme ListenScrobbleriOS -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.5' -derivedDataPath tmp/ios-simulator-verify CODE_SIGNING_ALLOWED=NO`
- `xcodebuild build -project ListenScrobbler.xcodeproj -scheme ListenScrobbleriOS -destination 'platform=iOS,id=<device-udid>' -derivedDataPath tmp/ios-device-derived CODE_SIGN_STYLE=Automatic -allowProvisioningUpdates`
- `xcrun devicectl device install app --device <device-id> tmp/ios-device-derived/Build/Products/Debug-iphoneos/ListenScrobbler.app`
- `xcrun devicectl device process launch --device <device-id> --terminate-existing org.listenscrobbler.app.ios`
- `bash -n tools/ios_device_validation.sh`
- `git diff --check`

## 1.0.0 - 2026-06-12

Official 1.0.0 milestone release.

### Added

- ListenBrainz love/unlove, pin/unpin, and share actions on recent listen rows in the Listens section.
- Matching listen actions on chart recent-activity rows where the same interaction model is useful.
- ListenBrainz feedback support for arbitrary listens, using MBIDs when available and recent-listen MSID lookup as a fallback.
- `docs/ENGINEERING_PRACTICES.md` as the repository protocol for focused files, feature folders, verification, and future refactors.

### Changed

- Restructured the SwiftUI app into feature folders so `ContentView` is the app shell instead of the main implementation container.
- Split dashboard, queue, listens, charts, social, vault, profile, account, and reusable component views into dedicated files.
- Regenerated the Xcode project from `project.yml` after the source layout and version changes.
- Updated public documentation to describe the 1.0.0 product baseline and post-1.0 priorities.

### Verified

- `xcodebuild -scheme ListenScrobbler -project ListenScrobbler.xcodeproj -configuration Debug build`
- `xcodebuild -scheme ListenScrobbler -project ListenScrobbler.xcodeproj -configuration Debug test`

## 0.1.3 - 2026-06-12

### Added

- ListenBrainz love/unlove controls for the current track, using the official recording feedback endpoint.
- `playing_now` submissions now request a `recording_msid` so feedback can work even when MusicBrainz has not resolved a recording MBID yet.

### Fixed

- Reused the existing ListenBrainz recent-listen MSID fallback for feedback, matching the pin flow for tracks without MBIDs.

## 0.1.2 - 2026-06-10

### Added

- ListenBrainz pin controls for local obsessions, including visual pinned state and mixed local/remote pin history.
- Artist context in the now-playing dashboard, with ListenBrainz popularity, MusicBrainz metadata, tags, links, and artwork fallbacks.
- Test readability guidelines for future behavioral coverage.

### Fixed

- Replaced the current ListenBrainz pin before posting a new one, matching ListenBrainz's single-active-pin model.
- Pinned tracks without MusicBrainz recording MBIDs by falling back to recent ListenBrainz recording MSIDs.
- Deleted ListenBrainz pin history entries by row ID.
- Resolved MusicBrainz recordings when album-specific searches miss, and found compilation artwork when releases are not credited to the track artist.
- Preferred the recording artist identity over ambiguous textual artist search results, preventing ListenBrainz enrichment from showing the wrong artist context.
- Loaded enrichment requests in parallel so dashboard metadata and artwork appear sooner.

## 0.1.1 - 2026-05-29

### Added

- ListenBrainz enrichment for the now-playing dashboard and track detail views, including user listen counts, public popularity, top artist recordings, and similar artists.
- Cover Art Archive artwork fallback for MusicBrainz-resolved releases.

### Fixed

- Preserved album context when opening track details so MusicBrainz resolves the intended recording instead of a similarly named entry.
- Loaded ListenBrainz recent listens and account identity from a valid ListenBrainz token without requiring legacy compatibility authentication.
- Resolved ListenBrainz recommendations to readable track and artist names instead of raw recording MBIDs.
- Improved Apple Music and Spotify artwork propagation into ListenScrobbler views.

## 0.1.0 - 2026-05-27

First public development release of ListenScrobbler.

### Added

- Native macOS SwiftUI app shell with menu bar controls, settings, diagnostics, launch-at-login, and proxy configuration.
- ListenBrainz account setup, token validation, now-playing submission, and completed listen submission.
- Offline queueing with retry state across submission backends.
- ListenBrainz archive surfaces for recent listens, top artists, top releases, top recordings, listening activity, and social discovery experiments.
- MusicBrainz metadata lookup for recordings, artists, releases, MBIDs, tags, and related links.
- Local-first shared music and obsession vaults with portable import/export.
- App icon and menu bar artwork refresh.
- Deterministic tests for core submission, queue, ListenBrainz, MusicBrainz, and vault behavior.

### Changed

- Removed product-facing legacy service naming in favor of ListenBrainz, MusicBrainz, listens, people, and compatibility-provider terminology.
- Replaced Keychain-based ListenBrainz token storage with app-owned local token storage to avoid repeated macOS permission prompts during development builds.
- Regenerated the Xcode project from `project.yml`.

### Known Gaps

- Some orchestration still uses migration-era names such as `ScrobbleService`.
- Compatibility-provider adapter code remains transitional and should continue shrinking behind provider-neutral domain models.
- Social and profile surfaces need further ListenBrainz and MusicBrainz hardening before a stable release.
