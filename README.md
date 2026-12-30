# FLAC Covers

Shows FLAC album covers in the macOS Finder.

**Before**

![FLAC files in Finder with a grey note icon](Screenshots/before.png)

**After**

![The same files with their album covers](Screenshots/after.png)

## Use

1. [Download the app](https://github.com/Melrooose/FLAC-Covers/releases/latest) and move it to Applications.
2. Choose your music folder.
3. Click **Add Covers**.

<img src="Screenshots/app.png" width="460" alt="The FLAC Covers window">

macOS blocks the first launch because the app is not notarized. Open System Settings > Privacy & Security
and click **Open Anyway**.

Requires macOS 14 or later, Intel or Apple silicon.

## Good to know

- The app puts an ID3 tag with the cover in front of the FLAC data. The audio does not change.
- **Remove Added Tags** restores the original files.
- Some players may not open FLAC files with an ID3 tag. Try one album first.

## Build

Needs the Xcode Command Line Tools. Run `./build.sh`; the app appears in `dist`.

## License

[GPL 3.0](LICENSE). Inspired by [ID3flac](https://github.com/MikeWang000000/ID3flac).
