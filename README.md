# Bambu RFID Tag Manager (macOS)

A small Mac app for cloning **Bambu Lab filament RFID tags** onto blank magic
cards with a [Proxmark3](https://github.com/RfidResearchGroup/proxmark3). Browse
the whole community tag library by material, type and colour, put the one you
want on a magic card, and the printer's AMS reads it like a genuine spool.

The tag data comes from the community
[Bambu-Lab-RFID-Library](https://github.com/queengooborg/Bambu-Lab-RFID-Library).

---

## What you need

- A Mac running **macOS 13 or newer**.
- A **Proxmark3** (any model — a cheap "Easy" clone is fine).
- Blank **magic MIFARE Classic 1K** cards: **Gen1a**, or **Gen2 / CUID / FUID**.
  (The app handles either.)

---

## Setup

Open the **Terminal** app (press ⌘Space, type "Terminal", Enter) and paste each
block below in order. You can copy a whole block at once.

### 1. Install Homebrew (the macOS package manager)

If you're not sure whether you already have it, running this again is harmless.

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
```

When it finishes it may print two lines starting with `eval` to "add Homebrew to
your PATH". If it does, copy and run those two lines. Then continue.

### 2. Install the build tools and the Proxmark3

```bash
# Apple's command-line build tools (gives you the Swift compiler). If a window
# pops up, click Install and wait for it to finish, then re-run this line.
xcode-select --install

# The Proxmark3 client. This compiles from source, so it can take 5–10 minutes.
brew install --with-generic RfidResearchGroup/proxmark3/proxmark3
```

Then, **with the Proxmark3 plugged in**, flash its firmware so the client and
firmware match:

```bash
pm3-flash-all
```

### 3. Download this app

```bash
cd ~/Downloads
git clone https://github.com/lawyerinspace/mac-bambu-rfid-tag-manager.git
cd mac-bambu-rfid-tag-manager
```

### 4. Build the app

```bash
./build-app.sh
```

This creates **FilamentTags.app** in the current folder.

### 5. Move it to your Applications folder

```bash
cp -R FilamentTags.app /Applications/
open /Applications/FilamentTags.app
```

That's it — the app is now in Launchpad and Spotlight as **Filament Tags**.

---

## Using it

1. Plug in the Proxmark3 and put **one** blank magic card flat on the HF antenna.
   (Keep real spools away — a second tag nearby causes errors.)
2. In the app, pick a **material** on the left, then a **type**, then a **colour**.
3. Click **Write**. The app works out whether the card is Gen1a or Gen2 and
   writes it the right way, then reads the card back to confirm.
4. A green message means it's done. Put the card on your spool and the AMS will
   read it.

The app remembers which tags you've already cloned, so it offers a fresh one
each time. The **My tags** button shows everything you've written.

### Settings (⌘,)

- **proxmark3 client** — leave blank; the app finds it automatically.
- **Reader** — how often the app checks for a card (default every 5 seconds).
- **Tag holder** — a `.3mf` template to open in Bambu Studio with the label
  ready to paste (for printing a little holder for the card).
- **GitHub token** — optional; only needed to share a scanned tag back to the
  community library as a pull request.

---

## Updating to a newer version

```bash
cd ~/Downloads/mac-bambu-rfid-tag-manager
git pull
./build-app.sh
rm -rf /Applications/FilamentTags.app && cp -R FilamentTags.app /Applications/
killall Dock      # refreshes the Dock icon
```

---

## Troubleshooting

- **"cannot communicate with the Proxmark3 … version … not the one expected"** —
  the client and firmware are different versions. Run `pm3-flash-all` again with
  the device plugged in.
- **The app icon is a plain grey box** — move the app out of Applications and
  back, or log out and in; macOS caches old icons.
- **A write fails with "Multiple tags detected"** — another tag (often the real
  spool) is in range. Keep only the one card on the antenna.
- **See exactly what the Proxmark3 did** — in the app, the **…** menu → *View
  log* (or ⌘⇧L).

---

## What the app does, in more detail

- **Card types.** A Gen1a card is written through its backdoor (`hf mf cload`).
  A Gen2 / CUID / FUID card is written with `hf mf restore --1k --force`
  (`--force` because Bambu tags mark their blocks read-only). A plain,
  non-magic card can't take a new UID, and the app says so.
- **Staying current.** The app ships a built-in list of every tag so it opens
  instantly and works offline. On launch it checks whether the community repo
  has changed; if so, it loads new types and tags as you browse, a little at a
  time.
- **Colours** are read from the tag data itself, so each swatch is the real
  filament colour.
- **Sharing a tag.** *Share this tag with the community* reads a genuine Bambu
  tag (the Proxmark3 recovers its keys — no cryptography happens in this app),
  lets you name the colour, and opens a pull request to the library.

## Project layout

| Path | Purpose |
|------|---------|
| `Package.swift` | Swift package definition |
| `build-app.sh` | Builds `FilamentTags.app` (icon included) |
| `Sources/FilamentTags/` | The app's Swift source |
| `Icon/` | App icon (source SVG, 1024px PNG, `.icns`) |

## Credits

- Tag data: [queengooborg/Bambu-Lab-RFID-Library](https://github.com/queengooborg/Bambu-Lab-RFID-Library)
- RFID research: [Bambu-Research-Group/RFID-Tag-Guide](https://github.com/Bambu-Research-Group/RFID-Tag-Guide)
- Proxmark3: [RfidResearchGroup/proxmark3](https://github.com/RfidResearchGroup/proxmark3)

Not affiliated with or endorsed by Bambu Lab. For personal use with filament you own.
