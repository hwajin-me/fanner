<img src="app_icon.png" width="96" height="96" alt="">

# Fanner for macOS

Monitor fan speeds and temperatures from the menu bar. Let macOS manage cooling, set a speed by hand, or switch between fan curves as your Mac moves between battery and external power.

**macOS 13 Ventura or later** · **Apple silicon and Intel**

## Install and update

Install Fanner with Homebrew.

```sh
brew tap hwajin-me/tap
brew install --cask hwajin-me/tap/fanner
```

Run `brew update` and `brew upgrade --cask --greedy fanner` to update. If you installed the former cask, first run `brew uninstall --cask fanny-fan-control` without `--zap` to keep preferences.

## First run

- Check the dashboard for temperatures and fan speeds. Available readings depend on the Mac. Fanless models have no adjustable fans.
- Start with macOS managing cooling. Manual speeds and curves require the privileged helper. If authorization fails, leave control with macOS and report the model and build number.
- Choose **Reset All to Auto** before leaving a control test. Closing the window or pressing ⌘Q leaves Fanner in the menu bar. To exit, choose **Quit** there. The **Keep fan speeds when quitting** setting can leave manual or profile targets active after exit.

Fanner uses new local preferences. Optional iCloud sync retains the previous folder so Macs using the same account can share settings. See [iCloud settings](#icloud-settings) before enabling it.

## Menus and shortcuts

- Open the **Fans** menu while the app is active, or click the menu bar icon from another app. Both menus let you switch profiles, choose a manual speed, and return all fans to automatic control.
- Click a temperature or fan reading in the menu bar dropdown to open the dashboard.
| Shortcut | Opens | What you can do |
| --- | --- | --- |
| ⌘1 | Dashboard | See live RPM, available CPU, GPU and battery temperatures, and up to 24 hours of temperature and fan target history. |
| ⌘2 | Profiles & Rules | Create fan curves, set conditions, or pin a profile. |
| ⌘3 | Menu Bar | Choose an icon, animation, color, fans, speed format and temperature readings. |
| ⌘, | Settings | Configure iCloud sync and startup behavior. |

![Dashboard with live fan speeds and temperature history](screenshot.png)

## Choose how to control the fans

| Goal | Steps |
| --- | --- |
| Let macOS decide | Choose **Reset All to Auto**. For a profile that hands control back to macOS, choose **Managed by macOS**. |
| Set a temporary speed | Open **Manual** in either menu and choose 20%, 40%, 50%, 80% or 100%. These presets apply to all fans and turn off profile control. Use the dashboard to adjust fans individually or link them. |
| Follow a temperature curve | In **Profiles & Rules**, add a fan curve, choose the sensor, and drag points or enter exact values in the table. Enable **Control fans with profiles**. |
| Switch automatically | Set conditions for power source, lid position, display sleep, battery level, Low Power Mode, Wi-Fi network or location. Choose **Automatic** in the profile picker to remove a manual pin. |
| Different profiles on each Mac | With iCloud sync, set a profile's **Mac** condition to this Mac or another one. It applies only there; profiles for **Any Mac** apply everywhere. Each Mac's computer name is stored in `Fan Control/Macs/` in iCloud Drive. |
| Quiet fans during sleep | **Automatic fan speed during sleep** in Settings is on by default: macOS controls the fans while the Mac sleeps, and profiles or manual speeds resume on wake. For a different setting while only the display sleeps, add a profile with **Display sleep: Display asleep**. |

While a profile controls the fans, they run at least at 50% from 80 °C, rising to full speed at 90 °C, whatever the profile asks for.

While any fan is manual, a watchdog in the helper tool returns the fans to macOS if the CPU or GPU stays at 97 °C or above and a manual fan runs below its maximum. It works even when Fanner is not running.

Manual percentages describe the range between each fan’s minimum and maximum RPM. For example, 50% on a fan with a 2,000–6,000 RPM range targets 4,000 RPM.

### Curves and rules

A curve can use smooth or stepped transitions between up to eight points. Drag points to shape it. Double-click or right-click the graph to add a point, and press Delete or right-click a point to remove it. Below the first point, macOS controls the fans. For a single threshold, add a rule such as “When the CPU reaches 75 °C, request 80%.” Choose whether the highest speed or the first matching rule wins. Requests of 90% or more take priority and apply immediately.

If fans repeatedly speed up and slow down around a threshold, adjust the cooling confirmation time or the fall rate. The history chart lets you compare the requested speed against temperatures.

<details>
<summary>Fan curve editor</summary>

![Fan curve editor with graph and table](screenshot1.png)

</details>

### Menu bar appearance

Display speeds as RPM, compact numbers, or percentages. Choose a fan, the Tahoe fan with swept blades in a ring, a ring, dot, or ringed dot, or show just the readings. Animation pauses on battery by default.

<details>
<summary>Menu bar options</summary>

![Menu bar appearance and reading options](screenshot2.png)

</details>

### Linked speed adjustments

**Sync All Fans Together** uses the same percentage of each fan’s adjustable range. For example, 50% is halfway between that fan’s minimum and maximum RPM. Turning on sync while all fans are under manual control aligns them to the highest existing target percentage. Automatic fans remain automatic until you choose Manual. Loading the preference from iCloud does not issue a speed command.

### Hardware and automatic profiles

The dashboard follows hardware readings. A Mac mini or Mac Studio shows the available fans and sensors without a battery placeholder. On a fanless Mac, available temperatures and their history remain visible without fan controls. Unreadable fan data is reported separately.

Under **Profiles & Rules**, edit a non-default profile. Enter the exact Wi-Fi name or use **Check Wi-Fi**, then choose the detected network. To set a radius of 100 m to 5 km, choose **Find my location → Save this place**. Allow Location Services on each Mac. In **Automatic**, all conditions on a profile must match. An unavailable network or missing, stale or imprecise location cannot satisfy its condition. Pinning a profile overrides conditions.

### iCloud settings

Enable **Settings → Sync settings with iCloud** on each Mac. The readable JSON document at `iCloud Drive/Fan Control/Settings.json` includes **saved SSIDs, place coordinates and radii**, profiles, rules, pinned profile, response, linked fans, menu bar, chart, login, Dock and update preferences. Enable profile control separately on each Mac. A shared pin applies only on Macs eligible for that profile. Live readings, current location, sensor history and macOS permissions stay local. When a shared login preference differs, choose **Apply on this Mac** in Settings to change local registration. macOS may require approval.

Update all Macs before editing shared settings. Fanner reads older documents and writes version 3, or version 4 when a profile is limited to one Mac. The shared file is limited to 1 MB. If an edit exceeds the limit, Fanner keeps the previous file and reports an error. Reduce the number of profiles or rules before retrying.

## Uninstall

Choose **Reset All to Auto**, quit from the menu bar, and remove Fanner from Applications. Removing the app leaves shared iCloud settings intact. If a local build installed a privileged helper, see [helper cleanup](SECURITY.md#helper-cleanup).

## Build and test

Open `Fanner.xcodeproj` in Xcode 26 or later. Select **Fanner** and **My Mac**. Use ⌘R to run, ⌘U to test, or Product → Archive for a Release build. The app embeds `smc-helper` automatically. The separate `thermal-load` scheme builds the optional load generator.

Edit `Config/Version.xcconfig` for the app version and build number. For target or file membership changes, edit `project.yml`, run `xcodegen generate`, and commit the generated project and plist together. Normal builds use the checked-in project directly.

With full Xcode selected, run the test suite or build a local copy. For distribution, follow the [release guide](docs/RELEASING.md).

```sh
scripts/test.sh
SIGNING_IDENTITY=- ./build.sh
open Fanner.app
```

In the Xcode Test navigator, run `FannerTests → FanSpeedTests` to check slider commands and mode feedback separately. These tests record requested RPMs with synthetic fan readings. They never start the helper or change hardware settings.

The tests cover rules and profiles, sync, updates, sensor and fan status, power-aware polling, and menu layout. After the checks, run `.build/Xcode/Build/Products/Debug/menu-tests --benchmark` to compare cold and cached label formatting with synthetic readings.

The local packaging script produces a universal app and helper targeting macOS 13, plus a DMG or a fallback ZIP. It uses a Developer ID certificate when available and otherwise signs ad hoc. For a local Apple silicon build with ad hoc signing, run `ARCHS=arm64 SIGNING_IDENTITY=- ./build.sh`.

| Directory | Contents |
| --- | --- |
| `App/`, `Views/` | App lifecycle, menus, SwiftUI screens, iCloud sync and updates |
| `Models/`, `ViewModels/` | Profiles, curves, history and live control state |
| `Core/`, `Helper/` | SMC access, sensors, thermal response and the privileged fan helper |
| `Localization/`, `tools/` | Translations and test programs |

The app supports English, French, German, Korean, Simplified Chinese and Spanish. See the [localization guide](docs/LOCALIZATION.md), [release guide](docs/RELEASING.md) and [fork change record](docs/FORK_CHANGELOG.md).

[MIT License](LICENSE)

Published downloads, Homebrew versions and release notes are managed in the [central distribution repository](https://github.com/hwajin-me/homebrew-tap).
