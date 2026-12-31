# Fanner

A macOS menu bar app for monitoring temperatures and controlling fan speeds. Supports Apple silicon and Intel Macs running macOS 13 Ventura or later.

![Fanner dashboard showing fan speeds and temperature history](.github/assets/dashboard.png)

## Install

```sh
brew install --cask hwajin-me/tap/fanner
```

[Downloads and release notes](https://github.com/hwajin-me/homebrew-tap)

## Dashboard

See live RPM and available CPU, GPU, and battery temperatures. Compare temperatures with fan targets over the last 24 hours. Switch individual fans between Auto and Manual, or link their speed adjustments. Manual speeds and profiles require the fan helper.

## Profiles and rules

Pin a profile or let Fanner pick one automatically. A profile can hand cooling back to macOS, set a fixed speed, or run temperature rules.

![Profile selection, conditions, and temperature rules](.github/assets/profiles-rules.png)

### Automatic switching

Match profiles by Mac, power source, battery level, Low Power Mode, lid position, display sleep, Wi-Fi, or location.

![Profile conditions for power, battery, Wi-Fi, and location](.github/assets/profile-conditions.png)

### Fan curves

Set a temperature threshold or plot a curve with up to eight points. Drag the points or enter values in the table. Choose linear or stepped transitions.

![Fan curve graph and editable temperature and speed points](.github/assets/fan-curve.png)

### Fan response

Adjust how quickly fans speed up and slow down. Set a cooling delay to reduce speed changes around a threshold.

![Fan response controls for speed changes and cooling delay](.github/assets/fan-response.png)

## Menu bar

Choose the fan icon, animation, and readings shown in the menu bar. Open its menu to switch profiles, choose a manual speed, or reset fans to Auto.

![Menu bar appearance and reading controls](.github/assets/menu-bar.png)

## Settings

Sync profiles and preferences through iCloud Drive. Set whether Fanner starts at login and whether macOS takes over fan control during sleep.

![Startup, sleep behavior, iCloud sync, and update settings](.github/assets/settings.png)

## Source

Open `Fanner.xcodeproj` in Xcode 26 or later and run the **Fanner** scheme.

Based on [Fanny MacOS FanControl](https://github.com/ShahzaibAli02/Fanny-MacOs-FanControl). [MIT License](LICENSE).
