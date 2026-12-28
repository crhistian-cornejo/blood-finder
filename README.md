<div align="center">
  <img alt="Blood Finder" src="docs/brand/icon.png" width="128">

# Blood Finder

**A file manager, cleaner and uninstaller for macOS, written in [Blood](https://github.com/anomalyco/blood).**

[Install](#install) · [Uninstall apps](#uninstall-apps-completely) · [Shortcuts](#shortcuts) · [How it works](#how-it-works) · [Development](#development)

  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/explorer-dark.png">
    <img alt="Blood Finder showing a Downloads folder with colored folders and a details panel" src="docs/images/explorer-light.png" width="900">
  </picture>
</div>

> [!WARNING]
> **Blood Finder is early (`0.2.0`) and it moves and deletes real files.**
> It targets Blood `0.0.24` and macOS 15 or later on Apple Silicon. The interface is in Spanish.

Browse your files, see what takes up space, clean caches and remove apps with everything
they leave behind, all in one window. Blood Finder is a single native binary of about
2.5 MB, drawn with Metal through Blood's `pkg/ui`: no Electron, no web view.

- **Files.** Grid and list views, tabs, two panes side by side, folder sizes measured in the
  background, multiple selection, Quick Look with the space bar, and undo for the Trash.
- **PDF library.** Every PDF in your home folder in one place, sorted by itself into papers, books,
  manuals, invoices, contracts, CVs and more. It uses the text Spotlight has already indexed.
- **Screen captures.** All of them with previews, grouped by date.
- **Clipboard history.** The last 200 texts, links, images and files you copied: search, pin, copy
  again. It stays on this Mac, skips what password managers mark as private, and has an off switch.
- **Right-click menu.** Copy a path as text, name, Terminal argument or `file://` link,
  duplicate, rename, compress and more. Submenus open on hover.
- **Archives.** Create ZIP, 7Z, TAR.GZ and TAR.XZ. Open those plus RAR, ISO, CAB, GZ and BZ2.
- **Uninstaller.** Finds the caches, preferences, containers and launch agents of an app and
  shows the full list before moving anything.
- **Cleaner.** Empties app caches, logs, Xcode DerivedData, `~/.cache` and the Trash, and lists
  large downloads.
- **iCloud Drive.** Shows what is stored on this Mac and removes local copies to free space.
- **Menu bar monitor.** Native macOS status bar icon with compact Bayer-dithered CPU, RAM and GPU graphs, per-app usage, one-click app quit, RAM optimization and junk cleaning even with the main window closed.
- **Six themes and moving ASCII art.** Waves, lava, rain or a donut behind your files. The
  animation stops when you switch to another app.

<img alt="Right-click menu with the compress submenu open" src="docs/images/menu.png" width="900">

## Install

There are no prebuilt downloads yet, so you build it from source. You need the Xcode Command
Line Tools and Blood:

```sh
xcode-select --install
curl -fsSL https://blood-lang.org/install.sh | sh
export PATH="$HOME/.blood/bin:$PATH"
```

Then clone the repository, build the app and copy it to `/Applications`:

```sh
git clone https://github.com/crhistian-cornejo/blood-finder.git
cd blood-finder
./tools/install.sh
open "/Applications/Blood Finder.app"
```

To build `Blood Finder.app` without installing it, run `./tools/bundle.sh`.

### Permissions

macOS asks before Blood Finder reads folders such as Downloads. Measuring the Trash and removing
the data of other apps also needs **System Settings › Privacy & Security › Full Disk Access**.

The build script signs with your Apple Development or Developer ID certificate if you have one.
Without a certificate it signs locally, and macOS asks for these permissions again after each build.

## Uninstall apps completely

<img alt="Uninstalling a sample app: each leftover moves to the Trash in turn" src="docs/images/uninstall.gif" width="900">

Pick an app and Blood Finder looks for files that carry its bundle identifier or its exact name.

- Files that may belong to a similar app, such as a beta, are listed apart and left unchecked.
- An open app is asked to quit normally, so it can save first.
- The app goes first. If macOS refuses to move it, its data stays where it is.
- Everything goes to the Trash. Files owned by the system ask for your password.
- The app's privacy permissions are reset with `tccutil`.

The cleaner is different: caches, logs and the Trash are deleted for good after you confirm.
Large downloads go to the Trash.

<img alt="The cleaner listing caches, logs and large downloads" src="docs/images/cleaner.png" width="900">

## Shortcuts

| Action | Keys |
|---|---|
| Quick Look | `Space` |
| Open, go up | `⌘↓`, `⌘↑` |
| Search | `⌘F` |
| Copy, cut, paste, duplicate files | `⌘C`, `⌘X`, `⌘V`, `⌘D` |
| Copy path | `⇧⌘C` |
| More information | `⌥⌘I` |
| New folder, new tab | `⇧⌘N`, `⌘T` |
| Two panes | `⌘\` |
| Move to Trash, undo | `⌘⌫`, `⌘Z` |
| PDFs, captures, clipboard | `⌘5`, `⌘6`, `⌘7` |
| All shortcuts | `⌘/` |

## How it works

The interface never waits for the disk. Slow work runs as a background shell job, and paths always
travel as arguments, never inside the script text. Before removing a leftover, the uninstaller
checks the path a second time. From [actions.blood](actions.blood):

```blood
// Always an entry inside a category folder, never the category itself.
if path.starts_with("${s.home_dir}/Library/") { return deep >= home_deep + 3u64 }
```

| File | What it holds |
|---|---|
| [main.blood](main.blood) | Messages, background jobs, cleaning and the entry point |
| [actions.blood](actions.blood) | File operations, archives, the uninstaller and preferences |
| [scanner.blood](scanner.blood), [shell.blood](shell.blood) | Reading the disk and the scripts behind each job |
| [views.blood](views.blood), [extras.blood](extras.blood) | Screens, menus and sheets |
| [library.blood](library.blood), [clipboard.blood](clipboard.blood) | PDFs, captures and the clipboard history |
| [library_shell.blood](library_shell.blood) | How PDFs are classified, previews, and clipboard scripts |
| [theme.blood](theme.blood), [widgets.blood](widgets.blood) | Sizes, colors, type and shared controls |
| [ascii.blood](ascii.blood) | The moving backgrounds |
| [menubar/](menubar/) | Native macOS menu bar monitor (CPU, RAM, GPU dither graphs, quick actions) and the clipboard recorder |

## Development

```sh
blood check
blood test
blood build --dev -o blood-finder-dev
```

The app can draw itself without opening a window, which makes visual changes easy to review:

```sh
./blood-finder-dev --theme obsidiana --size 1120x720 --shot explorer.png
```

## Known limits

- Creating RAR files needs the `rar` tool from RARLAB. Opening them does not.
- PDFs that Spotlight has not indexed do not appear, and scanned ones are classified by name only.
- Password-protected archives cannot be opened.
- Copies and moves cannot be cancelled once they start. Archive jobs can.
