# Third-Party Licenses

**TheKids Transfer** is licensed under the MIT License (see [LICENSE](LICENSE)).

Prebuilt macOS application bundles distributed via GitHub Releases embed the following dynamically linked open-source libraries inside `TheKids Transfer.app/Contents/Frameworks/`:

## libmtp (LGPL-2.1-or-later)

- **Library:** `libmtp.9.dylib` (version 1.1.23 in v1.0.0 release)
- **License:** GNU Lesser General Public License v2.1 or later (`LGPL-2.1-or-later`)
- **Upstream Source:** https://github.com/libmtp/libmtp
- **License Text:** Shipped inside `TheKids Transfer.app/Contents/Resources/Licenses/libmtp-COPYING.txt` and at https://github.com/libmtp/libmtp/blob/master/COPYING

## libusb (LGPL-2.1-or-later)

- **Library:** `libusb-1.0.0.dylib` (version 1.0.30 in v1.0.0 release)
- **License:** GNU Lesser General Public License v2.1 or later (`LGPL-2.1-or-later`)
- **Upstream Source:** https://github.com/libusb/libusb
- **License Text:** Shipped inside `TheKids Transfer.app/Contents/Resources/Licenses/libusb-COPYING.txt` and at https://github.com/libusb/libusb/blob/master/COPYING

Both libraries are dynamically linked (unmodified upstream binaries built via Homebrew). Users may replace either `.dylib` inside `Contents/Frameworks/` with a compatible version and re-sign locally in accordance with the LGPL-2.1.
