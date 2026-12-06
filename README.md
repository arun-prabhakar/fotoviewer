# FotoViewer

**FotoViewer** is a fast, modern macOS image browser and slideshow viewer—a modernized fork of [Phoenix Slides](https://blyt.net/phxslides/) by Dominic Yu.

## Features

- **Finder-Style Workspace**: Translucent left sidebar with **Favorites** (*Pictures*, *Desktop*, *Downloads*, *Home*) and **Locations** (internal and external/removable drives), clickable breadcrumb path bar, and a collapsible right-side **EXIF Inspector**.
- **Grid & List Views**:
  - **Grid View**: Rounded Finder-style selection cards, format badges (`RAW`, `GIF`, `WEBP`, `HEIC`, `PDF`, `SVG`), group tag badges (`G2`–`G12`), and trackpad pinch-to-zoom thumbnail resizing.
  - **List View**: Alternating-row table with thumbnail icons, dimensions, file sizes, kinds, and drag-and-drop to Finder.
- **Fast Multi-Threaded Thumbnailing**: Uses streamed Image I/O (`CGImageSourceCreateWithURL`) and embedded EXIF/JPEG previews across concurrent worker threads, with `O(visible)` grid rendering.
- **Quick Look & Live Search**: Press `Space` for macOS Quick Look on selected images, and `⌥⌘F` to filter the current folder live by filename or extension.
- **Slideshows**: Fullscreen or windowed slideshows with an auto-hiding floating HUD control bar, frosted info/EXIF/cheat-sheet overlays, random/loop/auto-advance modes, and lossless JPEG rotation (`⌘S`).
- **EXIF & Lossless JPEG Tools**: Pre-cached `O(N)` EXIF/Creation Date sorting, docked & floating EXIF inspectors, and lossless `jpegtran` transformations.
- **Format Support**: JPEG, HEIC, PNG, RAW, animated GIF, WebP, PDF, and SVG.

## Installation

1. Download **`FotoViewer-1.6.2.dmg`** from the [Releases](https://github.com/arun-prabhakar/fotoviewer/releases/latest) page.
2. Open the `.dmg` and drag **FotoViewer.app** into **Applications**.
3. *(Optional)* To set **FotoViewer** as your default image viewer in Finder: right-click any image → **Get Info (`⌘I`)** → **Open with:** → **FotoViewer** → **Change All…**.

## Keyboard Shortcuts

| Action | Shortcut |
| --- | --- |
| Quick Look | `Space` |
| Start Slideshow | `Return` |
| Focus Search Filter | `⌥⌘F` |
| Toggle Subfolders | `⌘F` |
| Toggle Inspector / Info | `⌘I` |
| Sort by Name / Modified / EXIF Date | `⌃⌘1` / `⌃⌘2` / `⌃⌘3` |
| Filter by Group 2–12 (or All) | `F2`–`F12` (`F1`) |
| Tag Selected to Group 2–12 (or Clear) | `⌘F2`–`⌘F12` (`⌘F1`) |

## Building from Source

Requires **macOS 12.0+** and **Xcode**.

```sh
git clone https://github.com/arun-prabhakar/fotoviewer.git
cd fotoviewer
xcodebuild -project creevey.xcodeproj -scheme "Phoenix Slides" -configuration Release CODE_SIGN_IDENTITY="-" DEVELOPMENT_TEAM="" build
```

To build a `.dmg` installer from `/Applications/FotoViewer.app`:

```sh
mkdir -p dist /tmp/fv_dmg_stage
cp -R /Applications/FotoViewer.app /tmp/fv_dmg_stage/FotoViewer.app
ln -s /Applications /tmp/fv_dmg_stage/Applications
hdiutil create -volname "FotoViewer" -srcfolder /tmp/fv_dmg_stage -ov -format UDZO dist/FotoViewer-1.6.2.dmg
rm -rf /tmp/fv_dmg_stage
```

## Credits & License

- **FotoViewer** is a fork of **Phoenix Slides** (<https://blyt.net/phxslides/>), originally created by Dominic Yu.
- See [Credits.html](Credits.html) for full acknowledgments, Independent JPEG Group, and `exiftags` notices.
