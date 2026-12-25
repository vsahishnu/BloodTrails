# BloodTrails

A clipboard manager for macOS, written in [Blood](https://github.com/anomalyco/blood). It remembers what you copy and brings it back from a translucent popup framed in dried blood, with three panes: sections by type, your history, and your pins.

It needs macOS 15 or newer on Apple Silicon.

## Build and run

You need Xcode Command Line Tools and Blood 0.0.23 ([install](https://github.com/anomalyco/blood#get-started)).

```sh
bash scripts/package-mac.sh            # builds target/BloodTrails.app
bash scripts/package-mac.sh --install  # also copies it to /Applications
bash scripts/restart.sh                # quits any running copy and opens the new build
```

BloodTrails lives in the menu bar as a drop. **If you use Maccy, quit it first:** both use ⇧⌘C, and macOS doesn't report the clash. You can change the shortcut in Settings.

## Bring your history from Maccy

Open **Settings > Storage** and click **Import** next to "Import from Maccy". It copies Maccy's history and pins, with their dates, and leaves Maccy as it was. Importing twice doesn't add anything twice.

macOS protects Maccy's data, so it asks whether BloodTrails may read it. If you say no, BloodTrails asks you to choose Maccy's folder instead.

## Pins and groups

The tabs above your pins switch between groups. **All** shows the first three pins of every group. Each type has its own tab, and **+** adds a group of your own.

Select a clip and press ⌘K to put it in a group; it's pinned if it wasn't yet. Pressing ⌥P while one of your groups is open puts the clip there too. You can rename or delete a group from its own tab. Deleting it keeps its pins.

## Permissions

| Permission | Why | Without it |
|---|---|---|
| Paste from Other Apps: Always Allow | To record what you copy | macOS may ask often, or nothing is recorded |
| Accessibility | To paste into the app you were in | Choosing a clip copies it, and you press ⌘V |

macOS ties Accessibility to the app's signature. The default ad hoc signature changes with every build, so the permission is lost each time. To keep it, make a certificate once:

1. Open Keychain Access, then **Keychain Access > Certificate Assistant > Create a Certificate**.
2. Name it `BloodTrails`, choose **Self Signed Root** and **Code Signing**, and create it.
3. Build with `SIGN_ID=BloodTrails bash scripts/package-mac.sh`.

## How bloody

**Settings > Appearance > Blood** has three levels: Trace, Flow and Flood. **Glass darkness** next to it sets how much of the desktop shows through.

## Shortcuts

| Key | Does |
|---|---|
| ⇧⌘C | Opens and closes the popup |
| Type | Searches |
| ↑ ↓ | Moves through the pane |
| Tab | Changes pane |
| ← → | Changes pane too. In the grid they move between cells, and in the pins between tabs |
| ↵ or click | Copies |
| ⌥↵ or ⌥click | Pastes |
| ⌥⇧↵ or ⌥⇧click | Pastes without formatting |
| ⌘1 to ⌘9 | Copies that clip |
| ⌥1 to ⌥9 | Pastes that clip. Add ⇧ for no formatting |
| ⌥ and a pin's letter | Pastes that pin |
| ⌥P, or the pin on a row | Pins or unpins |
| ⌘K | Puts the clip in a group |
| Space | Previews, while the search is empty |
| ⌘O | Opens a link or file |
| ⌘G | Switches between list and grid |
| ⌥⌫ | Deletes |
| ⌥⌘⌫ | Clears everything that isn't pinned |
| ⇧⌥⌘⌫ | Clears everything, after asking |
| ⌘, | Settings |

On the menu bar drop: click opens the popup, ⌥click pauses recording, ⌥⇧click ignores the next copy, and right-click shows a menu.

## Your data

Everything is in `~/.config/bloodtrails`, or `$XDG_CONFIG_HOME/bloodtrails` if that is set. An older history in `~/Library/Application Support/BloodTrails` is moved there at the first start.

| File | Holds |
|---|---|
| `trails.db` | Text, pins, groups and settings |
| `images/` | Copied pictures |

Only your user account can read the folder. Nothing is sent anywhere.

### Syncing it with your dotfiles

The folder can be a symlink into a dotfiles repository. `trails.db` is complete within a second of each change, and SQLite's working files are ignored by the folder's own `.gitignore`.

**The history is not encrypted.** Anything you copy that isn't marked private, such as an API key from a web page, would be committed and stay in Git's history. Keep that repository private, or leave the folder out of it. Quit BloodTrails before you pull a newer `trails.db`, and don't use the same history on two machines at once: Git can't merge it.

Copies that apps mark as private, as password managers do, are never read. Settings > Ignore adds your own apps, clipboard types and patterns.

To uninstall, quit BloodTrails, then delete the app and that folder.

## Limits

- macOS allows this window 32 shortcuts. With more than 12 pins, some ⌥⇧ digits stop working, and past 21 pins some pin letters do too.
- Shortcuts can be letters, digits and Space, by their place on a US keyboard.
- It can't search text inside images yet.

## Develop

```sh
blood test && blood check && blood lint
```

| File | Holds |
|---|---|
| `main.blood` | The window loop, and everything that touches the system |
| `app.blood` | State, and how it reacts to each message |
| `view/` | Drawing |
| `store.blood`, `search.blood`, `classify.blood`, `settings.blood` | History, search, types and preferences |
| `mac.blood`, `native/` | The bridge to AppKit |

| `scripts/make-art.py` | Paints the frame, veins and backdrop into `assets/art`: `uv run scripts/make-art.py` |

The typeface is [OpenMono](https://github.com/anomalyco/openmono) by Anomaly, the OpenCode team, under the SIL Open Font License in `assets/fonts/OFL.txt`.

Set `BLOODTRAILS_HOME` to run with a separate data folder.
