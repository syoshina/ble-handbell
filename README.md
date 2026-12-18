# BLE Handbell

*Wireless Orchestra — Christmas Edition*

**Turn Bluetooth signals into music.**

[日本語](README.ja.md)

Turn your iPhone into a musical instrument. Bluetooth Low Energy (BLE) signal strength selects the note. Shake the phone to ring a bell, or move around to change a sustained theremin tone. The interface is in Japanese. Try Mock Mode without a transmitter.

| Five notes | One octave |
| :---: | :---: |
| <img src="docs/screenshots/five-notes.png" width="300" alt="Five notes — Handbell keyboard with F4 selected and live RSSI chart"> | <img src="docs/screenshots/octave.png" width="300" alt="One octave — Handbell keyboard with C4 selected and live RSSI chart"> |

## Signal path

```text
BLE (iBeacon) → Core Location ───────┐
Mock slider ─────────────────────────┴→ RSSI → exponential moving average → note thresholds
                                          ↓                                ↓
                                    chart / CSV                  note with hysteresis
Core Motion → shake gate ───────────────────────────────────────→ handbell / sustained theremin → speaker
```

The shake gate triggers only the bell. Stronger readings (less negative dBm) select higher notes. Hysteresis keeps small fluctuations near a boundary from repeatedly switching notes. Processing and sound synthesis run on the phone. RSSI varies with reflections, grip and body position and cannot reliably measure distance.

## Install on iPhone

1. Use a Mac with Xcode supporting your phone's OS, an iPhone running iOS 16 or later and an Apple Account. Open **WirelessOrchestra.xcodeproj**. Add your account in Xcode Settings → Accounts.
2. Select the WirelessOrchestra target → Signing & Capabilities. Enable automatic signing, choose your team and replace the example bundle ID with a unique reverse-DNS identifier. Keep changes local. Alternatively set DEVELOPMENT_TEAM and PRODUCT_BUNDLE_IDENTIFIER in the ignored App/Local.xcconfig.
3. Connect and unlock the phone, trust the Mac, enable Developer Mode under Privacy & Security if requested and restart as prompted. Select the phone and run the WirelessOrchestra scheme with ⌘R.
4. A free Personal Team is for personal testing. Expect device and app limits and short-lived provisioning. Rebuild and reinstall when it expires. Check [Apple membership details](https://developer.apple.com/support/compare-memberships/) for current terms.

## First performance

Leave **Mock Mode** on (default). No transmitter is required. Tap 測定開始 if stopped. Move the slider and watch the raw and smoothed RSSI chart. Choose ドレミファソ (C4–G4, five notes) or オクターブ (C4–C5, eight notes). In ハンドベル shake gently or tap ベルを鳴らす（疑似シェイク） in Mock Mode. テルミン sustains the selected note as the signal changes.

## Play with a BLE beacon

Use a transmitter from any vendor that advertises in iBeacon format. Other BLE advertisement formats are unsupported.

1. Enable iBeacon advertising and look up the UUID, Major and Minor. Use a distinct combination for each transmitter.
2. Enable Bluetooth and Location Services on the phone. Tap 測定停止 and disable Mock Mode.
3. Enter the matching UUID, Major and Minor (each number 0–65535), then tap 測定開始. Allow location while using the app, Bluetooth and motion as prompted. Keep the app foregrounded and check that RSSI updates. The phone remembers the identifiers. Hide them in screenshots.

### Example with a Meraki AP

This independent project is neither supplied nor endorsed by Cisco or Meraki.

Use a Meraki MR that supports iBeacon advertising and an authorized Dashboard account. In the intended network open Wireless → Configure → IoT Radio Settings. Enable Beaconing → Advertising, set your own iBeacon UUID, select Unique for Major/Minor Assignment and save. Read the assigned pair for one AP and enter it with the UUID in step 3 above. Menu names may vary.

## Tune and record

Select the scale before calibrating. Profiles are stored separately per scale.

- **Quick** measures the far point first, then the near point for about ten seconds each. Valid medians define evenly spaced bands. Try −70 and −35 dBm in Mock Mode.
- **Precise** samples each note position. Review overlap, reposition if necessary and apply the proposed boundaries.
- **Manual** lets you edit increasing boundaries and save them directly.

In 測定記録とCSV tap 記録開始, play, then 記録停止 → CSVを共有 before quitting. Inspect signal, shake and sound events locally before sharing.

## Evidence and limits

The development build demonstrated continuous RSSI readings from a Meraki AP and graph updates on iPhone, mock input, simulated and physical bell triggers (eight-note mode), pitch changes with actual RSSI and BLE CSV events. Full note separation, sustained performance, calibration persistence and theremin behavior still need device checks.

The clean copy passed 17 Mac tests (run `swift test` from the root) and an unsigned generic iOS build with Xcode 27.2. Simulator execution, signing with another account and installation of this copy remain unverified.

Transmitters from other vendors have not been tested.

## License

[MIT](LICENSE)
