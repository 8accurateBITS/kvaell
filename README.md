# kvaell
This is my own little AI-Client. Bring your own API-Key and s

## macOS App

Every push to `main` is built automatically with GitHub Actions. Download the
latest `.dmg` from the [Releases](https://github.com/8accurateBITS/kvaell/releases)
tab, open it and drag **Kvaell** into your Applications folder.

The app is not notarized, so on first launch macOS may block it: right-click
the app in Applications and choose **Open**, then confirm. It runs on macOS 13
or newer, on both Apple Silicon and Intel Macs.

The app icon matches the website favicon.

On the first launch of each day, the app checks GitHub Releases for a newer
version and offers to download and install it. You can also check manually
via the app menu.

## iOS App (Sideloading)

Every push to `main` also builds an unsigned `.ipa` in the
[Releases](https://github.com/8accurateBITS/kvaell/releases) tab. Install it
with AltStore, SideStore or Sideloadly, which sign it with your own Apple ID.
Requires iOS 16 or newer.

On the first launch of each day, the app checks GitHub Releases for a newer
version and offers to install it through AltStore/SideStore.
