# Security Policy

## Supported Versions

ListenScrobbler is in early public development. Security fixes are handled on the latest released version and the `main` branch.

## Reporting A Vulnerability

Please do not publish sensitive vulnerability details in a public issue.

1. Open the [Security tab](https://github.com/kubrick06010/ListenScrobbler/security)
   of this repository. If it offers **Report a vulnerability**, use it. Only you
   and the maintainers can see the report.
2. If that button is not there, private reporting is not enabled. Open a normal
   issue that says only that you want to report a security problem and need a
   private way to do it. Do not describe the problem. A maintainer will reply
   with one.

Useful details to include:

- Affected version or commit.
- macOS version and app build.
- Steps to reproduce.
- Whether local tokens, listening history, exports, or network requests are affected.
- Any logs or screenshots with secrets removed.

## Sensitive Data

ListenScrobbler can handle ListenBrainz user tokens and local listening archives; [docs/PRIVACY.md](docs/PRIVACY.md) lists what is stored and where. Reports and sample files should remove:

- ListenBrainz tokens.
- Local usernames if privacy matters.
- Private listening history, vault exports, or filesystem paths.
- Proxy credentials or network configuration secrets.

If your token may have been exposed, reset it on your [ListenBrainz settings page](https://listenbrainz.org/settings/).

Maintainers will prioritize issues that could expose tokens, submit listens as the wrong user, corrupt local archives, or leak private listening data.
