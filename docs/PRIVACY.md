# Privacy

ListenScrobbler has no server of its own, no analytics, no crash reporting, and
no advertising. Your listening data goes to the ListenBrainz account you connect.
To show artwork and artist information, the app also asks a few public music
databases about the music you play or open.

This page describes what the code does. If you find a difference, please
[open an issue](https://github.com/kubrick06010/ListenScrobbler/issues).

## What Leaves Your Device

### ListenBrainz

Used only after you save a token. The server is `api.listenbrainz.org` unless
you enter another API base URL in the macOS settings; that server then receives
everything in this section, including the token.

| What | When |
| --- | --- |
| Your token | With requests to ListenBrainz, to identify your account |
| Title, artist, album, player name, app name and version | On macOS, about 10 seconds after a track starts ("now playing") |
| The same, plus the time the track started | After half the track or four minutes, whichever comes first (at least 30 seconds). If you are offline, later |
| Manual listens and listens found by the iOS Music library scan | When you submit one or run a scan, and automatically later if sending failed. They can include details of the source, such as the music service |
| Loves, pins, follows, playlists, recommendations, deletions | When you use those actions. Notes you add to a pin or a recommendation are included |
| Your username and the identifiers of artists, releases, and recordings | When the app loads listens, charts, social data, recommendations, or listening counts |

Listens on ListenBrainz are public. See the
[MetaBrainz privacy policy](https://metabrainz.org/privacy) for what
ListenBrainz does with them.

Opening a user's profile inside the macOS app loads that `listenbrainz.org` page
in an embedded web view, as a browser would.

### Music Databases

These services never receive your ListenBrainz token or username. Like any
website, they see your IP address, the app name and version in most requests,
and what was asked for.

| Service | What it receives | When |
| --- | --- | --- |
| MusicBrainz | Title, artist, and album, or your search text | A new track starts on macOS; you open a track, artist, or release; you search; a list needs artwork |
| Cover Art Archive (hosted by the Internet Archive) | Release identifier | A release was found and needs a cover |
| Wikidata, Wikipedia, Wikimedia Commons | Artist or release identifier or page name, in your app language | MusicBrainz links the artist or release to them |
| Deezer, Discogs | Artist, album, or track number | No earlier source had artwork and MusicBrainz links to them |
| The image host of your player, for example Spotify's | The address of the artwork | Spotify reports artwork for the current track |

Images are downloaded from the servers these services point to.

### What Is Not Sent

The app does not record audio and does not upload your music files, vault notes,
or exports. A vault or diagnostics export is a file that goes only where you
save or share it.

ListenScrobbler does not check for updates. Opening a link, such as the user
guide, opens it in your browser.

Some code of an older music service remains in the project. It is not configured
in released builds and points to an address that cannot exist (`.invalid`), so
no data reaches it.

## What Stays On Your Mac

In `~/Library/Application Support/ListenScrobbler/`:

| Item | Contents |
| --- | --- |
| `Secrets/listenbrainz-token` | Your ListenBrainz token, readable only by your macOS user account |
| `Secrets/proxy-password` | Your proxy password, if you set one, with the same protection |
| `scrobble-queue.json` | Listens waiting to be submitted |
| `scrobble-queue.unreadable-*.json` | A copy of a queue that could not be read completely |
| `counted-listens.json` | The last 20 counted listens, so that a restart does not count one twice |
| `Vault/` | Shared music and obsessions, with your notes |
| `accounts.json` | Accounts of the older music service, if you ever had one |

Neither secret is encrypted by the app. Anyone who can use your macOS account,
and any app you run with it, could read them. Use FileVault to protect them if
the Mac is lost.

Elsewhere:

- Preferences (`org.listenscrobbler.app` and `group.org.listenscrobbler.app`):
  your ListenBrainz username, server and submission switches, proxy address and
  username, language, and window options.
- Caches (`~/Library/Caches/org.listenscrobbler.app`): downloaded images and
  other cached responses.

If you used OpenScrobbler before, `~/Library/Application Support/OpenScrobbler`
may still hold an older copy of your token.

## What Stays On Your iPhone Or iPad

- Your ListenBrainz token, in the Keychain.
- In the app's own storage: your username and settings, the play counts of your
  Music library at the last scan, and listens waiting for a retry.
- In the storage shared with the widgets: your username, latest listen, current
  pin, one recommendation, and the number of pending listens.
- The system log can include your ListenBrainz username and track names. It stays
  on the device unless you share it.

The Music library scan runs when you tap Scan Music Library. It reads titles,
artists, albums, and play counts, and submits only new plays.

## Turn Things Off

| To stop | Do this |
| --- | --- |
| All submissions on macOS | Settings > General > Enable listening submissions. The choice is remembered after a restart |
| Only "now playing", or only completed listens, on macOS | Settings > ListenBrainz > Send now playing, or Submit completed listens |
| All ListenBrainz requests | Disconnect ListenBrainz, or on macOS turn off Settings > ListenBrainz > Enable ListenBrainz |
| Reading Music or Spotify on macOS | System Settings > Privacy & Security > Automation. Track changes these players announce to all apps are still noticed |
| Reading the Music library on iOS | Settings > Privacy & Security > Media & Apple Music |

There is no switch for the music databases. On macOS the app looks up each new
track even while submissions are off or ListenBrainz is disconnected. To avoid
that, quit the app.

## Delete Your Data

- **Disconnect** in the ListenBrainz settings (Account on iOS) deletes the token
  from the device. Listens waiting to be submitted and vaults stay.
- To remove everything from a Mac, see
  [Uninstall](USER_GUIDE.md#uninstall-from-macos).
- On iOS, choose Disconnect before deleting the app, because iOS can keep
  Keychain items after an app is deleted.
- Listens already submitted stay on ListenBrainz. Delete them there or from the
  app, or delete your ListenBrainz account.
- If someone may have seen your token, reset it on your
  [ListenBrainz settings page](https://listenbrainz.org/settings/).
