# From nothing: building and installing Foqos without a Mac

This guide assumes you have no Mac, run Windows with WSL2, and have never built
an iOS app. All compilation happens on GitHub Actions' cloud macOS runners; your
own machine only handles configuration and installation.

## 0. Prerequisites

- **A paid Apple Developer Program account** (US$99/year,
  <https://developer.apple.com/programs/enroll/>). Screen Time (Family Controls)
  and NFC entitlements are not available to free accounts, so this cost cannot
  be avoided. Enrolment review usually takes a few hours to two days.
- **An iPhone**, ideally on iOS 18.5 or later — that is the minimum for the
  shield configuration extension. The app works below it, but a blocked app
  shows the system default screen instead of the custom one. NFC support is
  needed for the NFC flows (iPhone 7 and later).
- **NFC tags**, if you want NFC unlocking: blank NTAG213 or NTAG215, a few
  dollars each. Not needed if you only use QR codes.
- **Your own fork of this repository.** Keep it **public** and the macOS runners
  are free; private repositories bill macOS minutes at 10× and the allowance
  disappears quickly.

## 1. Find your Team ID

Sign in at <https://developer.apple.com/account>. The **Team ID** — ten
alphanumeric characters, for example `AB12CD34EF` — is in the top right corner
and on the Membership details page.

## 2. Register the iPhone's UDID

Development builds only install on devices that are already registered, and this
**must be done before building**.

To read the UDID from WSL, first connect the iPhone as described in section 7:

```bash
sudo apt install libimobiledevice-utils
idevicepair pair        # tap Trust on the iPhone
ideviceinfo -k UniqueDeviceID
```

Alternatively, install iTunes on Windows, select the device, and click the
Serial Number field to cycle it to the UDID.

Then go to <https://developer.apple.com/account/resources/devices/list>, press
**+**, choose iOS, and paste the UDID with any name you like.

## 3. Generate a development certificate (.p12), entirely in WSL

```bash
# Private key and CSR. The -subj values are arbitrary; use your own email.
openssl genrsa -out foqos-dev.key 2048
openssl req -new -key foqos-dev.key -out foqos-dev.csr \
  -subj "/emailAddress=you@example.com/CN=Foqos Dev/C=TW"
```

Go to <https://developer.apple.com/account/resources/certificates/list>, press
**+**, choose **Apple Development**, upload `foqos-dev.csr`, and download
`development.cer`.

```bash
# Combine into a .p12. You will be asked for a password; write it down.
openssl x509 -in development.cer -inform DER -out foqos-dev.pem
openssl pkcs12 -export -inkey foqos-dev.key -in foqos-dev.pem -out foqos-dev.p12

# Base64 for the GitHub secret
base64 -w0 foqos-dev.p12 > foqos-dev.p12.b64
```

## 4. Create an App Store Connect API key

Go to <https://appstoreconnect.apple.com> → Users and Access → **Integrations** →
App Store Connect API → **+**:

- Choose **Admin** access. For a one-person account this is the least trouble.
- Note the **Key ID** and the **Issuer ID** shown at the top of the page.
- Download `AuthKey_XXXXXXXX.p8`. **It can only be downloaded once.**

This key lets the cloud build create and update App IDs, App Groups and
provisioning profiles without clicking through the portal.

## 5. Configure the GitHub repository

In your fork: Settings → Secrets and variables → Actions.

**Variables:**

| Name | Value |
|---|---|
| `APPLE_TEAM_ID` | The Team ID from step 1 |
| `BUNDLE_PREFIX` | Your own bundle prefix. Optional; the workflow has a default. |

**Secrets:**

| Name | Value |
|---|---|
| `ASC_KEY_ID` | API Key ID |
| `ASC_ISSUER_ID` | Issuer ID |
| `ASC_API_KEY_P8` | Full text contents of `AuthKey_XXXX.p8` |
| `CERT_P12_BASE64` | Contents of `foqos-dev.p12.b64` |
| `CERT_P12_PASSWORD` | Password of the .p12 |

> **Why the bundle ID has to change:** the original author's
> `dev.ambitionsoftware.foqos` is registered to their team and shipped on the App
> Store, so another team cannot use it. CI runs
> `scripts/configure-signing.sh` before building to rewrite the identifiers to
> yours.

## 6. Build in the cloud

1. After pushing, the **Build Check** workflow runs automatically — a simulator
   build with no signing — confirming the code still compiles.
2. Actions → **Build IPA** → Run workflow. Roughly 15–25 minutes.
3. On success, download `foqos-ipa` from that run's **Artifacts** and unzip it to
   get the `.ipa`.

The first Build IPA run registers the App IDs and App Group in your account. If
that fails on permissions, create them by hand in the portal — five App IDs and
one App Group, with the exact names in the workflow log or at the end of
`scripts/configure-signing.sh`. Tick Family Controls (Development) and App Groups
on the App IDs, and NFC Tag Reading on the main app.

## 7. Install the IPA from WSL

One-time Windows setup, in an administrator PowerShell:

```powershell
winget install usbipd
```

With the iPhone connected by cable:

```powershell
usbipd list                # find the Apple iPhone BUSID
usbipd bind --busid <BUSID>
usbipd attach --wsl --busid <BUSID>
```

Then in WSL:

```bash
sudo apt install usbmuxd libimobiledevice-utils ideviceinstaller
sudo usbmuxd            # if it did not start on its own
idevicepair pair        # tap Trust on the iPhone
ideviceinstaller -i foqos.ipa
```

> If the transfer collapses part way through, the packaged usbip path cannot
> carry the IPA. See [HANDOFF.md](HANDOFF.md) for the Windows-side USB route that
> works.

Then, on the iPhone:

1. **Settings → General → VPN & Device Management**: trust your developer
   certificate, if prompted.
2. **Settings → Privacy & Security → Developer Mode**: turn it on and reboot.
   The switch only appears once a development build is installed.
3. Open Foqos and grant **Screen Time permission**.

Apps signed with a development certificate last a year. Re-run Build IPA and
reinstall before expiry.

## 8. Using the daily usage limit

1. Create a profile in Foqos and pick the apps to manage (Instagram and YouTube
   as one group, say).
2. In the profile's **Physical Unlocks** section, register an NFC tag or QR code.
   The QR code can encode anything; scan it once to register, then print it and
   put it somewhere inconvenient.
3. In the **Daily Usage Limit** section on the same screen, turn the switch on
   and choose the daily allowance in minutes and the unlock length (5 minutes by
   default). Save.
4. No session needs to be started by hand after that. Once the group has been
   used for the allowance, it locks, and the **Daily Limits** card on the home
   screen shows the locked state.
5. To get in while locked: open Foqos → Daily Limits card → **Scan** → scan the
   registered tag or code. That grants 5 minutes, after which it locks again.
   There is no limit on the number of scans.
6. The allowance resets at midnight. Several profiles can each have their own and
   run at the same time.

## 9. Known limitations

- Apple's usage detection (DeviceActivity) can lag by one to several minutes; it
  is not second-accurate. After a reboot, opening Foqos once is sometimes needed
  to resynchronise the schedules.
- Re-locking at the end of an unlock window is triggered by the same system
  scheduler and can also be slightly late.
- Profiles in Allow Mode — where only the selected apps are permitted — do not
  support the daily limit.
- Changing the device date bypasses the daily reset. This feature exists to
  interrupt your own habits, not to resist an attacker.

## 10. When something breaks

- **Build Check fails**: a Swift compile error. The log has the line.
- **Build IPA fails at the archive step**: almost always signing or identifiers.
  Look for `error:` lines in the log. The usual causes are App IDs that do not
  exist yet (section 6) or a device UDID that was never registered.
- **`ideviceinstaller` reports `ApplicationVerificationFailed`**: the certificate
  or profile does not cover this device. Confirm the UDID is registered, then
  re-run Build IPA.
- **The app opens but blocks nothing**: confirm Screen Time permission was
  granted, then open the profile and save it once more.
