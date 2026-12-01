# TheKids Transfer

A friendly, Finder-style macOS app built for **TheKids OS** parents to browse tablet storage and copy books, movies, music, and photos over a single USB cable — safely and without hassle.

![TheKids Transfer browsing Books on a Redmi Pad 2 running TheKids OS](docs/screenshot.png)

## Highlights

- **One-cable USB transfer** — Connects over native USB MTP with embedded `libmtp` and `libusb` (zero Homebrew, Xcode, or command-line setup required for parents), with an optional USB-only ADB fallback for provisioned/developer tablets.
- **Built for ReadMe books** — Drag and drop `.pdf`, `.epub`, or `.cbz` books (or entire series folders) straight into **Books** or click **Add Books**. ReadMe automatically scans on resume and surfaces newly transferred books in the **New** category.
- **Safe storage only** — Automatically hides Android/MIUI/OEM system folders (`Android`, `MIUI`, `LOST.DIR`, dotfiles, caches, `.apk`/`.db`/`.part` files), skips macOS `.DS_Store` / `._*` junk on copy, and protects core tablet folders (`Books`, `Movies`, `Music`, `Pictures`, `Documents`, `Download`, `DCIM`, `Audiobooks`) from accidental deletion.
- **Crash-safe transfers** — Uploads stage through hidden `.part` temp files and atomic renames (preserving existing files on cancel or unplug); downloads stage into exclusive temp files before atomic replacement, reject directory collisions, set clean `0644` permissions, and preserve modification timestamps.
- **Two-way copy** — Drag files from Finder into the main window or directly onto any sidebar folder, and copy photos or folders from the tablet back to your Mac with byte-accurate progress and instant cancellation.
- **Guided USB setup** — Detects plugged-in tablets even in *Charging only* mode, while locked, or while another Mac app (such as Android File Transfer or Image Capture) is holding the USB interface, and displays tailored step-by-step instructions.

---

## Parent Guide: Install & Copy Files

### 1. Download & Install

- **Apple Silicon Macs (M1, M2, M3, M4 — macOS 14+):**
  1. Download **`TheKidsTransfer-1.0.0-arm64.dmg`** from [GitHub Releases](https://github.com/1905/thekidsos-transfer/releases/latest).
  2. Open the `.dmg` and drag **TheKids Transfer** into **Applications**.
  3. **First launch:** Because this open-source app is ad-hoc signed (not Apple-notarized yet), **Control-click (right-click)** **TheKids Transfer** in **Applications** and choose **Open** — or open **System Settings → Privacy & Security → Open Anyway**.
- **Intel Macs (x86_64 — macOS 14+):** Prebuilt DMGs are currently Apple Silicon (`arm64`) only; Intel Mac users can build a standalone local bundle in one command using [Build from Source](#build-from-source-developers) below.

### 2. Connect Your TheKids Tablet via USB

> **Before plugging in:** Quit **Android File Transfer**, **OpenMTP**, **Image Capture**, or **Preview** if open — macOS only allows one app at a time to talk to a tablet over USB MTP.

> **Why is "File transfer" needed?** Android always connects over USB in **Charging only (No data transfer)** mode by default for security — neither macOS nor an app can expose tablet storage until you pick **File transfers** on the tablet. Because TheKids OS **Kid lock** hides the Android notification shade, you briefly unlock Kid lock first. *(Developer note: if USB debugging is enabled and `adb` is installed on your Mac, TheKids Transfer connects automatically via USB ADB without Step 3.)*

1. Plug your tablet into your Mac with a **USB data cable** and open **TheKids Transfer**.
2. On the tablet:
   1. **Open Parents mode:** Tap the **gear icon (⚙️)** in the bottom-right corner *(or **Parents** on the screen-time lock screen)* and enter your **Parent PIN**.
   2. **Unlock Kid lock temporarily:** Open the **Tablet** tab (bottom-right) and tap **Unlock tablet** under **Kid lock**. Keep the screen awake on the Parents screen while copying.
   3. **Turn on File transfer:**
      - Swipe down **twice from the top-left edge** of the screen *(the first swipe reveals the status bar from fullscreen; the second opens Notifications — avoid the top-right corner, which opens Control Center instead)*.
      - Find the **Android System** notification (`Charging this device via USB` → **Tap for more options.** — if the group is collapsed, tap it once to expand).
      - In **Use USB for**, choose **File transfers/Android Auto**.

| 1. Tablet → Unlock tablet | 2. Swipe down twice (top-left) → tap USB notification | 3. Pick File transfers/Android Auto |
| :---: | :---: | :---: |
| ![Tap Unlock tablet under Kid lock in Parents → Tablet](docs/usb-step-1-unlock.png) | ![Swipe down twice from top-left and tap Android System USB notification](docs/usb-step-2-notification.png) | ![Select File transfers/Android Auto in Use USB for dialog](docs/usb-step-3-file-transfer.png) |

3. **TheKids Transfer** connects automatically and opens your tablet's **Books** folder.

> **When you finish:** Unplug the USB cable and tap **Done** *(or **Lock now**)* on the tablet to re-enable **Kid lock**.

### 3. Add Books for ReadMe

- Click **Add Books** (`⌘B`) or drag `.pdf`, `.epub`, or `.cbz` files (or whole series folders) from Finder into **Books**.
- Unplug the tablet and open **ReadMe** — newly transferred books are automatically detected and appear in the **New** tab.

---

## Keyboard Shortcuts

| Action | Shortcut |
|---|---|
| Add Books to ReadMe… | `⌘B` |
| Copy Files to Tablet… | `⌘O` |
| New Folder… | `⇧⌘N` |
| Refresh folder | `⌘R` |
| Go to Parent Folder | `⌘↑` |
| Copy Selected to Mac… | `⇧⌘D` |
| Delete Selected… | `⌘⌫` |

---

## Safe Storage Rules

| Behavior | What TheKids Transfer does |
|---|---|
| **Hidden system & OEM folders** | Hides `Android`, `MIUI`, `LOST.DIR`, `Xiaomi`, `ColorOS`, `TWRP`, `cache`, `logs`, reverse-DNS cache folders (`com.*`, `org.*`, `net.*`), and all dotfiles (`.Trash`, `.thumbnails`, `.nomedia`, etc.). |
| **Hidden junk & unsafe files** | Hides `.DS_Store`, `._*`, `Thumbs.db`, `__MACOSX`, `.part`, `.tmp`, `.db*`, `.apk`, and root debug `.xml`/`.log` dumps — and skips them automatically on upload so copied items never vanish. |
| **Protected root folders** | Blocks deleting `Books`, `Movies`, `Music`, `Pictures`, `Documents`, `Download`, `DCIM`, `Audiobooks`, `Podcasts`, and `Recordings`. |
| **Non-destructive transfers** | Never deletes an existing tablet or Mac file before a replacement copy finishes; rejects Mac directory collisions instead of overwriting folders. |

---

## Build from Source (Developers)

Requirements: macOS 14+, Xcode 16+, Homebrew (`libmtp`, `xcodegen`).

```bash
brew install libmtp xcodegen
git clone https://github.com/1905/thekidsos-transfer.git
cd thekidsos-transfer

# Generate Xcode project & run unit tests (no tablet required)
xcodegen generate
xcodebuild -project TheKidsTransfer.xcodeproj -scheme TheKidsTransfer \
  CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO test

# Optional: run live USB MTP + ADB round-trip hardware tests against a connected tablet
TEST_RUNNER_THEKIDS_LIVE_HARDWARE_TEST=1 \
xcodebuild -project TheKidsTransfer.xcodeproj -scheme TheKidsTransfer \
  CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO test

# Build standalone .app (embedded libmtp + libusb + licenses) and .dmg
./scripts/build-release.sh 1.0.0
```

`scripts/build-release.sh` embeds `libmtp.9.dylib` and `libusb-1.0.0.dylib` inside `Contents/Frameworks/`, rewrites install names to `@rpath` / `@loader_path`, verifies zero external `/opt/homebrew` or `/usr/local` references and macOS deployment target `<= 14.0`, bundles MIT + LGPL-2.1 license notices in `Contents/Resources/Licenses/`, signs inside-out with `codesign --verify --deep --strict`, and packages `dist/TheKidsTransfer-<version>-<arch>.dmg`.

---

## License

- **TheKids Transfer** source code: [MIT License](LICENSE)
- **Bundled third-party libraries** (`libmtp`, `libusb` inside prebuilt `.app`/`.dmg` releases): GNU Lesser General Public License v2.1 or later (`LGPL-2.1-or-later`). See [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).
