# BloodTrails

A clipboard manager for macOS, written in [Blood](https://github.com/anomalyco/blood). It remembers what you copy and brings it back from a translucent popup framed in dried blood, with your history, its types and your groups of pins.

It started as a remake of [Maccy](https://github.com/p0deje/Maccy), the clipboard manager I used before, and grew from there: a roomier popup, pins in groups, and a lot more blood. Coming from Maccy yourself? You can [bring your history along](#bring-your-history-from-maccy).

![The popup, showing copied links, code, a picture, a color and text](docs/trail.png)

- Keeps text with its formatting, links, code, pictures, files and colors
- Searches as you type: exact, fuzzy or by pattern
- Pins in groups, each with a shortcut to paste it
- List or grid, with previews
- A splash of blood over what you copy or paste
- Settings, groups and pins in one text file you can keep in Git
- Skips what password managers mark as private, and the apps and patterns you choose

![The Pinned tab, sorted by group](docs/pins.png)

It needs macOS 15 or newer on Apple Silicon.

## Install

1. Download `BloodTrails-<version>-arm64.zip` from the [latest release](https://github.com/vsahishnu/BloodTrails/releases/latest) and unzip it.
2. Move `BloodTrails.app` to your Applications folder and open it. macOS blocks it, because the app isn't signed with a paid Apple developer account.
3. Open **System Settings > Privacy & Security**, scroll down and click **Open Anyway** next to BloodTrails. You do this once for each version you download.

If you'd rather not trust a download, build it yourself.

To check a download, put the `.sha256` file from the release beside the zip and run `shasum -a 256 -c BloodTrails-*.sha256` there.

BloodTrails lives in the menu bar as a drop. **If you use Maccy, quit it first:** both use ⇧⌘C, and macOS doesn't report the clash. You can change the shortcut in Settings.

## Build it yourself

You need Xcode Command Line Tools and Blood 0.0.23 ([install](https://github.com/anomalyco/blood#get-started)).

```sh
git clone https://github.com/vsahishnu/BloodTrails.git
cd BloodTrails
bash scripts/package-mac.sh            # builds target/BloodTrails.app
bash scripts/package-mac.sh --install  # also copies it to /Applications
bash scripts/package-mac.sh --zip      # also packs it for a release
bash scripts/restart.sh                # quits it and opens it again; --build updates it first
```

## Bring your history from Maccy

Open **Settings > Storage** and click **Import** next to "Import from Maccy". It copies Maccy's history and pins, with their dates, and leaves Maccy as it was. Importing twice doesn't add anything twice.

macOS protects Maccy's data, so it asks whether BloodTrails may read it. If you say no, BloodTrails asks you to choose Maccy's folder instead.

## Pins and groups

The tabs under the search bar choose what the list shows: **Trail** is your whole history, **Pinned** has every pin sorted by group, and each group has its own tab. **+** adds a group. Types and search work inside a tab too.

Pin with ⌥P or the pin button on a row. The first pin asks which group it goes in, and the pins after it follow without asking, so you can search and pin many in a row. **Pin to**, at the right of the tabs, shows where they go. Click it to choose ahead or to be asked each time. It goes back to asking when the popup closes.

⌘K moves a clip to another group. While a group's tab is open, you can rename or delete it at the right of the tabs. Deleting it keeps its pins.

The first 25 pins get a letter to paste them with. You can pin as many as you like.

To move the popup, drag it by the search bar or any other empty part. To have it open where you left it, set **Settings > General > Appears at** to **Last place**.

## Permissions

| Permission | Why | Without it |
|---|---|---|
| Paste from Other Apps: Always Allow | To record what you copy | macOS may ask often, or nothing is recorded |
| Accessibility | To paste into the app you were in | Choosing a clip copies it, and you press ⌘V |

macOS ties Accessibility to the app's signature. The default ad hoc signature changes with every build, so the permission is lost each time, and you allow it again in Settings. To keep it, make a certificate once:

1. Open Keychain Access, then **Keychain Access > Certificate Assistant > Create a Certificate**.
2. Name it `BloodTrails`, choose **Self Signed Root** and **Code Signing**, and create it.
3. Build as usual. The script finds the certificate by its name. macOS asks once whether `codesign` may use it: enter your password and choose **Always Allow**.

## How bloody

**Settings > Appearance > Blood** has three levels: Trace, Flow and Flood. **Black tint** below it sets how much of the desktop shows through: 0% is clear glass, 100% is solid black.

Copying or pasting a clip splashes blood over it, more of it at each level. The popup closes at once and the splash takes no clicks, so it never keeps you waiting. **Splash** below the levels turns it off.

BloodTrails animates even while macOS is set to reduce motion.

## Shortcuts

| Key | Does |
|---|---|
| ⇧⌘C | Opens and closes the popup |
| Type | Searches |
| ↑ ↓ | Moves through the pane |
| Tab, ⇧Tab | Next and previous tab |
| ⌥↑ ⌥↓ | Previous and next type |
| ⌘↑ ⌘↓ | First and last clip |
| ← → | To the types and back, while the search is empty. In the grid they move between cells |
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
| `config.json` | Settings, groups and pins, as text |
| `pins/` | Pictures you pinned |
| `trails.db` | The history |
| `images/` | Copied pictures |

Only your user account can read the folder. Nothing is sent anywhere.

### Syncing it with your dotfiles

The folder can be a symlink into a dotfiles repository. Its own `.gitignore` leaves the history out, so Git sees only `config.json` and `pins/`. `config.json` changes when you change a setting, a group or a pin, not when you copy something or use a pin.

It works in both directions: after a `git pull`, or an edit by hand, a running BloodTrails takes the new file over within two seconds. A pin that was removed from the file goes back to being history. If the file can't be read, for example because of a merge conflict, it is kept as `config.broken.json` and a new one is written from what BloodTrails has.

The first-run window still opens once on each Mac, because permissions can't be synced. Pinned text loses its formatting on another Mac.

**Nothing is encrypted.** The text of every pin is in `config.json`, so don't pin passwords if you commit it. To commit the history too, edit `.gitignore`. It is one binary file, so Git can only keep one Mac's version of it when both have copied something since the last pull.

Copies that apps mark as private, as password managers do, are never read. Settings > Ignore adds your own apps, clipboard types and patterns.

To uninstall, turn off **Open at login**, quit BloodTrails, then delete the app and that folder.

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
| `shared.blood` | `config.json`: writing it, and taking over a newer one |
| `store.blood`, `search.blood`, `classify.blood`, `settings.blood` | History, search, types and preferences |
| `mac.blood`, `native/` | The bridge to AppKit |
| `scripts/make-art.py` | Paints the frame, veins and backdrop into `assets/art`: `uv run scripts/make-art.py` |

Set `BLOODTRAILS_HOME` to run with a separate data folder.

## License

[MIT](LICENSE). BloodTrails shares no code with Maccy. The typeface is [OpenMono](https://github.com/anomalyco/openmono) by Anomaly, the OpenCode team, under the [SIL Open Font License](assets/fonts/OFL.txt).
