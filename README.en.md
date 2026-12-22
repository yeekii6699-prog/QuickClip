<img src="docs/icon.png" alt="QuickClip" width="96">

# QuickClip

**Clipboard history for macOS in one shortcut.** Press **⌥V**, select an item with the arrow keys, and hit Return to paste into the app you were using. A single click works too.

[Download for Apple silicon](https://github.com/yeekii6699-prog/QuickClip/releases/latest) · [中文](README.md) · [Raw measurements](docs/memory.csv) · [MIT](LICENSE)

<img src="docs/quickclip.png" alt="QuickClip showing sample text, a link, and a file" width="454">

## How much memory does it use?

On a 24 GB M5 MacBook Air, QuickClip 2.4 used about **9 MiB** before opening the picker and **27–29 MiB** in samples taken after about 44 hours of normal use. These are individual observations from a local build.

We also ran a separate benchmark with 50 uncompressed TIFFs totaling **150.02 MiB**. From the first to the last image, the median memory footprint rose by **0.28 MiB**.

| Checkpoint | Median of 5 runs |
| --- | ---: |
| First image saved | 15.44 MiB |
| All 50 images saved | 15.72 MiB |
| First picker open | 24.77 MiB |
| Twentieth picker open | 29.08 MiB |
| 0.3 seconds after closing | 28.25 MiB |

The [benchmark](MemoryProbe.swift) uses a private pasteboard, 1024 × 1024 RGB images and a transparent AppKit window. It samples the test process’s physical footprint on macOS 27.2.1. It excludes WindowServer and other processes. Larger images can cause higher peak usage. Run `make benchmark` on your Mac to see how it behaves there.

## How it works

- Swift and AppKit, with no third-party dependencies. QuickClip checks the system pasteboard change count roughly every 200 ms in 2.5 and retries up to six times if image data is pending.
- The latest 50 distinct items persist locally. Only summaries and metadata stay in the list. The picker generates thumbnails up to 64 pixels on demand.
- If the selected item is still on the system pasteboard, QuickClip keeps all of its original formats. For older items it maps the selected file and replaces the pasteboard with its contents.
- History supports plain text, PNG, JPEG, TIFF and file references. Version 2.5 prefers image data over a competing file URL and can save single images from local chat caches. Other decodable formats may be saved as a first-frame PNG. Older references need an accessible source file for previews and pasting. The 50-item limit does not cap disk usage.

## Install

Requires macOS 26 or later. The interface is in Simplified Chinese. Download the [Apple silicon ZIP](https://github.com/yeekii6699-prog/QuickClip/releases/latest), extract it and move QuickClip.app to Applications. The app is ad hoc signed and has not been notarized by Apple. If macOS blocks it, build from source or see [Apple’s guidance](https://support.apple.com/en-us/102445).

To build locally, use Xcode or Command Line Tools with the macOS 26 SDK or later. Quit any previous version first.

```sh
git clone https://github.com/yeekii6699-prog/QuickClip.git
cd QuickClip
make install
open "$HOME/Applications/QuickClip.app"
```

Allow clipboard access if prompted. Enable Accessibility for QuickClip in System Settings → Privacy & Security to paste automatically. Without it, choose an item and press ⌘V. Local rebuilds may require granting access again.

Press **Esc** to close the picker or **⌘⌫** to delete the selected item. Open QuickClip.app again for launch at login, background blur and quit options.

## Privacy

QuickClip has no analytics, network sync or account requirement. History is stored in `~/Library/Application Support/QuickClip/` without additional encryption. Items marked as concealed, transient or auto-generated are skipped. Unmarked secrets can still be saved. Deleting an entry leaves the system clipboard intact, so the current item may be captured again at launch.

Capture starts with the current clipboard. While the picker is open, only pending reads continue. Rapid changes may be missed. QuickClip does not import Spotlight history. To uninstall, turn off launch at login, quit and remove the app. Remove its data directory separately if you want to erase history.

Run `make check` for the functional tests. They use a temporary directory and a private pasteboard.
