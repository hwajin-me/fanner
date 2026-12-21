# Fork Change Record and Upstream Handoff Notes

This document records the changes made in the `feature/asymmetric-fan-response`
branch after the upstream base commit `60a57f3` (`Merge pull request #8 from
leornt/fix/autostart`). It is written for maintainers reviewing a future pull
request, not as a replacement for the main README.
# Fork Change Record and Upstream Handoff Notes

This document records the changes made in the `feature/asymmetric-fan-response`
branch after the upstream base commit `60a57f3` (`Merge pull request #8 from
leornt/fix/autostart`). It is written for maintainers reviewing a future pull
request, not as a replacement for the main README.


## 2.7.1

- Settings of the wrong type in the preferences file no longer crash iCloud sync; they are left out.
- Authorizing removes a helper copy left behind by an install that was stopped midway.
- Names of other Macs cannot contain control characters or text direction marks. This Mac's own name file is always read first.
- VoiceOver reads the menu bar reading together with the app's name. The disabled profile picker explains why, rules profiles describe the minimum fan speed, and long Mac names and values in other languages are no longer clipped.
- The list of known Macs is read once instead of on every redraw, and profile checks on every reading allocate nothing.


## 2.7.0

- While a profile controls the fans, they run at least at 50% from 80 °C, rising to full speed at 90 °C, whatever the profile asks for. A quiet profile, one synced from another Mac or one chosen by a Wi-Fi name can no longer hold the fans low while the chip heats up.
- Updates are installed only with a SHA-256 checksum from the release, in addition to the signature check.
- Authorizing keeps the current helper working until the new one is in place.
- Fan speed texts use the right format for 64-bit numbers; an unused text is removed.
- `scripts/test.sh` fails when the tests cover less than the recorded share of the fan logic (90.0%, minus a 2-point margin).


## 2.6.1

- **Control fans with profiles** is set on each Mac and no longer synced, so that one Mac can follow its profiles while another leaves the fans to macOS. The value is still written for Macs with older versions, which keep reading it.


## 2.6.0

- Profiles for one Mac: the new **Mac** condition limits a profile to this Mac or to another Mac that syncs, for example a closed-lid profile for a desk Mac and a battery profile for a MacBook. Other Macs keep it in their list but never use it, and a pin for it on one Mac means automatic on the others.
- Each Mac is identified by a hash of its hardware UUID, so a Mac moved with Migration Assistant gets its own identity. Every Mac writes its computer name to `Fan Control/Macs/` in iCloud Drive, so that the others can show it.
- Settings with a profile for one Mac use sync version 4; Macs with an older version stop syncing until they are updated. Without such a profile they keep syncing.


## 2.5.5

- A fan curve with more than 64 points, which only an edited settings file can contain, is not used.


## 2.5.4

- The helper's watchdog no longer inherits resource limits, blocked signals or open files from whoever ran the helper, so that a CPU time limit cannot end it.
- The helper clears the whole environment when it runs with privileges; removing entries one by one could leave some.
- When an update has replaced the app but the quit is cancelled, a later quit no longer reopens it.
- Settings in iCloud Drive are read only from a regular file, and never more than 1 MB.
- The helper tool changed, so Fanner asks for authorization once more after the update.


## 2.5.3

- Internal: the view model and the menu bar controller run on the main actor, so the compiler checks that their state is only changed on the main thread. Fan behavior is unchanged.


## 2.5.2

- Internal: the fan control state is grouped into profile control, manual control and sleep, each with its own tests. Fan behavior is unchanged.


## 2.5.1

- Authorizing removes the privileges of earlier helper versions from the files themselves, so that a hard link to one cannot keep them.
- The watchdog becomes fully root before it starts, so that the user who ran the helper cannot stop it. After failed sensor readings it keeps trying, less often, instead of ending.
- The helper clears the caller's environment and groups when it runs with privileges, and keeps the watchdog lock in /var/db.
- The helper tool changed, so Fanner asks for authorization once more after the update.


## 2.5.0

- The helper tool now starts a watchdog while any fan is manual. If the CPU or GPU stays at 97 °C or above for about six seconds while a manual fan runs below its maximum, the watchdog returns the fans to macOS. It also protects the Mac after Fanner quits with **Keep fan speeds when quitting**, and when another program runs the helper. It ends by itself once no fan is manual.
- The helper tool changed, so Fanner asks for authorization once more after the update.


## 2.4.2

- Before it asks for an administrator password, Fanner checks that its helper tool is signed by the same developer as the app. A changed app bundle can no longer get its own program installed with root privileges.
- Settings files in iCloud Drive larger than 1 MB are not read. Profiles that cannot be saved are logged.


## 2.4.1

- 32 texts, among them Wi-Fi and location conditions, unavailable sensor data and shared login preferences, are now translated into German, French, Spanish and Simplified Chinese. They appeared in English before.


## 2.4.0

- New in Settings: **Automatic fan speed during sleep**, on by default. Before the Mac sleeps, Fanner returns the fans to macOS. Profiles and manual speeds resume on wake, and nothing takes the fans back during a dark wake.
- New profile condition: **Display sleep** (any, display awake, display asleep), for a quieter or a system-managed profile while only the display sleeps.
- Manual fan speeds are now also checked while the displays sleep, so that a fan macOS took back is set again. Settings sync uses version 3; older versions stop syncing until they are updated, instead of ignoring the new condition.


## 2.3.12

- Linked fan sliders now clamp extreme inputs before rounding to a whole percent. Eight new Xcode tests cover speed requests, delayed readings and command failures.


## 2.3.11

- The shared Xcode project now builds the app and its helper, runs five test suites, and produces the universal release archive. Release checks verify the version, icons, translations and both CPU architectures before publication.

## 2.3.10

- The fans no longer stop when the GPU sensor that a rule follows goes quiet, which Apple Silicon does with an idle GPU. Another rule that still asks for a speed takes over while the CPU sensor works; otherwise the fans go back to macOS as before.

## 2.3.8

- **Keep fan speeds when quitting** lets fan commands that are under way finish first, so linked fans no longer end up half manual. After a failed command, or before an update whose helper needs a new authorization, the fans go back to macOS instead.
- Turning on a profile while the fans run faster than it asks now slows them down at the configured rate instead of at once.
- Switching profiles no longer returns the fans to macOS because a sensor of the previous profile stopped reporting.

## 2.3.7

- New in Settings: **Keep fan speeds when quitting**. On Apple Silicon, macOS stops the fans at moderate temperatures once it gets them back, for a minute or more. With this setting, quitting and updating leave the fans at their speed until Fan Control starts again, and it then continues with them.

## 2.3.6

- A new Tahoe fan style for the menu bar: swept blades turn inside a still ring, like the app icon. Choose it under **Menu Bar** › **Menu bar fan style**.

## 2.3.5

- Switching the last manual fan to Auto now hands control back to macOS completely. On Apple Silicon Macs that unlock fan control through Ftst, macOS could otherwise not take the fans back.
- If a fan command fails, the helper returns the other fans to macOS only when it can confirm that none of them is manual.
- After sleep, and whenever a fan changes from Auto to Manual again, Fan Control restores a manual fan that macOS took back.
- After updating, authorize fan adjustments once more because the helper changed.

## 2.3.4

- Fans no longer stop when you take manual control while a profile runs. Fan Control used to return the fans to macOS first, which stopped them for about 12 seconds. It now hands them over directly.
- On Apple Silicon, macOS can take a fan back for several seconds after Fan Control takes over. Fan Control now sends the command again at the first automatic reading in that window.
- If a command fails for one fan, only that fan returns to macOS. The others keep their manual speeds.
- Right-click the fan curve to add a point where you clicked. A beep tells you when a point does not fit.
- A new app icon in the style of macOS Tahoe.
- Reliability: settings from iCloud without profiles are ignored, a sudden rise to 95 °C is accepted at once, signed sensor values decode correctly, and quitting releases the fans even when a helper command hangs.
- Efficiency: power state is read every 10 seconds instead of with every sensor reading, and the history chart reads only the selected time range.
- After updating, authorize fan adjustments once more because the helper changed.

## 2.3.3

- Fixed a crash that could occur while reading temperatures when a GPU or battery sensor changed its value between two reads.
- The menu bar fan style setting now appears only in **Menu Bar** settings. The duplicate **Appearance** section has been removed from **Settings**.
- Fan Control now ignores out-of-range battery capacity and fan mode values instead of stopping.

## 2.3.2

- **Sync All Fans Together** now matches percentages across fans with different RPM ranges. Linking existing manual targets uses the highest target percentage. Automatic fans stay automatic until you select Manual.
- After a successful mode command, allow two seconds for the hardware to report the change. A confirmed late reading clears the warning. Command failures still appear immediately.
- Inspect history without rebuilding the chart on every pointer movement. On macOS 15 and later, each series renders as a single plot.

## 2.3.1

- Compare current RPM, mode and target speed in a single panel. Narrow windows stack the controls. The stationary ring shows actual speed relative to the fan’s maximum.
- In Manual mode, click the target RPM to choose Min, 20%, 50%, 80% or Max. The slider remains available for fine adjustments.
- Isolate RPM updates from the history chart and unchanged controls. In a synthetic test, 1,000 RPM changes produced zero parent dashboard notifications.

## 2.3.0

- Adapt the dashboard to available fans and sensors on notebooks, desktops and fanless Macs. Distinguish unavailable fan data from a reported count of zero.
- Replace the dashboard rotor with a stationary SF Symbol and linear gauge. Skip fan grid updates for temperature-only changes, avoid sorting ordered chart samples again and refresh the time axis after sleep.
- Handle slider adjustments that arrive without a drag-end event. Avoid a repeated IOKit allocation on Macs without a battery.
- Add exact Wi-Fi SSID and saved-place conditions with radii from 100 m to 5 km. Grant location access separately on each Mac. Missing readings cannot satisfy these conditions.
- Extend iCloud Drive sync to profile control, pinned profiles, linked fans, chart, Dock, update and login preferences. Apply login changes locally in Settings.

**Before syncing:** Update all Macs to 2.3.0. Older clients cannot read the new settings format. Saved Wi-Fi names and coordinates are readable in iCloud Drive’s `Fan Control/Settings.json`. Pinning a profile overrides automatic conditions on synced Macs. Live observations and permissions remain local.

## 2.2.5

- Reduce monitoring frequency on battery, in Low Power Mode and when the app is inactive. Keep the one-second interval for active control and pending writes.
- Publish one snapshot to live views when readings change. Skip hidden window updates and suspend menu drawing while displays sleep.
- Respect battery animation preferences in the menu bar preview. Add regression tests for power states, sleep, mode changes and duplicate readings.

## 2.2.4

- Fix a stale slider and target label after switching from Auto to Manual. Use the device target except during a slider drag.

## 2.2.3

- Replace spinning dashboard fans with static gauges and isolate fan cards from unrelated sensor changes.
- Show pending Auto and Manual selections per fan, verify the reported mode on completion and ignore stale callbacks. Keep profile release and hardware handoff checks in place.
- Cache chart data and use binary search for pointer inspection. Draw a bounded set of high and low points for long windows while keeping original records for inspection.
- Enable Swift optimization for the packaged app.

## 2.2.2

- Simplify the app icon to a single four-blade fan with a clear center and no outer ring.
- Reserve space for temperature and speed changes in the menu bar and settings preview.
- Hold readings and animation steady while navigating menus and submenus. Apply the latest readings and display options when the last menu closes.
- Reuse the width sample until preferences or fan limits change. Opening the menu alone no longer increases the sensor polling rate.
- Add layout checks for sensor availability, digit changes, speed formats and nested menus.

## 2.2.1

- Open the dashboard, profiles, and menu bar settings with Command-1, Command-2, and Command-3. The Fans menu and the status item share profile selection, manual speed presets, and automatic reset.
- The status menu shows available temperatures and fan speeds. Select a reading to open the dashboard. Check for updates from either menu.

- Calmer colours that follow the Apple Human Interface Guidelines: the fans and the status bar are neutral, charts and gauges use muted tints, and orange or red only mark heat. The app icon uses a muted blue.

## 2.2.0

- Fix: authorizing the helper failed with "Operation not permitted" in the notarized app, because macOS does not allow changes inside an installed app. The helper is now installed in `/Library/PrivilegedHelperTools`, and updates keep its authorization.
- Profiles, curves, response and menu bar settings can be synchronized between Macs through iCloud Drive (off by default).
- New layered app icon that follows the light, dark, tinted and clear icon styles of macOS.
- Safety: fans go back to macOS when the sensor that drives them disappears or when a speed could not be set completely. Quitting asks first if the fans cannot be released.
- Curve points and rules: a cancelled drag no longer blocks the editor, and drop targets are highlighted.
- Accessibility: Reduce Transparency, Increase Contrast, Reduce Motion, keyboard, and VoiceOver support. Completed translations.

## 2.1.0

- New interface with a sidebar, light and dark appearance, and Liquid Glass on macOS 26 and later. New app icon and fan artwork.
- Fan curves with up to eight points, edited on a graph or in a table. Curves of version 2.0 are converted.
- Rules can be reordered, duplicated, and evaluated as "highest speed" or "first in list".
- Profiles that switch by power source, lid, charge level, or Low Power Mode.
- Menu bar item with selectable icon, animation, color, and speed format.
- In-app updates, a Homebrew cask, and automated, notarized releases.
- Much lower energy use: sensors are read in the app instead of starting the helper every second, hidden windows are not redrawn, and history is saved every 10 minutes instead of every 30 seconds.
- Safety: fans return to macOS when the app quits, when it finds manual fans after a crash, and when sensors stop responding. At 95 °C every active rule or constant speed is raised to 100%. A small remaining request can no longer keep fans in manual mode.

## Submission

The integrated contribution is proposed upstream as
[pull request #13](https://github.com/ShahzaibAli02/Fanny-MacOs-FanControl/pull/13).
The accompanying reviewer-facing summary is kept in
[`docs/UPSTREAM_PULL_REQUEST.md`](UPSTREAM_PULL_REQUEST.md).

## Purpose and scope

This fork was tested on an Apple-silicon MacBook Pro with an M4 Pro. The work
addresses four practical areas:

1. safer and more stable automatic fan control;
2. reliable sensor presentation and history;
3. lower UI CPU use while retaining a live fan indicator; and
4. usability of the app bundle, Dock presence, menu-bar access, and resizing.
5. native macOS localization for the core interface.

It does **not** claim to reproduce Apple's private SMC fan curve. Apple does
not publish the M4 Pro's thresholds, sensor weights, or individual fan-to-zone
mapping. The app continues to use the SMC values that macOS exposes and always
offers a return to the system's automatic controller.

## Change inventory

| Area | Commits / status | Summary |
|---|---|---|
| Initial asymmetric rule response | `9821100` | Separate rise/fall time constants and an emergency bypass; superseded below by a slew-rate limiter. |
| Controlled test load | `92abb50` | Local, bounded CPU and Metal GPU stress-test utility. |
| Sensor reliability and app presence | `b2a2e5d` | Reject implausible sensor values; restore Dock icon and app activation. |
| Resizable layout | `b6bb6bc` | Let the window and cards use available width with a safe minimum size. |
| Monitoring/render CPU | `f365cdc`, `fc36392` | Removed continuous SwiftUI redraw paths and overlapping status reads. |
| Integration update | this contribution | Core Animation indicator, fixed one-second thermal polling, cooling hysteresis, target deadband, cooling confirmation, command-rate limiter, multi-series history, responsive UI, and native localization. |

The changes intentionally remain separable. A maintainer can review the
automatic-control work independently from the UI and packaging work.

## Native macOS localization (current working tree)

The app bundle now ships standard `Localizable.strings` resources for English,
French, German, Spanish, and Simplified Chinese. `build.sh` includes those
`.lproj` resource directories in the app bundle and declares the same locale
set in its `Info.plist`; macOS therefore selects the language using the user's
system language order or a per-app language choice in System Settings.

Static SwiftUI labels use normal framework localization. A small
`Core/Localization.swift` wrapper is used only for labels constructed at
runtime (for example, formatted menu-bar entries and dynamically selected
sensor names), so those strings receive the same native lookup and English
fallback. Translation maintenance instructions are in
[`docs/LOCALIZATION.md`](LOCALIZATION.md).

Only English and French have been manually verified in the running app.
German, Spanish, and Simplified Chinese are included but remain pending
in-app and native-speaker review; they must not be represented as validated
release translations.

## Automatic fan-control behaviour

### Existing rule resolution preserved

Rules select the highest requested speed across the enabled CPU, GPU, and
battery rules. Percentages are converted **per fan** from the current SMC range:

```text
target RPM = fan minimum RPM + percentage × (fan maximum RPM - fan minimum RPM)
```

`F<n>Mn` and `F<n>Mx` are refreshed from the SMC during status polling; no
one-time calibration database is introduced. When a rule no longer requests
speed, the controller ramps down before returning the fan(s) to macOS Auto.

### Replaced asymmetric response (`9821100`)

`9821100` initially added a first-order filter with separate rise/fall time
constants. It was useful for early tuning, but it made the actual change rate
depend on the size of a temperature step. It is retained in history for review,
but is replaced by the explicit command-rate limiter described below.

### Asymmetric bounded command rates (current working tree)

- **Rise command rate** defaults to **6% per second** and **fall command rate**
  defaults to **3% per second**; each is selectable from 0.5%/s to 10%/s.
- The first automatic demand is applied immediately as a conservative startup
  behaviour; subsequent increases and decreases obey their respective selected
  rate.
- A request of **90% or more** bypasses the rate limiter.

The values persist in `UserDefaults` under
`maximumCommandRiseRatePercentPerSecond` and
`maximumCommandFallRatePercentPerSecond`, and are exposed under **Fan
response**. Unlike a time-constant filter, the two slew-rate limits give an
explicit upper bound on normal command movement while allowing a faster safety
response to rising demand and a gentler acoustic release during cooling.

### Cooling-only temperature hysteresis (current working tree)

Small sensor changes around a threshold can otherwise cause repeated fan target
changes. The current working tree retains each sensor's most recently accepted
control temperature while it is cooling:

- a temperature rise is accepted immediately;
- a temperature fall is accepted only once it is at least the configured
  **Cooling hysteresis** below the retained value;
- the default hysteresis is **5.0 °C** and the selectable range is 0.0–5.0 °C.

This is a cooling-side deadband, not a delay on heating. It therefore reduces
audible hunting without withholding a response to a new thermal rise. The state
is cleared when the rule engine is disabled or returns all fans to Auto.

### Target deadband (current working tree)

The app accepts a new thermal demand only if it differs by at least **4%** from
the previously accepted demand. The selectable range is 1–5%; the value is
persisted as `minimumCommandChangePercent`. The accepted target is then moved
toward at the bounded command rate, allowing small, regular commands instead
of sporadic 4% or larger jumps. A demand of 90% or higher is accepted
immediately.

This reduces sensor-noise hunting without reducing the one-second sensing
cadence or defeating the acoustic rate limit.

### Cooling confirmation (current working tree)

Before accepting a normal downward target change, the lower thermal demand must
persist for **8 seconds** by default. The setting is adjustable from 0 seconds
(disabled) to 15 seconds. A renewed higher demand cancels and restarts the
confirmation period; temperature rises and requests at or above 90% remain
immediate. This prevents short power dips from rapidly unwinding fan speed,
while the existing fall-rate limiter shapes the later, confirmed reduction.

### Polling (current working tree)

The SMC is sampled every **1.0 second**, regardless of whether the window is
frontmost, covered, or hidden. Automatic thermal protection must not have a
different response time because of application visibility. A guard prevents
overlapping helper invocations if a read takes longer than one interval.

## Sensor validation and history (`b2a2e5d`)

Apple-silicon SMC keys can occasionally return low non-zero values that are not
physically credible. The helper now accepts candidate values only inside these
bounds:

| Sensor | Accepted range | Maximum accepted jump per sample |
|---|---:|---:|
| CPU / GPU | 10–115 °C | 25 °C |
| Battery | 5–70 °C | 8 °C |

The view model performs the same validation before using a new reading for
display, rules, or history, and cleans legacy history on loading. An invalid
sample keeps the previous live value; an invalid historical sample is omitted.

This is input validation, not thermal smoothing: valid increases remain
available to the automatic controller immediately. History is retained for the
most recent 24 hours (at one sample per 30 seconds). The graph itself is a
user-selectable rolling window ending at the current time: 30 minutes, 1 hour,
2 hours (the default), 12 hours, or 24 hours. The selected duration is stored
locally, so it does not revert to a midnight-based calendar-day view on the
next launch. CPU, GPU, and battery histories can be independently enabled as
overlaid curves; the graph supports any combination, including no selected
curve, and remembers those visibility choices locally.

The current CPU temperature is a conservative aggregate, not a confirmed
Apple-silicon die sensor: the helper takes the highest plausible reading from
its ordered CPU key list (`TC0P`, `TC0D`, `TC0F`, and additional legacy and
Apple-silicon candidates). The interface therefore labels it simply **CPU**.
The individual key that contributed the maximum is not yet reported by the
helper; identifying and exposing exact M4 Pro sensor identities remains a
separate, hardware-validated follow-up.

The same maximum CPU value is the one supplied to CPU automatic-control rules;
the controller therefore does not use an arbitrary lower-priority CPU key for
fan decisions.

The history graph can also show a cyan dashed **Fan target** trace. It records
the highest SMC fan-target percentage across installed fans, normalized against
each fan's own minimum and maximum RPM range. This makes the trace conservative
when fans differ and lets temperature in °C and target percentage share a
0–105 scale (which expands only if a higher valid value is recorded). The fan
value itself is clamped to 0–100%, rendered as a continuous cyan line, and the
additional 5 units are temperature headroom rather than an implied 105% fan
command. Hovering a timestamp marks and reports every displayed series. The
former top-row temperature cards were removed once this multi-series graph was
introduced; its plot area is now 320 points high to use that space for the
history rather than duplicate current-value panels.

The graph controls are intentionally separated from the values: the checkbox
legend only selects curves, while a single compact inspection strip reports the
latest values. While the pointer is over the plot, that same strip switches to
the values at the selected time. A second, always visible compact row reports
the minimum–maximum range for each selected series; it is therefore available
without a disclosure control, but does not change while the pointer moves.
The toggle row and both value rows use matching fixed columns, and the scale
caption sits immediately above the plot, to keep the scanning order stable.

## Fan display and UI performance

### Core Animation fan indicator (current working tree)

The original SwiftUI `Canvas` animation was profiled as a significant source of
CPU use while the window was visible. The current implementation creates the
ring, blades, gradient, and hub once as `CALayer`/`CAShapeLayer` objects and
animates only `transform.rotation.z` with `CABasicAnimation`.

Characteristics:

- the compositing system performs the per-frame rotation;
- the indicator pauses when the app resigns active and resumes at its existing
  angle when the app becomes active;
- its direction is monotonic, so an RPM update cannot make it appear to reverse;
- zero reported RPM removes the animation and leaves a static indicator;
- its visual rate is `2 × (currentRPM / maximumRPM)^0.55` revolutions/second.

The concave visual mapping makes low speeds legible while limiting the visual
rate to 2 revolutions/second at full scale. It is an indicator, not a literal
depiction of thousands of physical revolutions per minute.

The `NSViewRepresentable` is explicitly constrained to 80×80 points and does
not overwrite the AppKit root layer's frame. This fixes a resize defect in which
blades could render outside their ring.

### Earlier reduction work (`f365cdc`, `fc36392`)

The intermediate 15 FPS SwiftUI timeline and then the static Canvas avoided the
original display-rate redraw. They are superseded by the Core Animation version
above, but the status-read overlap guard and scene activity plumbing remain
useful.

## Window, Dock, and menu bar

### Foreground application behaviour (`b2a2e5d`)

The application uses the regular activation policy instead of the accessory
policy. This keeps it in the Dock and allows ordinary application switching.
Closing the window hides it rather than quitting; the menu-bar extra can reopen
the main window. The menu icon was changed to `fanblades`.

The build at that time copied `app_icon.png` into the bundle as `AppIcon.png`, and the app
loads that PNG as a runtime fallback icon. This avoids an unreliable `.icns`
generation step in the local build environment.

### Resizing (`b6bb6bc`)

The main window has a 600×680 minimum. Content,
cards, rule engine, history view, and fan rows expand to available width instead
of retaining a fixed 580×680 content frame.

The current working tree raises the default window to 960×900 points (subject
to macOS's usable-display limit). It uses the actual available window height
as a responsive breakpoint: below 900 points, the heading margins and the
history plot contract modestly. The visual order remains history, manual fan
controls, then automatic rules. In that compact layout, each fan card retains
its Auto/Manual control, manual target slider, and all five speed presets; the
presets use reduced spacing and type size while the explanatory Auto text is
omitted. This keeps the automatic-rules card
discoverable on the first screen of a compact notebook display rather than
relying on a global scale factor that would make sliders and labels harder to
use. When no history series is selected, the empty graph area collapses to a
short icon-and-message row, reclaiming space immediately.

The populated history plot is 240 points high in the regular layout and 160
points in the compact layout. Fan cards use a horizontal composition: the
larger status indicator is on the left, while the RPM, Auto/Manual selector,
target slider, and (when space permits) preset buttons are grouped to its
right. This removes the previous full-width target-control stack from beneath
each fan and leaves more vertical room before the automatic-rules card.
The fan indicator is vertically centered in that control group and uses a
140×140 point regular visual column (88×88 in the compact layout), avoiding
the former top-aligned badge appearance.

## Controlled thermal-load utility (`92abb50`)

`tools/thermal-load` is a local, opt-in Swift command-line utility. It creates
a bounded CPU workload and, when Metal is available, a bounded GPU compute
workload. It is not shipped inside the application bundle.

- CPU load is limited to 80%; GPU load is limited to 70%.
- The default four-minute plan is warm-up, CPU, CPU+GPU, then cooling.
- A custom plan is expressed as `seconds:cpu:gpu` steps.
- Control-C stops the workload immediately.

Use it only while supervising the Mac. The intended comparison workflow is:

1. reset Fan Control to Auto and capture the system's native response;
2. repeat with a candidate rule configuration;
3. compare temperatures, target RPM, actual RPM, and the smoothness of the
   transitions; and
4. return to Auto after every test.

The tool does not identify which physical fan cools which die region. That
requires measured CPU-only and GPU-only trials; the physical fan-to-zone
mapping is not inferred by this fork.

## Build and local-install notes

`build.sh` continues to build the helper and app for macOS 13 or later. The
signing identity is now overridable:

```bash
ARCHS=arm64 SIGNING_IDENTITY=- ./build.sh
```

This supports local ad-hoc ARM64 builds when the upstream Developer ID
certificate is unavailable. A release for other users should be signed and
notarized by its publisher; an ad-hoc signature is not a distribution strategy.

The helper remains a privileged, setuid-root component, as in the upstream
design. This fork does not broaden its command surface. Any upstream security
review should nevertheless treat helper installation, ownership, and code
signing as a first-class release concern.

## Validation performed locally

- ARM64 compilation succeeds with macOS 13 deployment target.
- The app and helper pass `codesign --verify --deep --strict` after an ad-hoc
  local build.
- CPU/GPU temperature histories no longer accept the previously observed
  implausible ~2 °C CPU-die samples.
- Core Animation replaced the observed continuous SwiftUI drawing cost; manual
  interactive testing reported substantially lower idle/visible CPU use.

The build script now falls back automatically to `Fan Control.zip` if `hdiutil`
cannot create the optional DMG because no device service is available. The ZIP
contains the same built and signed `.app` bundle and can be unzipped then moved
to Applications. A successful DMG continues to be the preferred drag-and-drop
installer.

## Known limitations and proposed follow-up

1. **Apple SMC policy is private.** Do not describe this as Apple's fan curve or
   claim that the two fans map exclusively to CPU and GPU.
2. **Defaults require broader validation.** The 6%/s rise and 3%/s fall
   command-rate limits, 5 °C cooling hysteresis, and 4% target deadband are documented starting
   values, chosen for conservative cooling and reduced hunting. They should be
   tested across ambient temperatures and workloads.
3. **No fan fault diagnosis.** The app reads actual RPM but does not yet expose
   a sustained target-versus-actual fault alarm.
4. **Linked manual slider semantics need review.** The global percentage path is
   correctly per-fan, but the `linkedFans` path currently applies the initiating
   slider's raw RPM to each fan and clamps it. A future change should project the
   initiating fan's percentage into every other fan's own min/max range.
5. **No native policy logger yet.** The history graph is useful, but an exportable
   CSV trace of CPU/GPU temperatures, each fan's actual/target RPM, rule demand,
   and final filtered command would make native-vs-custom comparison easier.

## Suggested upstream PR structure

For reviewability, split a future submission into independent pull requests:

1. sensor validation and resizable/Dock UI fixes;
2. automatic control: command-rate limiter, hysteresis, target deadband, and
   settings UI;
3. Core Animation performance work; and
4. optional `tools/thermal-load` developer utility.

Each PR should include hardware/model information, a brief manual test matrix,
and an explicit statement that users can reset to macOS Auto at any time.

---

# Historical release notes

These notes describe the former direct-download builds. Links and product names refer to that release history.

## What’s new in [2.3.9](https://github.com/hwajin-me/fanner/releases/tag/v2.3.9)

- ⌘Q and **Quit** in the Dock no longer stop fan control: they close the window and the Dock icon, and Fan Control keeps running in the menu bar. Only **Quit** in the menu bar menu, an update, logging out, restarting and shutting down quit the app.

### [2.3.8](https://github.com/hwajin-me/fanner/releases/tag/v2.3.8)

- **Keep fan speeds when quitting** lets fan commands that are under way finish first, so linked fans no longer end up half manual. After a failed command, or before an update whose helper needs a new authorization, the fans go back to macOS instead.
- Turning on a profile while the fans run faster than it asks now slows them down at the configured rate instead of at once.
- Switching profiles no longer returns the fans to macOS because a sensor of the previous profile stopped reporting.

### Keep fan speeds in [2.3.7](https://github.com/hwajin-me/fanner/releases/tag/v2.3.7)

- New in Settings: **Keep fan speeds when quitting**. On Apple Silicon, macOS stops the fans at moderate temperatures once it gets them back, for a minute or more. With this setting, quitting and updating leave the fans at their speed until Fan Control starts again, and it then continues with them.

### Menu bar style in [2.3.6](https://github.com/hwajin-me/fanner/releases/tag/v2.3.6)

- A new Tahoe fan style for the menu bar: swept blades turn inside a still ring, like the app icon. Choose it under **Menu Bar** › **Menu bar fan style**.

### Fan release in [2.3.5](https://github.com/hwajin-me/fanner/releases/tag/v2.3.5)

- Switching the last manual fan to Auto now hands control back to macOS completely. On Apple Silicon Macs that unlock fan control through Ftst, macOS could otherwise not take the fans back.
- If a fan command fails, the helper returns the other fans to macOS only when it can confirm that none of them is manual.
- After sleep, and whenever a fan changes from Auto to Manual again, Fan Control restores a manual fan that macOS took back.
- After updating, authorize fan adjustments once more because the helper changed.

### Fan handover in [2.3.4](https://github.com/hwajin-me/fanner/releases/tag/v2.3.4)

- Fans no longer stop when you take manual control while a profile runs. Fan Control used to return the fans to macOS first, which stopped them for about 12 seconds. It now hands them over directly.
- On Apple Silicon, macOS can take a fan back for several seconds after Fan Control takes over. Fan Control now sends the command again at the first automatic reading in that window.
- If a command fails for one fan, only that fan returns to macOS. The others keep their manual speeds.
- Right-click the fan curve to add a point where you clicked. A beep tells you when a point does not fit.
- A new app icon in the style of macOS Tahoe.
- Reliability: settings from iCloud without profiles are ignored, a sudden rise to 95 °C is accepted at once, signed sensor values decode correctly, and quitting releases the fans even when a helper command hangs.
- Efficiency: power state is read every 10 seconds instead of with every sensor reading, and the history chart reads only the selected time range.
- After updating, authorize fan adjustments once more because the helper changed.

### Crash fix in [2.3.3](https://github.com/hwajin-me/fanner/releases/tag/v2.3.3)

- Fixed a crash that could occur while reading temperatures when a GPU or battery sensor changed its value between two reads.
- The menu bar fan style setting now appears only in **Menu Bar** settings. The duplicate **Appearance** section has been removed from **Settings**.
- Fan Control now ignores out-of-range battery capacity and fan mode values instead of stopping.

### Linked fans in [2.3.2](https://github.com/hwajin-me/fanner/releases/tag/v2.3.2)

- **Sync All Fans Together** now matches percentages across fans with different RPM ranges. Linking existing manual targets uses the highest target percentage. Automatic fans stay automatic until you select Manual.
- After a successful mode command, allow two seconds for the hardware to report the change. A confirmed late reading clears the warning. Command failures still appear immediately.
- Inspect history without rebuilding the chart on every pointer movement. On macOS 15 and later, each series renders as a single plot.

### Fan panel in [2.3.1](https://github.com/hwajin-me/fanner/releases/tag/v2.3.1)

- Compare current RPM, mode and target speed in a single panel. Narrow windows stack the controls. The stationary ring shows actual speed relative to the fan’s maximum.
- In Manual mode, click the target RPM to choose Min, 20%, 50%, 80% or Max. The slider remains available for fine adjustments.
- Isolate RPM updates from the history chart and unchanged controls. In a synthetic test, 1,000 RPM changes produced zero parent dashboard notifications.

### Profiles and sync in [2.3.0](https://github.com/hwajin-me/fanner/releases/tag/v2.3.0)

- The dashboard adapts to fanless Macs and desktops. Temperature-only updates skip the fan panel.
- Choose profiles by exact Wi-Fi name, distance from a saved place, or both. [Set up automatic profiles](#hardware-and-automatic-profiles).
- [iCloud sync](#icloud-settings) now includes saved conditions, profile control, pinned profiles and app preferences. Update all Macs before editing shared settings.

### Power improvements in [2.2.5](https://github.com/hwajin-me/fanner/releases/tag/v2.2.5)

When Fan Control is only monitoring your Mac, it reads sensors less often on battery. The dashboard updates every two seconds on battery and every three seconds in Low Power Mode. With the window hidden, monitoring runs every six or ten seconds respectively.

Active fan curves and pending control changes still use a one-second polling interval. Confirmed mode and manual target changes bypass the display rate limit. The menu bar preview follows the same battery and Low Power Mode animation settings as the menu bar icon.

### Target display fix in 2.2.4

The dashboard now shows the target reported by each fan as soon as it enters Manual mode. During a slider drag, it previews the value you are choosing.

### Dashboard improvements in 2.2.3

- The dashboard uses a stationary SF Symbol, a circular gauge and live RPM. Menu bar animation remains optional.
- Auto and Manual show the requested choice immediately. **Changing fan mode…** stays visible until the helper finishes and the app reads the mode back. If confirmation fails, check the reported mode before retrying.
- Long history charts draw fewer points while preserving peaks and lows. Move the pointer across the chart to inspect the original samples.

### Menu bar improvements in 2.2.2

A simpler four-blade icon makes Fan Control easier to spot in the Dock. The menu bar reserves space for changing RPM and temperature readings. While a menu is open, the displayed readings and icon stay in place so you can move the pointer between items. Sensor sampling and fan control continue in the background. Close the menu to see the latest readings.

- Linked fan sliders now clamp extreme inputs before rounding to a whole percent. Eight new Xcode tests cover speed requests, delayed readings and command failures.


## 2.3.11

- The shared Xcode project now builds the app and its helper, runs five test suites, and produces the universal release archive. Release checks verify the version, icons, translations and both CPU architectures before publication.

## 2.3.10

- The fans no longer stop when the GPU sensor that a rule follows goes quiet, which Apple Silicon does with an idle GPU. Another rule that still asks for a speed takes over while the CPU sensor works; otherwise the fans go back to macOS as before.

## 2.3.8

- **Keep fan speeds when quitting** lets fan commands that are under way finish first, so linked fans no longer end up half manual. After a failed command, or before an update whose helper needs a new authorization, the fans go back to macOS instead.
- Turning on a profile while the fans run faster than it asks now slows them down at the configured rate instead of at once.
- Switching profiles no longer returns the fans to macOS because a sensor of the previous profile stopped reporting.

## 2.3.7

- New in Settings: **Keep fan speeds when quitting**. On Apple Silicon, macOS stops the fans at moderate temperatures once it gets them back, for a minute or more. With this setting, quitting and updating leave the fans at their speed until Fan Control starts again, and it then continues with them.

## 2.3.6

- A new Tahoe fan style for the menu bar: swept blades turn inside a still ring, like the app icon. Choose it under **Menu Bar** › **Menu bar fan style**.

## 2.3.5

- Switching the last manual fan to Auto now hands control back to macOS completely. On Apple Silicon Macs that unlock fan control through Ftst, macOS could otherwise not take the fans back.
- If a fan command fails, the helper returns the other fans to macOS only when it can confirm that none of them is manual.
- After sleep, and whenever a fan changes from Auto to Manual again, Fan Control restores a manual fan that macOS took back.
- After updating, authorize fan adjustments once more because the helper changed.

## 2.3.4

- Fans no longer stop when you take manual control while a profile runs. Fan Control used to return the fans to macOS first, which stopped them for about 12 seconds. It now hands them over directly.
- On Apple Silicon, macOS can take a fan back for several seconds after Fan Control takes over. Fan Control now sends the command again at the first automatic reading in that window.
- If a command fails for one fan, only that fan returns to macOS. The others keep their manual speeds.
- Right-click the fan curve to add a point where you clicked. A beep tells you when a point does not fit.
- A new app icon in the style of macOS Tahoe.
- Reliability: settings from iCloud without profiles are ignored, a sudden rise to 95 °C is accepted at once, signed sensor values decode correctly, and quitting releases the fans even when a helper command hangs.
- Efficiency: power state is read every 10 seconds instead of with every sensor reading, and the history chart reads only the selected time range.
- After updating, authorize fan adjustments once more because the helper changed.

## 2.3.3

- Fixed a crash that could occur while reading temperatures when a GPU or battery sensor changed its value between two reads.
- The menu bar fan style setting now appears only in **Menu Bar** settings. The duplicate **Appearance** section has been removed from **Settings**.
- Fan Control now ignores out-of-range battery capacity and fan mode values instead of stopping.

## 2.3.2

- **Sync All Fans Together** now matches percentages across fans with different RPM ranges. Linking existing manual targets uses the highest target percentage. Automatic fans stay automatic until you select Manual.
- After a successful mode command, allow two seconds for the hardware to report the change. A confirmed late reading clears the warning. Command failures still appear immediately.
- Inspect history without rebuilding the chart on every pointer movement. On macOS 15 and later, each series renders as a single plot.

## 2.3.1

- Compare current RPM, mode and target speed in a single panel. Narrow windows stack the controls. The stationary ring shows actual speed relative to the fan’s maximum.
- In Manual mode, click the target RPM to choose Min, 20%, 50%, 80% or Max. The slider remains available for fine adjustments.
- Isolate RPM updates from the history chart and unchanged controls. In a synthetic test, 1,000 RPM changes produced zero parent dashboard notifications.

## 2.3.0

- Adapt the dashboard to available fans and sensors on notebooks, desktops and fanless Macs. Distinguish unavailable fan data from a reported count of zero.
- Replace the dashboard rotor with a stationary SF Symbol and linear gauge. Skip fan grid updates for temperature-only changes, avoid sorting ordered chart samples again and refresh the time axis after sleep.
- Handle slider adjustments that arrive without a drag-end event. Avoid a repeated IOKit allocation on Macs without a battery.
- Add exact Wi-Fi SSID and saved-place conditions with radii from 100 m to 5 km. Grant location access separately on each Mac. Missing readings cannot satisfy these conditions.
- Extend iCloud Drive sync to profile control, pinned profiles, linked fans, chart, Dock, update and login preferences. Apply login changes locally in Settings.

**Before syncing:** Update all Macs to 2.3.0. Older clients cannot read the new settings format. Saved Wi-Fi names and coordinates are readable in iCloud Drive’s `Fan Control/Settings.json`. Pinning a profile overrides automatic conditions on synced Macs. Live observations and permissions remain local.

## 2.2.5

- Reduce monitoring frequency on battery, in Low Power Mode and when the app is inactive. Keep the one-second interval for active control and pending writes.
- Publish one snapshot to live views when readings change. Skip hidden window updates and suspend menu drawing while displays sleep.
- Respect battery animation preferences in the menu bar preview. Add regression tests for power states, sleep, mode changes and duplicate readings.

## 2.2.4

- Fix a stale slider and target label after switching from Auto to Manual. Use the device target except during a slider drag.

## 2.2.3

- Replace spinning dashboard fans with static gauges and isolate fan cards from unrelated sensor changes.
- Show pending Auto and Manual selections per fan, verify the reported mode on completion and ignore stale callbacks. Keep profile release and hardware handoff checks in place.
- Cache chart data and use binary search for pointer inspection. Draw a bounded set of high and low points for long windows while keeping original records for inspection.
- Enable Swift optimization for the packaged app.

## 2.2.2

- Simplify the app icon to a single four-blade fan with a clear center and no outer ring.
- Reserve space for temperature and speed changes in the menu bar and settings preview.
- Hold readings and animation steady while navigating menus and submenus. Apply the latest readings and display options when the last menu closes.
- Reuse the width sample until preferences or fan limits change. Opening the menu alone no longer increases the sensor polling rate.
- Add layout checks for sensor availability, digit changes, speed formats and nested menus.

## 2.2.1

- Open the dashboard, profiles, and menu bar settings with Command-1, Command-2, and Command-3. The Fans menu and the status item share profile selection, manual speed presets, and automatic reset.
- The status menu shows available temperatures and fan speeds. Select a reading to open the dashboard. Check for updates from either menu.

- Calmer colours that follow the Apple Human Interface Guidelines: the fans and the status bar are neutral, charts and gauges use muted tints, and orange or red only mark heat. The app icon uses a muted blue.

## 2.2.0

- Fix: authorizing the helper failed with "Operation not permitted" in the notarized app, because macOS does not allow changes inside an installed app. The helper is now installed in `/Library/PrivilegedHelperTools`, and updates keep its authorization.
- Profiles, curves, response and menu bar settings can be synchronized between Macs through iCloud Drive (off by default).
- New layered app icon that follows the light, dark, tinted and clear icon styles of macOS.
- Safety: fans go back to macOS when the sensor that drives them disappears or when a speed could not be set completely. Quitting asks first if the fans cannot be released.
- Curve points and rules: a cancelled drag no longer blocks the editor, and drop targets are highlighted.
- Accessibility: Reduce Transparency, Increase Contrast, Reduce Motion, keyboard, and VoiceOver support. Completed translations.

## 2.1.0

- New interface with a sidebar, light and dark appearance, and Liquid Glass on macOS 26 and later. New app icon and fan artwork.
- Fan curves with up to eight points, edited on a graph or in a table. Curves of version 2.0 are converted.
- Rules can be reordered, duplicated, and evaluated as "highest speed" or "first in list".
- Profiles that switch by power source, lid, charge level, or Low Power Mode.
- Menu bar item with selectable icon, animation, color, and speed format.
- In-app updates, a Homebrew cask, and automated, notarized releases.
- Much lower energy use: sensors are read in the app instead of starting the helper every second, hidden windows are not redrawn, and history is saved every 10 minutes instead of every 30 seconds.
- Safety: fans return to macOS when the app quits, when it finds manual fans after a crash, and when sensors stop responding. At 95 °C every active rule or constant speed is raised to 100%. A small remaining request can no longer keep fans in manual mode.

## Submission

The integrated contribution is proposed upstream as
[pull request #13](https://github.com/ShahzaibAli02/Fanny-MacOs-FanControl/pull/13).
The accompanying reviewer-facing summary is kept in
[`docs/UPSTREAM_PULL_REQUEST.md`](UPSTREAM_PULL_REQUEST.md).

## Purpose and scope

This fork was tested on an Apple-silicon MacBook Pro with an M4 Pro. The work
addresses four practical areas:

1. safer and more stable automatic fan control;
2. reliable sensor presentation and history;
3. lower UI CPU use while retaining a live fan indicator; and
4. usability of the app bundle, Dock presence, menu-bar access, and resizing.
5. native macOS localization for the core interface.

It does **not** claim to reproduce Apple's private SMC fan curve. Apple does
not publish the M4 Pro's thresholds, sensor weights, or individual fan-to-zone
mapping. The app continues to use the SMC values that macOS exposes and always
offers a return to the system's automatic controller.

## Change inventory

| Area | Commits / status | Summary |
|---|---|---|
| Initial asymmetric rule response | `9821100` | Separate rise/fall time constants and an emergency bypass; superseded below by a slew-rate limiter. |
| Controlled test load | `92abb50` | Local, bounded CPU and Metal GPU stress-test utility. |
| Sensor reliability and app presence | `b2a2e5d` | Reject implausible sensor values; restore Dock icon and app activation. |
| Resizable layout | `b6bb6bc` | Let the window and cards use available width with a safe minimum size. |
| Monitoring/render CPU | `f365cdc`, `fc36392` | Removed continuous SwiftUI redraw paths and overlapping status reads. |
| Integration update | this contribution | Core Animation indicator, fixed one-second thermal polling, cooling hysteresis, target deadband, cooling confirmation, command-rate limiter, multi-series history, responsive UI, and native localization. |

The changes intentionally remain separable. A maintainer can review the
automatic-control work independently from the UI and packaging work.

## Native macOS localization (current working tree)

The app bundle now ships standard `Localizable.strings` resources for English,
French, German, Spanish, and Simplified Chinese. `build.sh` includes those
`.lproj` resource directories in the app bundle and declares the same locale
set in its `Info.plist`; macOS therefore selects the language using the user's
system language order or a per-app language choice in System Settings.

Static SwiftUI labels use normal framework localization. A small
`Core/Localization.swift` wrapper is used only for labels constructed at
runtime (for example, formatted menu-bar entries and dynamically selected
sensor names), so those strings receive the same native lookup and English
fallback. Translation maintenance instructions are in
[`docs/LOCALIZATION.md`](LOCALIZATION.md).

Only English and French have been manually verified in the running app.
German, Spanish, and Simplified Chinese are included but remain pending
in-app and native-speaker review; they must not be represented as validated
release translations.

## Automatic fan-control behaviour

### Existing rule resolution preserved

Rules select the highest requested speed across the enabled CPU, GPU, and
battery rules. Percentages are converted **per fan** from the current SMC range:

```text
target RPM = fan minimum RPM + percentage × (fan maximum RPM - fan minimum RPM)
```

`F<n>Mn` and `F<n>Mx` are refreshed from the SMC during status polling; no
one-time calibration database is introduced. When a rule no longer requests
speed, the controller ramps down before returning the fan(s) to macOS Auto.

### Replaced asymmetric response (`9821100`)

`9821100` initially added a first-order filter with separate rise/fall time
constants. It was useful for early tuning, but it made the actual change rate
depend on the size of a temperature step. It is retained in history for review,
but is replaced by the explicit command-rate limiter described below.

### Asymmetric bounded command rates (current working tree)

- **Rise command rate** defaults to **6% per second** and **fall command rate**
  defaults to **3% per second**; each is selectable from 0.5%/s to 10%/s.
- The first automatic demand is applied immediately as a conservative startup
  behaviour; subsequent increases and decreases obey their respective selected
  rate.
- A request of **90% or more** bypasses the rate limiter.

The values persist in `UserDefaults` under
`maximumCommandRiseRatePercentPerSecond` and
`maximumCommandFallRatePercentPerSecond`, and are exposed under **Fan
response**. Unlike a time-constant filter, the two slew-rate limits give an
explicit upper bound on normal command movement while allowing a faster safety
response to rising demand and a gentler acoustic release during cooling.

### Cooling-only temperature hysteresis (current working tree)

Small sensor changes around a threshold can otherwise cause repeated fan target
changes. The current working tree retains each sensor's most recently accepted
control temperature while it is cooling:

- a temperature rise is accepted immediately;
- a temperature fall is accepted only once it is at least the configured
  **Cooling hysteresis** below the retained value;
- the default hysteresis is **5.0 °C** and the selectable range is 0.0–5.0 °C.

This is a cooling-side deadband, not a delay on heating. It therefore reduces
audible hunting without withholding a response to a new thermal rise. The state
is cleared when the rule engine is disabled or returns all fans to Auto.

### Target deadband (current working tree)

The app accepts a new thermal demand only if it differs by at least **4%** from
the previously accepted demand. The selectable range is 1–5%; the value is
persisted as `minimumCommandChangePercent`. The accepted target is then moved
toward at the bounded command rate, allowing small, regular commands instead
of sporadic 4% or larger jumps. A demand of 90% or higher is accepted
immediately.

This reduces sensor-noise hunting without reducing the one-second sensing
cadence or defeating the acoustic rate limit.

### Cooling confirmation (current working tree)

Before accepting a normal downward target change, the lower thermal demand must
persist for **8 seconds** by default. The setting is adjustable from 0 seconds
(disabled) to 15 seconds. A renewed higher demand cancels and restarts the
confirmation period; temperature rises and requests at or above 90% remain
immediate. This prevents short power dips from rapidly unwinding fan speed,
while the existing fall-rate limiter shapes the later, confirmed reduction.

### Polling (current working tree)

The SMC is sampled every **1.0 second**, regardless of whether the window is
frontmost, covered, or hidden. Automatic thermal protection must not have a
different response time because of application visibility. A guard prevents
overlapping helper invocations if a read takes longer than one interval.

## Sensor validation and history (`b2a2e5d`)

Apple-silicon SMC keys can occasionally return low non-zero values that are not
physically credible. The helper now accepts candidate values only inside these
bounds:

| Sensor | Accepted range | Maximum accepted jump per sample |
|---|---:|---:|
| CPU / GPU | 10–115 °C | 25 °C |
| Battery | 5–70 °C | 8 °C |

The view model performs the same validation before using a new reading for
display, rules, or history, and cleans legacy history on loading. An invalid
sample keeps the previous live value; an invalid historical sample is omitted.

This is input validation, not thermal smoothing: valid increases remain
available to the automatic controller immediately. History is retained for the
most recent 24 hours (at one sample per 30 seconds). The graph itself is a
user-selectable rolling window ending at the current time: 30 minutes, 1 hour,
2 hours (the default), 12 hours, or 24 hours. The selected duration is stored
locally, so it does not revert to a midnight-based calendar-day view on the
next launch. CPU, GPU, and battery histories can be independently enabled as
overlaid curves; the graph supports any combination, including no selected
curve, and remembers those visibility choices locally.

The current CPU temperature is a conservative aggregate, not a confirmed
Apple-silicon die sensor: the helper takes the highest plausible reading from
its ordered CPU key list (`TC0P`, `TC0D`, `TC0F`, and additional legacy and
Apple-silicon candidates). The interface therefore labels it simply **CPU**.
The individual key that contributed the maximum is not yet reported by the
helper; identifying and exposing exact M4 Pro sensor identities remains a
separate, hardware-validated follow-up.

The same maximum CPU value is the one supplied to CPU automatic-control rules;
the controller therefore does not use an arbitrary lower-priority CPU key for
fan decisions.

The history graph can also show a cyan dashed **Fan target** trace. It records
the highest SMC fan-target percentage across installed fans, normalized against
each fan's own minimum and maximum RPM range. This makes the trace conservative
when fans differ and lets temperature in °C and target percentage share a
0–105 scale (which expands only if a higher valid value is recorded). The fan
value itself is clamped to 0–100%, rendered as a continuous cyan line, and the
additional 5 units are temperature headroom rather than an implied 105% fan
command. Hovering a timestamp marks and reports every displayed series. The
former top-row temperature cards were removed once this multi-series graph was
introduced; its plot area is now 320 points high to use that space for the
history rather than duplicate current-value panels.

The graph controls are intentionally separated from the values: the checkbox
legend only selects curves, while a single compact inspection strip reports the
latest values. While the pointer is over the plot, that same strip switches to
the values at the selected time. A second, always visible compact row reports
the minimum–maximum range for each selected series; it is therefore available
without a disclosure control, but does not change while the pointer moves.
The toggle row and both value rows use matching fixed columns, and the scale
caption sits immediately above the plot, to keep the scanning order stable.

## Fan display and UI performance

### Core Animation fan indicator (current working tree)

The original SwiftUI `Canvas` animation was profiled as a significant source of
CPU use while the window was visible. The current implementation creates the
ring, blades, gradient, and hub once as `CALayer`/`CAShapeLayer` objects and
animates only `transform.rotation.z` with `CABasicAnimation`.

Characteristics:

- the compositing system performs the per-frame rotation;
- the indicator pauses when the app resigns active and resumes at its existing
  angle when the app becomes active;
- its direction is monotonic, so an RPM update cannot make it appear to reverse;
- zero reported RPM removes the animation and leaves a static indicator;
- its visual rate is `2 × (currentRPM / maximumRPM)^0.55` revolutions/second.

The concave visual mapping makes low speeds legible while limiting the visual
rate to 2 revolutions/second at full scale. It is an indicator, not a literal
depiction of thousands of physical revolutions per minute.

The `NSViewRepresentable` is explicitly constrained to 80×80 points and does
not overwrite the AppKit root layer's frame. This fixes a resize defect in which
blades could render outside their ring.

### Earlier reduction work (`f365cdc`, `fc36392`)

The intermediate 15 FPS SwiftUI timeline and then the static Canvas avoided the
original display-rate redraw. They are superseded by the Core Animation version
above, but the status-read overlap guard and scene activity plumbing remain
useful.

## Window, Dock, and menu bar

### Foreground application behaviour (`b2a2e5d`)

The application uses the regular activation policy instead of the accessory
policy. This keeps it in the Dock and allows ordinary application switching.
Closing the window hides it rather than quitting; the menu-bar extra can reopen
the main window. The menu icon was changed to `fanblades`.

The build at that time copied `app_icon.png` into the bundle as `AppIcon.png`, and the app
loads that PNG as a runtime fallback icon. This avoids an unreliable `.icns`
generation step in the local build environment.

### Resizing (`b6bb6bc`)

The main window has a 600×680 minimum. Content,
cards, rule engine, history view, and fan rows expand to available width instead
of retaining a fixed 580×680 content frame.

The current working tree raises the default window to 960×900 points (subject
to macOS's usable-display limit). It uses the actual available window height
as a responsive breakpoint: below 900 points, the heading margins and the
history plot contract modestly. The visual order remains history, manual fan
controls, then automatic rules. In that compact layout, each fan card retains
its Auto/Manual control, manual target slider, and all five speed presets; the
presets use reduced spacing and type size while the explanatory Auto text is
omitted. This keeps the automatic-rules card
discoverable on the first screen of a compact notebook display rather than
relying on a global scale factor that would make sliders and labels harder to
use. When no history series is selected, the empty graph area collapses to a
short icon-and-message row, reclaiming space immediately.

The populated history plot is 240 points high in the regular layout and 160
points in the compact layout. Fan cards use a horizontal composition: the
larger status indicator is on the left, while the RPM, Auto/Manual selector,
target slider, and (when space permits) preset buttons are grouped to its
right. This removes the previous full-width target-control stack from beneath
each fan and leaves more vertical room before the automatic-rules card.
The fan indicator is vertically centered in that control group and uses a
140×140 point regular visual column (88×88 in the compact layout), avoiding
the former top-aligned badge appearance.

## Controlled thermal-load utility (`92abb50`)

`tools/thermal-load` is a local, opt-in Swift command-line utility. It creates
a bounded CPU workload and, when Metal is available, a bounded GPU compute
workload. It is not shipped inside the application bundle.

- CPU load is limited to 80%; GPU load is limited to 70%.
- The default four-minute plan is warm-up, CPU, CPU+GPU, then cooling.
- A custom plan is expressed as `seconds:cpu:gpu` steps.
- Control-C stops the workload immediately.

Use it only while supervising the Mac. The intended comparison workflow is:

1. reset Fan Control to Auto and capture the system's native response;
2. repeat with a candidate rule configuration;
3. compare temperatures, target RPM, actual RPM, and the smoothness of the
   transitions; and
4. return to Auto after every test.

The tool does not identify which physical fan cools which die region. That
requires measured CPU-only and GPU-only trials; the physical fan-to-zone
mapping is not inferred by this fork.

## Build and local-install notes

`build.sh` continues to build the helper and app for macOS 13 or later. The
signing identity is now overridable:

```bash
ARCHS=arm64 SIGNING_IDENTITY=- ./build.sh
```

This supports local ad-hoc ARM64 builds when the upstream Developer ID
certificate is unavailable. A release for other users should be signed and
notarized by its publisher; an ad-hoc signature is not a distribution strategy.

The helper remains a privileged, setuid-root component, as in the upstream
design. This fork does not broaden its command surface. Any upstream security
review should nevertheless treat helper installation, ownership, and code
signing as a first-class release concern.

## Validation performed locally

- ARM64 compilation succeeds with macOS 13 deployment target.
- The app and helper pass `codesign --verify --deep --strict` after an ad-hoc
  local build.
- CPU/GPU temperature histories no longer accept the previously observed
  implausible ~2 °C CPU-die samples.
- Core Animation replaced the observed continuous SwiftUI drawing cost; manual
  interactive testing reported substantially lower idle/visible CPU use.

The build script now falls back automatically to `Fan Control.zip` if `hdiutil`
cannot create the optional DMG because no device service is available. The ZIP
contains the same built and signed `.app` bundle and can be unzipped then moved
to Applications. A successful DMG continues to be the preferred drag-and-drop
installer.

## Known limitations and proposed follow-up

1. **Apple SMC policy is private.** Do not describe this as Apple's fan curve or
   claim that the two fans map exclusively to CPU and GPU.
2. **Defaults require broader validation.** The 6%/s rise and 3%/s fall
   command-rate limits, 5 °C cooling hysteresis, and 4% target deadband are documented starting
   values, chosen for conservative cooling and reduced hunting. They should be
   tested across ambient temperatures and workloads.
3. **No fan fault diagnosis.** The app reads actual RPM but does not yet expose
   a sustained target-versus-actual fault alarm.
4. **Linked manual slider semantics need review.** The global percentage path is
   correctly per-fan, but the `linkedFans` path currently applies the initiating
   slider's raw RPM to each fan and clamps it. A future change should project the
   initiating fan's percentage into every other fan's own min/max range.
5. **No native policy logger yet.** The history graph is useful, but an exportable
   CSV trace of CPU/GPU temperatures, each fan's actual/target RPM, rule demand,
   and final filtered command would make native-vs-custom comparison easier.

## Suggested upstream PR structure

For reviewability, split a future submission into independent pull requests:

1. sensor validation and resizable/Dock UI fixes;
2. automatic control: command-rate limiter, hysteresis, target deadband, and
   settings UI;
3. Core Animation performance work; and
4. optional `tools/thermal-load` developer utility.

Each PR should include hardware/model information, a brief manual test matrix,
and an explicit statement that users can reset to macOS Auto at any time.

---

# Historical release notes

These notes describe the former direct-download builds. Links and product names refer to that release history.

## What’s new in [2.3.9](https://github.com/hwajin-me/fanner/releases/tag/v2.3.9)

- ⌘Q and **Quit** in the Dock no longer stop fan control: they close the window and the Dock icon, and Fan Control keeps running in the menu bar. Only **Quit** in the menu bar menu, an update, logging out, restarting and shutting down quit the app.

### [2.3.8](https://github.com/hwajin-me/fanner/releases/tag/v2.3.8)

- **Keep fan speeds when quitting** lets fan commands that are under way finish first, so linked fans no longer end up half manual. After a failed command, or before an update whose helper needs a new authorization, the fans go back to macOS instead.
- Turning on a profile while the fans run faster than it asks now slows them down at the configured rate instead of at once.
- Switching profiles no longer returns the fans to macOS because a sensor of the previous profile stopped reporting.

### Keep fan speeds in [2.3.7](https://github.com/hwajin-me/fanner/releases/tag/v2.3.7)

- New in Settings: **Keep fan speeds when quitting**. On Apple Silicon, macOS stops the fans at moderate temperatures once it gets them back, for a minute or more. With this setting, quitting and updating leave the fans at their speed until Fan Control starts again, and it then continues with them.

### Menu bar style in [2.3.6](https://github.com/hwajin-me/fanner/releases/tag/v2.3.6)

- A new Tahoe fan style for the menu bar: swept blades turn inside a still ring, like the app icon. Choose it under **Menu Bar** › **Menu bar fan style**.

### Fan release in [2.3.5](https://github.com/hwajin-me/fanner/releases/tag/v2.3.5)

- Switching the last manual fan to Auto now hands control back to macOS completely. On Apple Silicon Macs that unlock fan control through Ftst, macOS could otherwise not take the fans back.
- If a fan command fails, the helper returns the other fans to macOS only when it can confirm that none of them is manual.
- After sleep, and whenever a fan changes from Auto to Manual again, Fan Control restores a manual fan that macOS took back.
- After updating, authorize fan adjustments once more because the helper changed.

### Fan handover in [2.3.4](https://github.com/hwajin-me/fanner/releases/tag/v2.3.4)

- Fans no longer stop when you take manual control while a profile runs. Fan Control used to return the fans to macOS first, which stopped them for about 12 seconds. It now hands them over directly.
- On Apple Silicon, macOS can take a fan back for several seconds after Fan Control takes over. Fan Control now sends the command again at the first automatic reading in that window.
- If a command fails for one fan, only that fan returns to macOS. The others keep their manual speeds.
- Right-click the fan curve to add a point where you clicked. A beep tells you when a point does not fit.
- A new app icon in the style of macOS Tahoe.
- Reliability: settings from iCloud without profiles are ignored, a sudden rise to 95 °C is accepted at once, signed sensor values decode correctly, and quitting releases the fans even when a helper command hangs.
- Efficiency: power state is read every 10 seconds instead of with every sensor reading, and the history chart reads only the selected time range.
- After updating, authorize fan adjustments once more because the helper changed.

### Crash fix in [2.3.3](https://github.com/hwajin-me/fanner/releases/tag/v2.3.3)

- Fixed a crash that could occur while reading temperatures when a GPU or battery sensor changed its value between two reads.
- The menu bar fan style setting now appears only in **Menu Bar** settings. The duplicate **Appearance** section has been removed from **Settings**.
- Fan Control now ignores out-of-range battery capacity and fan mode values instead of stopping.

### Linked fans in [2.3.2](https://github.com/hwajin-me/fanner/releases/tag/v2.3.2)

- **Sync All Fans Together** now matches percentages across fans with different RPM ranges. Linking existing manual targets uses the highest target percentage. Automatic fans stay automatic until you select Manual.
- After a successful mode command, allow two seconds for the hardware to report the change. A confirmed late reading clears the warning. Command failures still appear immediately.
- Inspect history without rebuilding the chart on every pointer movement. On macOS 15 and later, each series renders as a single plot.

### Fan panel in [2.3.1](https://github.com/hwajin-me/fanner/releases/tag/v2.3.1)

- Compare current RPM, mode and target speed in a single panel. Narrow windows stack the controls. The stationary ring shows actual speed relative to the fan’s maximum.
- In Manual mode, click the target RPM to choose Min, 20%, 50%, 80% or Max. The slider remains available for fine adjustments.
- Isolate RPM updates from the history chart and unchanged controls. In a synthetic test, 1,000 RPM changes produced zero parent dashboard notifications.

### Profiles and sync in [2.3.0](https://github.com/hwajin-me/fanner/releases/tag/v2.3.0)

- The dashboard adapts to fanless Macs and desktops. Temperature-only updates skip the fan panel.
- Choose profiles by exact Wi-Fi name, distance from a saved place, or both. [Set up automatic profiles](#hardware-and-automatic-profiles).
- [iCloud sync](#icloud-settings) now includes saved conditions, profile control, pinned profiles and app preferences. Update all Macs before editing shared settings.

### Power improvements in [2.2.5](https://github.com/hwajin-me/fanner/releases/tag/v2.2.5)

When Fan Control is only monitoring your Mac, it reads sensors less often on battery. The dashboard updates every two seconds on battery and every three seconds in Low Power Mode. With the window hidden, monitoring runs every six or ten seconds respectively.

Active fan curves and pending control changes still use a one-second polling interval. Confirmed mode and manual target changes bypass the display rate limit. The menu bar preview follows the same battery and Low Power Mode animation settings as the menu bar icon.

### Target display fix in 2.2.4

The dashboard now shows the target reported by each fan as soon as it enters Manual mode. During a slider drag, it previews the value you are choosing.

### Dashboard improvements in 2.2.3

- The dashboard uses a stationary SF Symbol, a circular gauge and live RPM. Menu bar animation remains optional.
- Auto and Manual show the requested choice immediately. **Changing fan mode…** stays visible until the helper finishes and the app reads the mode back. If confirmation fails, check the reported mode before retrying.
- Long history charts draw fewer points while preserving peaks and lows. Move the pointer across the chart to inspect the original samples.

### Menu bar improvements in 2.2.2

A simpler four-blade icon makes Fan Control easier to spot in the Dock. The menu bar reserves space for changing RPM and temperature readings. While a menu is open, the displayed readings and icon stay in place so you can move the pointer between items. Sensor sampling and fan control continue in the background. Close the menu to see the latest readings.
