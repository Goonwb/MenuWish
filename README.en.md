<p align="center">
  <img src="docs/images/menuwish-icon.png" width="112" alt="MenuWish icon">
</p>

<h1 align="center">MenuWish</h1>

<p align="center">
  <strong>Finder’s right-click menu, your way.</strong>
</p>

<p align="center">
  A lightweight, elegant extension for Finder.
</p>

<p align="center">
  <a href="README.md">中文</a> · English
</p>

<p align="center">
  <a href="https://github.com/Goonwb/MenuWish/releases">Download</a>
  ·
  <a href="LICENSE">MIT License</a>
  ·
  <a href="https://github.com/Goonwb">Author</a>
</p>

## Features

- **Create files** in plain text, Markdown, Numbers, Pages, Keynote, Word, Excel, or PowerPoint format. MenuWish adds a number to duplicate names to avoid overwriting files.
- **Open Terminal** in the current folder.
- **Copy paths** for selected files and folders. If nothing is selected, MenuWish copies the current folder’s path.

## Screenshots

### General

Show MenuWish in the menu bar, the Dock, both, or neither. In Hidden mode, MenuWish quits when you close the last window. Reopen settings via Spotlight. Finder actions still launch the app on demand. Language and appearance can follow your Mac’s settings.

<p align="center">
  <img src="docs/images/general-en.webp" alt="Finder extension status, app preferences, and update settings" width="820">
</p>

### Menu Actions

Choose which actions to show and in what order. List them directly in Finder’s right-click menu, put them in one MenuWish submenu, or group them under New Files and Tools.

<p align="center">
  <img src="docs/images/actions-en.webp" alt="Combined Finder menu preview and individual action switches" width="820">
</p>

### Milestones

The heatmap shows the last 365 days. Classic Emerald is available from the start. Your all-time usage count unlocks the other seven icons. Usage data stays on your Mac.

<p align="center">
  <img src="docs/images/milestones-en.webp" alt="Yearly usage heatmap and all 8 app icons unlocked" width="820">
</p>

## Installation and setup

Requires macOS 13.0 or later.

1. Download and open the `.dmg` from [GitHub Releases](https://github.com/Goonwb/MenuWish/releases).
2. Drag **MenuWish** into **Applications** and launch it.
3. In **General**, click **Authorize**, then enable **MenuWish** under **File Provider**.

The current release is not notarized. You may need to allow it in macOS security settings the first time you open it.

<details>
<summary>Build and package from source</summary>

MenuWish uses Swift 6 and has been built and tested with Xcode 26.3. Regular builds use the included icons. To regenerate them, see the [app icon guide](Design/AppIconVariants/README.md).

### Local installation

```zsh
chmod +x Scripts/install-local.sh
./Scripts/install-local.sh
```

The script installs the Release build in `/Applications`, registers the extension, and restarts Finder.

### Manual build

```zsh
xcodebuild \
  -project MenuWish.xcodeproj \
  -scheme MenuWish \
  -configuration Release \
  -derivedDataPath build \
  build

open build/Build/Products/Release/MenuWish.app
```

### Packaging

Run `./Scripts/package.sh` to create DMG and ZIP packages. Packaging requires Python 3.9 or later and an internet connection on the first run to download dependencies.

</details>

## License

MenuWish is open source under the [MIT License](LICENSE).

Action icons come from the MIT-licensed [Hugeicons Stroke Rounded](https://github.com/hugeicons/hugeicons) set. The Markdown icon is a custom design in the same style. See [icon sources and attribution](Shared/MenuIcons/README.md).
