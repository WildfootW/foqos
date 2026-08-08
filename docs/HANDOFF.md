# Carrying this fork to another machine

Cloning the repository is not enough. Three things live outside it, and without
any one of them you cannot build or install.

## 1. Signing material (contains a private key)

Keep it in a directory of its own, outside the repository. Move it between
machines **securely** — an encrypted drive, or an attachment in a password
manager. Never put it in git and never send it over a chat app: a leaked private
key means the certificate has to be revoked.

| File | What it is | Cost of losing it |
|---|---|---|
| `*.key` | Certificate private key | **Cannot be rebuilt.** Request a new certificate. |
| `*.p12` / `.p12.b64` | Certificate + private key, packaged | Same as above |
| `p12-password.txt` | Password for the above | Same as above |
| `AuthKey_*.p8` | App Store Connect API key | **Cannot be re-downloaded.** Revoke and reissue. |
| `development.cer` / `.pem` | Development certificate (public half) | Re-downloadable from the portal |
| `profiles.tar.gz.b64` | The five provisioning profiles | Regenerate with `create_profiles.py` |
| `asc.py`, `create_profiles.py`, `setup_identifiers.py` | Scripts driving the Apple APIs | Rewritable from this document |
| `build-imobiledevice.sh` | Builds libimobiledevice | Same as above |

**The GitHub secrets do not need to be set up again.** CI runs in the cloud, so
changing machines does not affect them.

## 2. A libimobiledevice built from source

The versions in Ubuntu's repositories (libimobiledevice 1.3.0, ideviceinstaller
1.1.1) are **too old to pair with iOS 26**. They stall on `Mux error -8` or die
part way through a transfer. Build the newer ones (1.4.0 / 1.2.0) instead:

```bash
sudo apt install -y autoconf automake libtool pkg-config \
                    libssl-dev libcurl4-openssl-dev libzip-dev
bash build-imobiledevice.sh   # installs into ~/.local
```

## 3. A USB path on the Windows side

**WSL's usbip cannot carry a 25 MB IPA.** The connection collapses part way
through the transfer, and this has nothing to do with whether the screen is
locked — that was tested and ruled out. What does work is letting Windows handle
the USB connection with Apple's own driver while WSL reaches it over TCP:

1. Install **Apple Devices** from the Microsoft Store (free).
2. Plug the iPhone into Windows. Do **not** run `usbipd attach` — leave the
   device with Windows.
3. In an administrator PowerShell:
   ```powershell
   netsh interface portproxy add v4tov4 listenport=27015 listenaddress=0.0.0.0 connectport=27015 connectaddress=127.0.0.1
   New-NetFirewallRule -DisplayName "usbmuxd for WSL" -Direction Inbound -LocalPort 27015 -Protocol TCP -Action Allow
   ```
4. Find the Windows address as WSL sees it: `ip route | grep default | awk '{print $3}'`

## Daily commands

```bash
# Environment. Needed in every new shell; worth putting in ~/.zshrc.
export PATH="$HOME/.local/bin:$PATH"
export LD_LIBRARY_PATH="$HOME/.local/lib:$LD_LIBRARY_PATH"
export USBMUXD_SOCKET_ADDRESS=<windows-ip>:27015

# Build in CI, roughly 10 minutes
gh workflow run build-ipa.yml --ref main
gh run list --workflow=build-ipa.yml --limit 1

# Download and install
gh run download <RUN_ID> -n foqos-ipa
ideviceinstaller install foqos.ipa

# Crash logs
idevicecrashreport -e -k ./crashes
```

**Build Check runs on every push**: it compiles, boots a simulator, launches the
app, watches for a crash, and uploads screenshots as the `simulator-smoke`
artifact. Read those to review the UI without installing anything.

After installing, **swipe the app away from the app switcher and reopen it** if
it was already running. iOS does not hot-swap a running app.

The Settings screen shows the version as `X.Y.Z (N)`, where `N` is the CI run
number. Without it every build of the same version looks identical once
installed, and "nothing seems to have changed" is indistinguishable from "the
install never landed".

## Known gaps

- **Schedules that cross midnight** (for example 8pm to 6am) have never been
  tested on a device. This is the one part of the blocking model with real
  technical uncertainty: whether iOS accepts a `DeviceActivitySchedule` with
  `intervalStart` 08:00 and `intervalEnd` 06:00 as spanning a day boundary. If
  it does not, it has to be split into two schedules.
- **Ten hardcoded references to `foqos.app`** — the `applinks` entry in the
  entitlements plus nine deep links in the widget — point at the original
  author's domain, which this fork does not own. Associated-domain validation
  cannot pass, so widget links may open Safari instead of the app. See
  [DISTRIBUTION-NOTES.md](DISTRIBUTION-NOTES.md).
- Four unbuilt unlock mechanisms are described in
  [IDEAS-unlock-mechanisms.md](IDEAS-unlock-mechanisms.md).

## Traps already paid for

- **SwiftData rejects `Set<enum>` and enums with associated values.** It asserts
  and crashes at runtime. Store that shape as a JSON `Data` blob behind a
  computed property.
- **This project defines its own `EmptyView`.** Write `SwiftUI.EmptyView` when
  you mean Apple's.
- **`xcodebuild`'s automatic signing does not work for this account.** It
  provisions through `developerservices2.apple.com`, which answers 403 for this
  API key — verified by calling it directly — even though the same key drives
  the App Store Connect API without trouble. Hence manual signing with profiles
  generated out of band.
- **The App Store Connect API has no Family Controls or App Group endpoints.**
  Both can only be configured in the web portal. Rebuilding identifiers means
  clicking through it by hand.
- **Bulk string replacement can eat its own anchors.** One replacement may
  consume the text a later one is looking for, and a miss is silent. Verify
  after any large rewrite.

## Renewing and adding devices

Re-run Build IPA before the certificate expires; the secrets are still valid.

When changing phones or adding a device: register the UDID in the developer
portal, run `create_profiles.py`, repackage and upload the
`PROVISIONING_PROFILES_TAR_BASE64` secret, then rebuild.
