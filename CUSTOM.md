# Nuvio Custom

A personal iPhone build based on the official [NuvioMobile](https://github.com/NuvioMedia/NuvioMobile) 1.0.1, under the same GPL-3.0 license. It is not an official Nuvio release.

Changes from 1.0.1:

- Adds a YouTube tab with ad blocking (`iosApp/iosApp/YouTube`).
- Uses the native iOS tab bar on every supported iPhone, not only on iOS 26 and later.
- Has its own name and bundle identifier, so it installs beside the official app.
- Keeps only the manual iOS build workflow.

The official build's private service keys are not included. Use "Continue Without Account", and add your own TMDB key in Settings if you want TMDB details.

Check the ad blocking script with `node scripts/tests/youtube-adblock.test.js`.
