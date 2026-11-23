# SpaciousMac

**See what fills your Mac. Clear it with confidence.**

SpaciousMac is a small, free, open-source macOS app. It scans your disk, shows where the space goes in an interactive ring chart, explains what each item is, and helps you clear what you don't need. It never deletes anything on its own.

> **Status: milestone 2.** You can explore your storage and clean up, with Undo.

## What it does today

- **Overview**: how full your disk is, a breakdown bar of the biggest top-level folders, the folders where space piles up, and your largest files.
- **Explore**: a clickable ring chart and a sorted list. Click a slice, or double-click a row, to go into a folder. Click the center or press ⌘↑ to go back. Every item can be shown in Finder.
- **Suggestions**: finds clutter that's safe to remove, like old app updater files, app caches, Xcode build files, package download caches, `node_modules` in projects you haven't touched for a month, installers in Downloads and large logs. Each one says what it is and whether it comes back.
- **Clean Up**: review everything before it moves. Safe items start ticked; ones marked Review start unticked. Items go to the Trash with **Undo**. **Delete Permanently** frees the space and removes only what SpaciousMac moved, never the rest of your Trash.
- **Guardrails**: it only removes items inside your home folder, never your main folders, iCloud Drive, cloud folders, keychains, Mail, Messages or Photos libraries, and it won't clear an app's cache while that app is open. Every action is logged (Scan → Show Cleanup Log).
- **Honest numbers**: it counts the space files actually take on disk, counts hard links once, never follows symlinks, and marks folders it couldn't read instead of guessing.
- **Private**: no network access, no analytics, no accounts. Nothing leaves your Mac.

## Install

1. Download `SpaciousMac-x.y.z.zip` from [Releases](../../releases) and unzip it.
2. Drag **SpaciousMac.app** to your Applications folder.
3. The first time, macOS will say it can't verify the developer, because the app isn't notarized by Apple (that requires a paid Apple account). To open it anyway:
   - Try to open the app once, then click **Done** on the warning.
   - Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to SpaciousMac.
   - Confirm with your password or Touch ID.

   Or, in Terminal: `xattr -dr com.apple.quarantine /Applications/SpaciousMac.app`

Building from source (below) avoids the warning entirely, because macOS doesn't quarantine apps you build yourself.

### Full Disk Access (recommended)

macOS hides some folders (Mail, Messages, Safari, other apps' data) unless you grant **Full Disk Access**. SpaciousMac works without it but shows that space as unread. To see everything: **System Settings → Privacy & Security → Full Disk Access**, turn on SpaciousMac, then click Rescan.

## Build from source

Requires macOS 15 or later and Xcode 16 or later (Swift 6).

```bash
git clone https://github.com/sameerbhatt/SpaciousMac.git
cd SpaciousMac
swift test                      # run the core tests
swift run SpaciousMac           # run the app directly
scripts/build-app.sh            # build dist/SpaciousMac.app and a release zip
```

## How it's built

| Part | What it does |
| --- | --- |
| `Sources/SpaciousCore` | Scanner, size tree, chart layout. No UI, unit-tested. |
| `DiskScanner` | Walks folders with `getattrlistbulk` in parallel, adding up allocated sizes. Skips other volumes and never follows symlinks. |
| `FileNode` | The size tree. Files under 1 MB are folded into one "smaller files" entry per folder to keep memory low. |
| `Insights` | Picks the largest files and the folders where space concentrates. |
| `SunburstLayout` | Pure geometry for the ring chart, including hit testing. |
| `RuleCatalog`, `SuggestionEngine` | What counts as clutter, and finding it in the scanned tree. |
| `SafetyGuard`, `Cleaner`, `ActionLog` | What may never be removed; Trash, Undo and permanent delete; the log. |
| `Sources/SpaciousMac` | The SwiftUI app: Overview, Explore, ring chart. |

"Whole disk" scans the writable Data volume (`/System/Volumes/Data`), which holds everything except the read-only macOS system. That avoids counting firmlinked folders twice. The read-only system and anything unreadable appear together as "macOS and system".

## Roadmap

- **M1, See it** (done): Overview, scanner, Explore ring chart and list, Show in Finder.
- **M2, Clean it** (done): cleanup suggestions, Clean Up review list, Move to Trash with Undo, Delete Permanently, action log.
- **M3, Share it**: signed releases, a first-run guide for Full Disk Access, and a breakdown of "System Data".
- **M4, Go deeper**: duplicate finder, unused apps, optional treemap view.

## License

MIT. See [LICENSE](LICENSE).
