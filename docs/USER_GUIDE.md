# ListenScrobbler User Guide

ListenScrobbler submits listens to ListenBrainz and enriches them with
MusicBrainz-aware context. It uses a ListenBrainz user token; it never needs your
MusicBrainz password.

## Install On macOS

ListenScrobbler needs macOS 13 or newer and runs on Apple silicon and Intel.

### Download And Check

1. Open the [latest release](https://github.com/kubrick06010/ListenScrobbler/releases/latest)
   and download `ListenScrobbler-<version>-macOS.zip`.
2. Optionally, check that the download is complete and unchanged. Download the
   `.sha256` file next to it, open Terminal, and run:

   ```bash
   cd ~/Downloads
   shasum -a 256 -c ListenScrobbler-*-macOS.zip.sha256
   ```

   It must say `OK`. If it says `FAILED`, delete the file and download it again.
   Safari may unzip the download and move the `.zip` to the Trash; put it back in
   Downloads for this check. Version 1.1.7 and earlier have no `.sha256` file.
3. Open the `.zip` and move ListenScrobbler to your Applications folder.

Download the app only from this project's GitHub releases.

### Open It The First Time

The release notes say whether a version is notarized by Apple. If it is, open it
as usual.

If it is not, Apple has not checked the app, and macOS blocks it the first time.
Continue only if you trust this project and downloaded the app from the page
above. You can also [build it yourself](../README.md#build-and-test).

On macOS 15 or newer:

1. Try to open ListenScrobbler, then close the warning.
2. Open System Settings > Privacy & Security and scroll down to Security.
3. Click Open Anyway. The button is there for about an hour after you tried to
   open the app.
4. Confirm, and enter your login password if macOS asks for it.

On macOS 13 or 14:

1. In the Finder, Control-click ListenScrobbler and choose Open.
2. Click Open in the warning.

The steps for macOS 15 also work there. macOS remembers your choice for this
copy of the app. Apple explains these steps in
[Safely open apps on your Mac](https://support.apple.com/102445).

You never need to turn off Gatekeeper or any other macOS protection for this. If
macOS says the app is damaged, delete it and download it again.

### Permissions

macOS asks whether ListenScrobbler may control Music and Spotify, once for each
player. The app uses this only to read the current track and playback position.
You can change it in System Settings > Privacy & Security > Automation.

If you turn on Launch at login, ListenScrobbler appears in System Settings >
General > Login Items.

## Update On macOS

The app does not update itself.

1. Quit ListenScrobbler.
2. Download the new version as above and replace the app in Applications.
3. Open it. If the version is not notarized, macOS blocks it again the first
   time, and it may ask again for permission to control Music and Spotify.

Your account, queue, and vaults are kept.

## Uninstall From macOS

1. If listens are waiting in the queue, let them be submitted first.
2. Export the vaults you want to keep.
3. Turn off Settings > General > Launch at login, then quit ListenScrobbler.
4. Move ListenScrobbler from Applications to the Trash.
5. In the Finder, choose Go > Go to Folder and move these folders to the Trash,
   if they exist:

   - `~/Library/Application Support/ListenScrobbler` (token, proxy password,
     queue, vaults)
   - `~/Library/Application Support/OpenScrobbler` (data of the app's older
     version)
   - `~/Library/Caches/org.listenscrobbler.app`
   - `~/Library/HTTPStorages/org.listenscrobbler.app`
   - `~/Library/WebKit/org.listenscrobbler.app`

6. To delete the preferences, run this in Terminal:

   ```bash
   defaults delete org.listenscrobbler.app
   defaults delete group.org.listenscrobbler.app
   ```

   A message that a domain does not exist means there was nothing to delete.

Listens already on ListenBrainz are not affected. For what the app stores and
sends, see [Privacy](PRIVACY.md).

## Choose the App Language

ListenScrobbler can follow the device language or use a language selected
inside the app. On macOS, open Settings > General > Language. On iOS, open the
Account tab and use the Language section.

The language list is generated from the translations included in the installed
version. The selected language is applied throughout ListenScrobbler the next
time the app opens. On macOS, the app offers to restart immediately. Siri,
permission prompts, and other operating-system-owned text continue to follow
the device language.

## Connect ListenBrainz

1. Create or sign in to a MusicBrainz account.
2. Open your ListenBrainz profile at <https://listenbrainz.org/profile/>.
3. Copy your user token.
4. In ListenScrobbler, open Settings > ListenBrainz.
5. Paste the token into User token.
6. Keep Enable ListenBrainz turned on.
7. Choose Save & Validate.

When validation succeeds, Settings shows the connected ListenBrainz username.

## Choose Submission Behavior

In Settings > ListenBrainz:

- Send now playing announces the current track to ListenBrainz.
- Submit completed listens scrobbles completed plays.

You can turn either option off while keeping the account connected. To stop all
submissions, turn off Settings > General > Enable listening submissions. The app
remembers this choice after a restart.

## Detect Playback At Launch

On macOS, ListenScrobbler checks Spotify, Apple Music, and iTunes when it opens.
If one of those apps is already running and playing a track, ListenScrobbler
detects it immediately and continues the listening counter from the player's
current position. It does not open or query players that are closed.

macOS may ask for Automation permission the first time ListenScrobbler reads a
supported player. If detection is unavailable, review ListenScrobbler under
System Settings > Privacy & Security > Automation.

## Verify Setup

After connecting:

1. Submit one manual listen, or play a track with the desktop app running.
2. Refresh ListenBrainz in the app.
3. Check your ListenBrainz profile for the submitted listen.

On iOS, the first Music library scan creates a baseline and does not submit old
history. Later scans submit new plays detected from local play-count changes.

## Delete ListenBrainz Listens

ListenScrobbler can delete ListenBrainz listens that include both a listen time
and a ListenBrainz `recording_msid`.

- On macOS, use the delete action from recent listens or recent activity rows.
- On iOS, swipe a recent listen and choose Delete.

ListenBrainz schedules listen deletions for cleanup, so the row disappears from
ListenScrobbler after the request succeeds, but ListenBrainz counts and history
may take time to update server-side.

## Import Older Listening History

Use ListenBrainz's Add Data page for supported web imports and historical data:

<https://listenbrainz.org/add-data/>

ListenScrobbler does not require the old music-services settings page to submit
manual, now-playing, completed, or local Music library listens.

## Troubleshooting

- If macOS does not open the app, see
  [Open It The First Time](#open-it-the-first-time).
- If token validation fails, copy the token again from the ListenBrainz profile
  page and make sure there are no spaces before or after it.
- If listens do not appear, confirm Submit completed listens is enabled.
- If now-playing updates do not appear, confirm Send now playing is enabled.
- If a delete action is unavailable, refresh recent listens. The listen must
  include a timestamp and `recording_msid` before ListenBrainz can delete it.
- If iOS Music library scans do not submit anything on the first run, that is
  expected: the first scan is a baseline.

Report bugs at <https://github.com/kubrick06010/ListenScrobbler/issues>.
