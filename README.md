# Bambu RFID Tag Manager (macOS)

A small, friendly macOS app for cloning **Bambu Lab filament RFID tags** onto
magic MIFARE Classic 1K cards (Gen 4 FUID or UFUID) with a **Proxmark3**,
and for **sharing** new genuine tags back to the community
[Bambu-Lab-RFID-Library](https://github.com/queengooborg/Bambu-Lab-RFID-Library).

Browse the whole library by material → type → colour, see which ones you've
already cloned, write a card in a couple of clicks, and queue up genuine tags to
contribute as a single pull request.

---

## Quick start (one command)

Open **Terminal** and paste this. It installs everything (Homebrew, the Swift
tools, the Proxmark3 client), builds the app, and drops it in your Applications
folder:

```bash
cd ~/Downloads
git clone https://github.com/lawyerinspace/mac-bambu-rfid-tag-manager.git
cd mac-bambu-rfid-tag-manager
chmod +x install.sh build-app.sh
./install.sh
```

That's it — **Filament Tags** will open from `/Applications`.

> If a dialog pops up asking to install the Xcode command line tools, finish
> that, then run `./install.sh` again.

### What `install.sh` does

1. Installs **Homebrew** if you don't have it.
2. Installs the **Swift toolchain** (Xcode command line tools).
3. Installs the **Proxmark3 client** (`RfidResearchGroup/proxmark3`).
4. Builds the app with `build-app.sh`.
5. Moves `FilamentTags.app` to `/Applications`, launches it, and moves the
   downloaded source folder to the Trash (the app is self-contained).

It's safe to re-run — it skips anything already installed.

### Flashing the Proxmark3 (only if needed)

The app needs the Proxmark3 **client** and its **firmware** to be the same
version. If you hit something like *"firmware too big for 256KB"* (common on a
Proxmark3 Easy), connect the device and run:

```bash
pm3-flash-all
```

For a non-RDV4 board such as a Proxmark3 Easy, install the generic build first:

```bash
HOMEBREW_PROXMARK3_PLATFORM=PM3GENERIC brew reinstall RfidResearchGroup/proxmark3/proxmark3
pm3-flash-all
```

---

## Manual setup (if you'd rather do it step by step)

```bash
# 1. Homebrew
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

# 2. Swift tools
xcode-select --install

# 3. Proxmark3 client
brew install RfidResearchGroup/proxmark3/proxmark3

# 4. Get the app and build it
cd ~/Downloads
git clone https://github.com/lawyerinspace/mac-bambu-rfid-tag-manager.git
cd mac-bambu-rfid-tag-manager
./build-app.sh

# 5. Move it to Applications
cp -R FilamentTags.app /Applications/
open /Applications/FilamentTags.app
```

Always run the **`.app`**, not the bare binary — a bare SwiftPM executable has no
bundle identifier, so macOS warns and the window may not come forward.

**Requirements:** macOS 13+, a Proxmark3 with the Iceman/RRG client, and **Gen 4
FUID or UFUID** MIFARE Classic 1K magic cards at 13.56 MHz (see
[Which magic cards work](#which-magic-cards-work)).

---

## Using it

### Browse and clone

1. **Pick a filament.** The left rails are material → type (PLA → Basic, Matte,
   Silk…). Star a material to pin it under **Favourites**. The **All / 1 kg only**
   toggle filters by spool size.
2. **Pick a colour.** Each tile shows the real colour and a **"N cloned"** chip;
   an **"all used"** chip means you've cloned every tag for that colour. The
   bottom bar shows which tag will be written (newest unused by default — click
   the UID to choose another).
3. **Place a magic card** on the reader. The app watches the reader on a timer
   and shows what's on it, so you can **Write** without scanning first.
4. **Write.** The method follows the card type (detected automatically). The app
   re-reads to **verify** the UID — and seals a UFUID — then marks it used. Your
   cloned tags live in the **My tags** drawer.

Keep real spools (they carry a tag at each end) away from the reader — only one
tag at a time.

#### Which magic cards work

Based on the community [WriteTags guide](https://github.com/queengooborg/Bambu-Lab-RFID-Tag-Guide/blob/main/docs/WriteTags.md):

| Card | Status | What the app does |
|------|--------|-------------------|
| **Gen 4 FUID** (write-once UID) | ✅ Works (recommended) | `hf mf restore --force`. Block 0 can be written **once**, then the UID locks. |
| **Gen 4 UFUID** (sealable UID) | ✅ Works (recommended) | `hf mf cload`, then automatically runs the **seal** sequence so the AMS accepts it. |
| **Gen 2 CUID** | ⚠️ Unreliable | Still written with `restore`, but the app warns: the AMS can overwrite block 0 ("winky face") and brick the tag. |
| **Gen 1** | ❌ Not compatible | Blocked — the AMS rejects Gen 1 (0x40 unlock check). |
| **Gen 3** | ❔ Untested | Not auto-written. |

The most reliable place I have found for Gen 4 FUID tags is http://randware.us/.

The bottom bar badges each detected card (green = works, orange = unreliable, red
= not compatible). The `…` menu lets you force a specific method if detection is
wrong.

### Share genuine tags (contribute to the library)

When a **genuine** Bambu tag is on the reader, the bottom bar shows a
**Share tag** button. It adds the tag to a **Share queue** drawer:

1. Each tag is read in about **5 seconds** — the app derives the tag's keys from
   its UID, authenticates, and dumps it. As soon as it's captured, **you can
   remove the tag**.
2. Keep placing tags and hitting **Add the tag on the reader** to queue several.
3. For each, pick the **colour name** from the dropdown (existing colours for
   that material + type) or type a new one.
4. The drawer shows your **GitHub sign-in** status. With a token set (Settings),
   hit **Submit** to open **one pull request** with every queued tag.

The queue is saved to disk, so it survives quitting the app. A tag that isn't a
genuine Bambu tag simply won't read — there's no slow key-cracking fallback.

---

## Settings

- **Proxmark3 client** — path (blank = auto-detect) and a live found/not-found dot.
- **Reader** — watch for a card automatically, and how often (2–60 s).
- **Tag holder** — a `.3mf` template; **Print holder** opens a copy in Bambu
  Studio and copies the label to the clipboard (double-click the placeholder and
  paste).
- **GitHub** — a personal access token, stored in your login **Keychain**. A
  token with no scopes lifts the 60/hour browsing limit; to open pull requests,
  use a token that can fork public repos (classic `public_repo`, or fine-grained
  with Contents + Pull requests).

---

## How tag sharing works (the fast path)

Bambu tags are MIFARE Classic 1K cards whose sector keys are **derived from the
tag's UID** with HKDF-SHA256 and a published master key (the same scheme the
printer uses). This app computes those keys directly, so reading a genuine tag is
a quick authenticated dump — no brute-force key recovery. The derivation is
in `BambuKeys.swift`; it only works on Bambu filament tags.

---

## Staying up to date

- The app ships an index of every tag (names, UIDs, colours, dates — no dump
  data), so it opens instantly and works offline.
- On launch it compares the repo's current commit with the one the index was
  built from. If they match, nothing else is fetched.
- If the repo moved on, expanding a material finds new types, and selecting a
  type fetches that type's folder (finds new tags). Fetching per type matters:
  PLA alone is ~7 MB as one listing, past GitHub's truncation limit.
- A tag's dump and key are downloaded only when you write it, then cached under
  `~/.proxmark3/ui/`. The ↻ button in the bottom bar re-checks GitHub.

---

## Troubleshooting

- **"firmware too big for 256KB"** — flash the device: `pm3-flash-all` (see
  above). On a Proxmark3 Easy, install the generic build first.
- **Client/firmware version mismatch** — `proxmark3 --version` and the device's
  `hw version` must match; re-run `pm3-flash-all` after a client update.
- **"Cannot index window tabs… missing main bundle identifier"** — you ran the
  bare binary. Run `FilamentTags.app` (what `build-app.sh` produces).
- **Nothing on the reader** — only one tag at a time; lay it flat and centred on
  the HF antenna.
- **Generic app icon after a rebuild** — macOS icon cache; move the app out of
  and back into its folder, or log out and in.
- Every proxmark command and its output is in **View log** (⌘⇧L) — the first
  place to look when a write or read fails.

---

## Project layout

| File | Purpose |
|------|---------|
| `install.sh` | One-shot setup: brew, Swift, proxmark3, build, install |
| `build-app.sh` | Builds the SwiftPM binary and wraps it as `FilamentTags.app` |
| `Sources/FilamentTags/AppModel.swift` | App state: browse, write→verify, share queue |
| `Sources/FilamentTags/ContentView.swift` | Sidebars, colour grid, bottom bar, My tags |
| `Sources/FilamentTags/ContributeView.swift` | The share-queue drawer + colour dropdown |
| `Sources/FilamentTags/BambuKeys.swift` | Derives a tag's keys from its UID (HKDF-SHA256) |
| `Sources/FilamentTags/Contribute.swift` | Reads tag metadata, builds the repo file set |
| `Sources/FilamentTags/GitHub.swift` | Freshness check, per-type lazy loading, sign-in |
| `Sources/FilamentTags/GitHubPR.swift` | Fork → branch → add files → open pull request |
| `Sources/FilamentTags/Commands.swift` | `hf mf` command strings and output parsing |
| `Sources/FilamentTags/Pm3.swift` | Finds the client and ports; runs commands |
| `Sources/FilamentTags/Library.swift` | Tag model, catalogue, sidebar/grid builders |
| `Sources/FilamentTags/WrittenLog.swift` | Which UIDs you've written |
| `Sources/FilamentTags/FilamentImport.swift` | Downloads and caches dumps and keys |
| `Sources/FilamentTags/Holder.swift` | Opens a holder template in Bambu Studio |
| `Sources/FilamentTags/Keychain.swift` | Stores the GitHub token in the Keychain |
| `Sources/FilamentTags/LogView.swift`, `Toast.swift` | Log window and toasts |
| `Sources/FilamentTags/Resources/index.json` | The built-in tag index |
| `Icon/` | App icon: source SVG, 1024px PNG, `.iconset`, `.icns` |

---

## Credits

Tag data from the community
[Bambu-Lab-RFID-Library](https://github.com/queengooborg/Bambu-Lab-RFID-Library),
and the key-derivation scheme from the
[Bambu-Research-Group RFID-Tag-Guide](https://github.com/Bambu-Research-Group/RFID-Tag-Guide).
Built on the [Iceman/RRG Proxmark3](https://github.com/RfidResearchGroup/proxmark3)
client.

## License

MIT — see [LICENSE](LICENSE).
