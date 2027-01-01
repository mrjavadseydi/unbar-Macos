## Install

1. Download `Unbar-macos.zip` below and double-click it to unzip.
2. Move `Unbar.app` to your Applications folder.
3. The app is not notarized by Apple, so macOS blocks it at first. Run this once in Terminal:

   ```bash
   xattr -dr com.apple.quarantine /Applications/Unbar.app
   ```

4. Open Unbar, choose **Add Server** and paste your `unbar://` link.

Needs macOS 14 or later, on Apple silicon or Intel. You also need your own
[Unbar server](https://github.com/viahamed/unbar-server).

To check the download, put `SHA256SUMS.txt` in the same folder and run
`shasum -a 256 -c SHA256SUMS.txt` there.

**For educational purposes only.** All credit for Unbar goes to the
[Unbar project](https://github.com/viahamed/unbar) and its authors. This is an
independent client, not an official release. Licensed under GPL-3.0; the source
for this version is attached below.
