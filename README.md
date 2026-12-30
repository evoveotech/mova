<p align="center">
  <img src="docs/assets/logo-v3.png" alt="MOVA" width="72">
</p>

<h1 align="center">MOVA</h1>

<p align="center"><b>Your fitness history stays on your device by default. Use MOVA offline without an account, or sign in to sync a copy across devices.</b></p>

<p align="center"><sub>Now in the all-new <b>Liquid Metal</b> design: one living look across iPhone, Android and Mac.</sub></p>

<p align="center">
  <img alt="Platforms" src="https://img.shields.io/badge/platforms-macOS%20%C2%B7%20Android%20%C2%B7%20iOS-E8B84B?style=flat-square">
  <img alt="Cloud sync" src="https://img.shields.io/badge/cloud-sync%20across%20devices-E8B84B?style=flat-square">
  <img alt="Account optional" src="https://img.shields.io/badge/account-optional-C8902F?style=flat-square">
  <img alt="Band agnostic" src="https://img.shields.io/badge/built%20for-any%20fitness%20band-6B737B?style=flat-square">
  <img alt="WHOOP and Oura" src="https://img.shields.io/badge/ships%20with-WHOOP%204.0%20%C2%B7%205.0%20%C2%B7%20Oura%20exp-6B737B?style=flat-square">
  <a href="LICENSE"><img alt="License: PolyForm Noncommercial" src="https://img.shields.io/badge/license-PolyForm%20Noncommercial%201.0-6B737B?style=flat-square"></a>
</p>

<p align="center">
  <a href="#download">⬇&nbsp;Download</a> ·
  <a href="#features">Features</a> ·
  <a href="docs/PROTOCOL.md">Protocol</a> ·
  <a href="docs/RAW_DATA_CAPTURE.md">Raw data capture</a> ·
</p>

<p align="center">
  <a href="https://github.com/evoveotech/mova/releases/latest"><img src="docs/assets/hero-mova.png" alt="MOVA — Today, Trends, Sleep and Coach on Android" width="820"></a>
</p>

<p align="center">
  <img src="docs/assets/shot-android-today.png" alt="Today — Charge, Effort and Rest with key metrics" width="218">
  &nbsp;&nbsp;
  <img src="docs/assets/shot-android-trend.png" alt="Trends — week in review with insights" width="218">
  &nbsp;&nbsp;
  <img src="docs/assets/shot-android-sleep.png" alt="Sleep — performance, alarms and sleep marks" width="218">
  &nbsp;&nbsp;
  <img src="docs/assets/shot-android-coach.png" alt="Coach — bring-your-own-key AI grounded in your metrics" width="218">
</p>
<p align="center"><sub>The <b>Liquid Metal</b> look: living liquid scores, a sky that moves with your day, rebuilt on every screen. Today&rsquo;s Charge, Effort and Rest rings with live key metrics; a week-in-review that reads your trends; sleep performance with alarms and sleep marks; and an on-device Coach you power with your own AI key. One design across iPhone, Android &amp; Mac.</sub></p>

<p align="center">
  <a href="https://github.com/evoveotech/mova/releases/latest"><img src="docs/assets/hero-mova-ios.png" alt="MOVA on iPhone — Sleep, Liquid Today and Stress" width="820"></a>
</p>

<p align="center">
  <img src="docs/assets/shot-ios-today.png" alt="iPhone Today — Charge, Effort and Rest rings with key metrics" width="218">
  &nbsp;&nbsp;
  <img src="docs/assets/shot-ios-sleep.png" alt="iPhone Sleep — stages, efficiency and rest score" width="218">
  &nbsp;&nbsp;
  <img src="docs/assets/shot-ios-health.png" alt="iPhone Health — vital signs from your strap" width="218">
  &nbsp;&nbsp;
  <img src="docs/assets/shot-ios-fitness-age.png" alt="iPhone Fitness age — weekly trend from your metrics" width="218">
</p>
<p align="center"><sub>On iPhone: sleep staging with a rest score, stress tracking with guided breathing, vital signs from your strap, and a weekly fitness-age trend — all computed on-device, no account needed.</sub></p>

---

## Download

Pre-built apps you can run right now:

<p>
  <a href="https://github.com/evoveotech/mova/releases/latest"><img alt="Version" src="https://img.shields.io/endpoint?url=https%3A%2F%2Fraw.githubusercontent.com%2Fevoveotech%2Fmova%2Fmain%2Fdocs%2Fstats%2Frelease.json&style=flat-square"></a>
  <img alt="Released" src="https://img.shields.io/endpoint?url=https%3A%2F%2Fraw.githubusercontent.com%2Fevoveotech%2Fmova%2Fmain%2Fdocs%2Fstats%2Freleased.json&style=flat-square">
</p>

| Platform | Build | Notes |
|---|---|---|
| **macOS** | `MOVA.app` (see [Releases](https://github.com/evoveotech/mova/releases)) | Apple Silicon + Intel. Drag to Applications. Not notarized — see **First launch on macOS** below. _(A Homebrew cask isn't currently published for MOVA — grab the `.app` from Releases.)_ |
| **Android** | `MOVA-full.apk` (see [Releases](https://github.com/evoveotech/mova/releases)) | The full app. `minSdk 26` (Android 8+). Sideload — enable "install unknown apps". Blocked by Play Protect? See **Installing on Android** below. |
| **iOS** | **TestFlight**: [get it on TestFlight](https://testflight.apple.com/join/9tQ2YPeS) — signed build, auto-updates. | Open the link on your iPhone; it installs and updates like an App Store app. See [docs/IOS.md](docs/IOS.md). Or build from source in Xcode. |

> **First launch on macOS.** MOVA is **not notarized** by Apple — notarization needs a paid Apple
> Developer ID tied to a real identity, which doesn't fit an anonymous, free project. The app *is*
> sandboxed and ad-hoc code-signed, and the full source is here to inspect. Because it isn't notarized,
> macOS Gatekeeper blocks it on first open (you may see *"damaged"* or *"unverified developer"* — that's
> the download quarantine flag, not real damage). To open it, do one of these **once**:
>
> - **Terminal (most reliable):** drag `MOVA.app` to Applications, then run
>   `xattr -dr com.apple.quarantine /Applications/MOVA.app` and open MOVA normally.
> - **No Terminal:** double-click MOVA (it'll be blocked), then open **System Settings → Privacy &
>   Security**, scroll to the bottom, and click **"Open Anyway"** next to MOVA. (On macOS 14 and
>   earlier you can also right-click the app → **Open**.)
>
> Prefer to avoid this entirely? Build from source — see [Quickstart](#quickstart-macos).

> **Installing on Android (Play Protect blocked it?).** MOVA isn't on the Play Store — it's an
> **unsigned APK** you sideload, because the project is private and has no paid
> Play identity to publish or sign under. So Android treats it as an "unknown app" and **Google
> Play Protect** may warn or block on install (most stubbornly on stock Pixel / recent Android).
> Nothing is wrong with the file — it's just missing a Play signature. To get it on:
>
> - **Tap "Install anyway."** When the warning appears, choose **More details → Install anyway**.
> - **No "Install anyway" button?** It can vanish after a first install + uninstall. Grant the source
>   directly: **Settings → Apps → Special app access → Install unknown apps**, pick the **browser or
>   file manager you're installing from**, turn on **"Allow from this source"**, then open the APK again.
> - **Still blocked by Play Protect?** It's your call to make for an unsigned app you trust: open the
>   **Play Store → your profile icon → Play Protect → ⚙ Settings**, toggle **"Scan apps with Play
>   Protect" off**, install MOVA, then switch it **back on**.
> - **Uninstalling clears local app data.** MOVA keeps its data on-device with `allowBackup=false`;
>   reinstalling starts fresh — **unless you sign in with your MOVA account**, in which case your
>   data restores from the server. Without an account, before uninstalling export a
>   [`.movabak` backup](docs/FAQ.md#does-my-data-ever-leave-my-device) and save it outside the app
>   so the local database is not the only copy. Updating a compatible APK in place is different from
>   uninstalling and reinstalling; do not uninstall merely to update.

Prefer to build it yourself? See [`docs/BUILD.md`](docs/BUILD.md).

Strap collection and analytics work **offline**. Without an account nothing leaves the
device — no server sync, no telemetry. Sign in with a MOVA account and the hosted
backend keeps a secondary copy synced across devices; it is opt-in only and deletable
via account removal.
The release check is **on by default** and sends no health data; turn off **Check automatically**
in Settings → About to stop automatic checks. Optional features can send data when configured.
See the canonical [network and privacy inventory](docs/PRIVACY_SECURITY.md#11-network-paths-canonical-inventory)
for their defaults, destinations and payloads, including platform services such as Apple's route map.

---

MOVA is a standalone, **local-first** companion app built to work with **any
fitness band** — not locked to one vendor. Devices plug in through an open,
per-brand driver layer ([docs/DEVICE_DRIVER_ARCHITECTURE.md](docs/DEVICE_DRIVER_ARCHITECTURE.md)),
so each band gets a clean-room protocol driver while the app, scoring and storage
stay identical. **WHOOP straps ship today** (4.0 fully supported; 5.0/MG live HR
with deeper metrics in progress) and the **Oura Ring** is in the tree behind a
gated, unlisted path. More bands follow the same path — see the
[device support roadmap](docs/DEVICE_SUPPORT_ROADMAP.md).

It pairs directly with the strap over Bluetooth, imports your existing WHOOP and
Apple Health history, and computes recovery, strain, HRV, and sleep on your own
device. **A WHOOP strap is not required.** If one is connected, MOVA uses its
measured stream; otherwise MOVA uses the measured inputs available from the user's
other supported bands and import sources. When a required input is absent, MOVA
names the missing input and leaves that score unavailable rather than inventing a
number. **Sign in with a MOVA account** and your data lives on MOVA's backend too —
synced end-to-end, so your history follows you across phones, tablets and
computers worldwide, survives device upgrades, and restores on a new install like
any modern app. **No account? Everything still works** — fully offline, on-device
only, anonymous. The account is a choice, not a gate.

It exists for one reason: to let someone who owns a fitness band read
**their own biometric data** from **their own device**, on a machine **they**
control — whichever band they happen to wear.

> **Not affiliated with WHOOP.** MOVA is an independent, unofficial
> interoperability project. It is not affiliated with, endorsed by, or connected
> to WHOOP, Inc. "WHOOP" is used only to identify the hardware MOVA talks to. Use
> it only with a device you own, and not in breach of any agreement that applies
> to you. **MOVA is not a medical device**; every derived metric is an
> approximation, not clinical data. See the [Disclaimer](#disclaimer) below.

---

## Contents

- [Why MOVA](#why-mova)
- [Features](#features)
- [Platform status](#platform-status)
- [Architecture](#architecture)
- [Quickstart (macOS)](#quickstart-macos)
- [Contributing](#contributing)
- [How your data flows](#how-your-data-flows)
- [Privacy](#privacy)
- [Attribution](#attribution)
- [Disclaimer](#disclaimer)
- [License](#license)
- [Docs](#docs)

---

## Why MOVA

You bought the strap. The biometric stream it produces is yours. MOVA is built on
that premise:

- **Own your data — on every device.** MOVA reads heart rate, R-R intervals, SpO₂,
  skin temperature, respiration, accelerometer/gravity, battery, and event data
  straight off the strap over Bluetooth. With a MOVA account it's stored on our
  servers as well, so your history syncs across devices and comes back on any new
  install. Without one, it stays in a local SQLite database and never leaves.
- **Your account, our cloud.** A free MOVA account gives you hosted sync and
  device migration — the same "sign in anywhere, pick up where you left off"
  experience as any modern app. And MOVA never logs into a WHOOP account and
  never hits a WHOOP server: it does not bypass any login, paywall, or DRM; it
  simply talks to a device you own and reads data you generated.
- **Bring your history.** Already have years of data in the official app or in
  Apple Health? Import the WHOOP CSV export and/or your Apple Health `export.xml`
  once, and it's permanently on your machine.
- **Transparent math.** Recovery, strain, HRV, and sleep are recomputed on-device
  from documented, citable methods (Task Force 1996 HRV, Karvonen %HRR, Edwards /
  Banister TRIMP, Tanaka HRmax, and so on). The algorithms are approximations of —
  not reproductions of — any proprietary model, and every analyzer file documents
  exactly what it does. Scores are evidence-bound: MOVA derives only what the
  connected or imported measurements support and keeps unsupported scores visibly
  unavailable.

---

## Features

The macOS reference app organizes everything behind a single sidebar
(`Strand/App/RootView.swift`). Each item below is a real screen in
`Strand/Screens/`. The same feature set ships on macOS, Android, and iOS via the
shared cross-platform code.

| Screen | What it does |
|---|---|
| **Today** (Control Center) | Home dashboard: recovery ring, a "today's synthesis" insight, a grid of stat tiles (recovery, strain, sleep, HRV, RHR, SpO₂, respiratory, steps, weight, calories) each with a 14-day sparkline, live strap **battery %** and HR trend, recent workouts, and a data-sources footer. |
| **Readiness** | An on-device "should you push today?" read that synthesizes established sports-science signals from your own history — HRV vs your baseline (Plews/Buchheit), resting-HR drift (Lamberts), sleeping respiratory-rate drift, training-load balance (acute:chronic workload ratio, Gabbett) and training monotony (Foster) — into a single headline (Primed / Balanced / Strained / Run down) with the drivers behind it. Pure local math, not medical advice. |
| **Live** | Real-time view of the connected strap — heart rate and frame stream as they arrive (~1 Hz). |
| **Breathe** | **HRV haptic breathing biofeedback.** The strap both *measures* HRV (R-R intervals) and *buzzes* its haptic motor, so MOVA paces your breath with felt cues (one buzz inhale, two exhale) and shows live HR + rolling RMSSD responding as the session deepens. Presets: Relax 4-6, Coherence 5.5, Box 4-4. Each session reports a **pre/post HRV outcome** so you can see how much you settled. |
| **Intervals** | **Silent haptic HIIT timer.** The strap buzzes every transition (triple-buzz into WORK, single into REST, 3-2-1 tick at phase ends, long buzz on finish) so you train hands-free. Falls back to a glanceable visual timer with no strap. |
| **Explore** (Metric Explorer) | Interrogate any single metric over time, built from the metric catalog (`Strand/Data/MetricCatalog.swift`). |
| **Compare** | Plot two metrics together / against each other over a shared timeline. |
| **Insights** | Behavioral and correlational insights derived from your own series — including **Activity Cost**, which learns what each activity type typically costs your next-morning recovery (and how long you take to bounce back) from your own history. |
| **Sleep** | Sleep sessions with a hypnogram, stage breakdown, efficiency, resting HR, and HRV — computed by the on-device sleep stager. Browse back through **past nights**, not just last night. |
| **Trends** | Long-range trends across recovery, strain, sleep, and biometrics — and a **shareable one-page PDF report** (recovery / sleep / HRV / resting HR / strain over a range you choose), rendered entirely on-device for a doctor, coach, or your own records. |
| **Workouts** | Detected and manual exercise sessions with strain and heart-rate detail. Tap any session for a full **detail view** — its HR curve over the workout, time in each HR zone, duration, avg/max HR, and the Effort it added. |
| **Health** | Biometric overview (HR, HRV, SpO₂, skin temperature, respiratory rate, etc.). |
| **Stress** | Day-level stress / autonomic load visualization. |
| **Mind** | A quick **daily mood check-in** that correlates how you feel against your own recovery, sleep and HRV over time — so you can see what actually moves your mood. On-device and **non-clinical**: a self-reflection log, not a mental-health assessment. |
| **Apple Health** | Browse and reconcile data imported from your Apple Health export. |
| **Data Sources** | One-tap import of a WHOOP CSV export, an Apple Health export, or a **nutrition CSV** (Cronometer / MacroFactor), plus live-strap status. "Bring your history in once, then it's yours." |
| **Notifications** | Configure local notifications and thresholds (`Strand/Data/NotificationSettingsStore.swift`). |
| **Automations** | Turn the strap's physical inputs and live biometrics into Mac actions — all on-device (see below). |
| **Coach** | An optional **AI Coach** you can ask about your data in plain language. It is off until you add your own key — Anthropic, OpenAI, or any OpenAI-compatible endpoint including a local/self-hosted model (Ollama, LM Studio) — and it sends only a short text summary of recent metrics plus your question, never raw streams or identifiers. With a local model the conversation never leaves your machine. Available on macOS, Android, and iOS. See [`docs/PRIVACY_SECURITY.md`](docs/PRIVACY_SECURITY.md). |
| **Settings** | Profile, preferences, **step calibration** (tune the stride/step estimate to your own walking), unit choices, the in-app **What's new** changelog, and an opt-in **Advanced** section (WHOOP 5/MG protocol probes). On **iOS**, also **Export for Shortcuts** — a HealthKit-free path that hands your metrics to Apple Health via the Shortcuts app. |

There is also a **menu-bar extra** (`Strand/MenuBar/MenuBarContent.swift`) with a
glanceable live HR readout and a compact popover, a first-run **onboarding wizard**
that sets expectations (independent, WHOOP 4.0 vs 5/MG, on-device only),
and an in-app **"What's new"** changelog shown after each update.

### Automations (on-device)

`Strand/Screens/AutomationsView.swift` + `Strand/System/MacActions.swift`:

- **Double-tap → Mac action.** Double-tap the strap to lock the Mac, buzz back to
  confirm, mark a moment, do nothing, or run any macOS **Shortcut** by name (via
  the `shortcuts://` URL scheme, so it's sandbox-friendly).
- **Wear & presence.** Lock the Mac (or run a Shortcut) the moment the strap
  leaves your wrist; run a Shortcut when it goes back on. *(macOS reserves true
  auto-**unlock** for Apple Watch — MOVA can lock, not unlock.)*
- **Haptic coaching.** HR-zone coaching and a resting-stress nudge —
  the strap buzzes so you don't have to watch a screen.
- **Inactivity reminder.** An optional gentle wrist buzz after you've been sitting
  still too long — your idle threshold, your active hours, a re-nudge cooldown,
  respects quiet hours, **off by default**.
- **Smart alarm.** Arms the strap's own **firmware** alarm to buzz at your wake
  time (still fires if the Mac is asleep or MOVA is closed), with an optional
  light-sleep wake window when the Mac stays awake and connected.

---

## Platform status

MOVA's logic lives in cross-platform Swift packages, and the same protocol,
storage, analytics, and scoring is ported to Kotlin on Android. Both apps pair
with a strap and **score recovery, strain and sleep on your own device** from
direct or supported imported measurements — no account, cloud, or WHOOP strap
required.

<p>
  <a href="https://github.com/evoveotech/mova/releases/latest"><img alt="Latest across all platforms" src="https://img.shields.io/endpoint?url=https%3A%2F%2Fraw.githubusercontent.com%2Fevoveotech%2Fmova%2Fmain%2Fdocs%2Fstats%2Frelease.json&style=flat-square"></a>
  <img alt="Commits per month" src="https://img.shields.io/endpoint?url=https%3A%2F%2Fraw.githubusercontent.com%2Fevoveotech%2Fmova%2Fmain%2Fdocs%2Fstats%2Flastcommit.json&style=flat-square">
  <img alt="Top language" src="https://img.shields.io/badge/languages-Swift%20%C2%B7%20Kotlin-E8B84B?style=flat-square">
  <img alt="Code size" src="https://img.shields.io/badge/build-from%20source-6B737B?style=flat-square">
</p>

| Platform | Status |
|---|---|
| **macOS** | ✅ Full app (`Strand/`, SwiftUI, macOS 13+). Pairs over BLE, offloads the strap's history, and scores recovery / strain / sleep on-device. The complete feature set above runs here. |
| **Android** | ✅ Full app (`android/`, Jetpack Compose, Android 8+). Pairs over BLE, persists and scores on-device, and imports WHOOP / Apple Health / Health Connect. Grab the APK from [Releases](https://github.com/evoveotech/mova/releases). |
| **iOS** | 📲 **TestFlight**: [get it on TestFlight](https://testflight.apple.com/join/9tQ2YPeS) — signed, auto-updating builds (see [docs/IOS.md](docs/IOS.md)). Also builds from source in Xcode. Shares the cross-platform Swift packages, so scoring matches macOS. Newer and less battle-tested than macOS/Android — live BLE on a real iPhone is still being validated. |

### Band support

MOVA is an independent project — capable, but a work in progress. WHOOP is the
deepest validated direct integration, **not a prerequisite** for using the app.
The driver layer is designed so any band can plug in; today that means:

| Strap | Status |
|---|---|
| **WHOOP 4.0** | ✅ The tested, supported path. Live HR, recovery, strain, sleep, history offload — the full experience. (v1.95 also unlocked sleep + recovery on the newer "v25" 4.0 firmware layout that earlier versions could only read live HR from.) |
| **WHOOP 5.0 / MG** | 🧪 **Live heart rate works** (confirmed on real hardware). Pick "WHOOP 5.0 / MG" before connecting — and see the pairing note below, because you can't just scan for it. Deeper 5/MG metrics (recovery, strain, sleep) are still being mapped; there's an opt-in **Settings → Advanced** toggle for 5/MG owners who want to help document the protocol. |
| **Oura Ring (Gen 3 measured; Ring 5 reported)** | 🧪 **In the tree, gated — not a supported strap.** Pairs on **iOS / Android only** and reads real overnight data — heart rate, sleep stages, skin temperature, SpO₂, motion. The ring's night feeds the scorer, so a ring-only day gets a **Sleep** and a **Strain** score but **no Recovery** (it needs an HRV baseline the ring cannot provide), and some metrics are permanently out of reach. See **Oura ring support** below before you expect anything from it. |

> ### WHOOP 5.0 / MG analysis limits
>
> MOVA's analysis screens and algorithms can only be as complete as the sensor inputs it can
> reliably decode. On WHOOP 5.0 / MG, important overnight inputs remain unavailable or incomplete:
>
> | Input / output | Current direct-from-strap status |
> |---|---|
> | Sleep duration / detection | Limited; can fall back to heart rate when motion is sparse |
> | Sleep stages | Approximate and not reliable while full overnight motion and cardiorespiratory inputs remain incomplete |
> | Skin temperature | Raw values decode on supported historical layouts; not available consistently across 5/MG firmware |
> | Blood oxygen / SpO₂ | Not recoverable offline from current time-multiplexed PPG data |
> | Overnight HRV and respiratory rate | Incomplete unless sufficient R-R intervals are captured |
>
> In short: seeing the Sleep, Health, Readiness, or Insights screens doesn't mean their deepest
> analysis is available from a WHOOP 5.0 / MG alone yet — scoring and correlations can't conjure a
> measurement the strap hasn't given up. Decoding these inputs reliably is what we're working on, and
> it's the prerequisite for the full 5/MG picture. We'd always rather tell you that straight.
>
> ### Pairing a WHOOP 5.0 / MG — read this first
>
> A WHOOP strap holds an encrypted Bluetooth **bond with only one device at a time**, and yours is
> normally bonded to the **official WHOOP app** on your phone. **You can't just scan for it in MOVA** —
> if the strap is still bonded to the WHOOP app, MOVA's pairing is refused and the strap log shows
> *"Encryption is insufficient"* / *"bond refused."* (Live **heart rate** is the exception — it rides the
> standard Bluetooth heart-rate profile, so it streams without a bond. But pairing — needed for the
> deeper features — does not.)
>
> **To pair properly:**
> 1. **Close the official WHOOP app** on your phone (fully quit it, or turn that phone's Bluetooth off) so
>    it isn't holding the bond.
> 2. **Put the strap in pairing mode** — on a 5.0/MG, **tap the band repeatedly** (firm taps on the
>    sensor) until the **LEDs flash blue**.
> 3. In MOVA: **Live → choose "WHOOP 5.0 / MG" → Scan & Connect.** Success looks like
>    *"CLIENT_HELLO acked — link established"* in the strap log (not *"bond refused"*). It can take a
>    couple of attempts.
>
> **Only one device at a time.** Because the strap holds a single bond, don't leave it connected to your
> phone *and* your Mac (or the WHOOP app) at once — live heart rate will still show on all of them
> (that rides the bond-free standard profile), but **none** of them will have the real encrypted bond.
> If HR streams fine yet **buzz, alarm, double-tap and history don't work**, that's the tell: the strap
> isn't truly bonded to this device. Free it from everything else, then pair here.
>
> Bonding to MOVA may take the strap's bond away from the WHOOP app, so the official app might need to
> re-pair afterwards. This is the **hardest part of 5/MG support** — if it refuses, you're almost
> certainly still bonded to the WHOOP app (or another device); free the strap and retry.

The app always tells you what's live now versus still building, both in onboarding and on each screen.

### Oura ring support

MOVA has **clean-room** support for the **Oura Ring** in the tree. It is not a shipped, supported
strap and it is not on the same footing as a WHOOP 4.0 — parts of it are permanently limited by
what the ring will hand over. It reads real
data from a ring you own, over Bluetooth, with no Oura account and no Oura cloud — the same rules as
everything else here.

**Which ring.** Every row in the table below was measured on a **Gen 3**. The framing, the auth
handshake and the event-record dictionary are the same across Gen 3, Ring 4 and Ring 5
([`docs/OURA_PROTOCOL.md` §7.2](docs/OURA_PROTOCOL.md)); what changes per generation is the MTU, which
characteristics are discovered and the live-HR enable command set — verified on Gen 3, expected the same
on 4/5. A **Ring 5** has been reported working over that path (#2075: pairing/auth, live HR and
inter-beat intervals, skin temperature, battery), which is marked per row as *Ring 5 ✓*. Nothing has
been run on a **Ring 4** yet. The two rows marked *not possible from this data* are about what the ring
banks, not which ring banks it, so they hold across the three until a newer ring is shown transmitting
true beat-to-beat intervals.

> **Not affiliated with Oura.** Independent interoperability work with hardware you own. "Oura" is
> used only to identify that hardware. MOVA does not use, decompile, or redistribute any Oura app
> code, and does not bypass any login, paywall, or DRM.

**⚠️ macOS pairing needs a factory-reset ring.** Pairing an Oura ring that is still Bluetooth-bonded
to a phone (i.e. its only prior bond is with the official Oura app) reproducibly hangs on macOS —
`connect()` is issued cleanly and no CoreBluetooth callback ever arrives. Factory-resetting the ring
from the official Oura app first, then pairing with MOVA on macOS, works. Documented in
[`docs/OURA_PROTOCOL.md` §3.8](docs/OURA_PROTOCOL.md).

| Input / output | Status |
|---|---|
| **Overnight heart rate** | ✅ Works. Reconstructed from the ring's banked inter-beat intervals; validated against a WHOOP strap worn the same night. *Ring 5 ✓* (intervals stream). |
| **Sleep stages & timeline** | ✅ Works. Uses the **ring's own** hypnogram rather than re-staging it, so the stages are Oura's, shown in MOVA's Sleep screen. |
| **Skin temperature** | ✅ Works. *Ring 5 ✓* |
| **Motion** | ✅ Stored. |
| **Live wear status** | ✅ Works — MOVA can tell whether the ring is on your finger. |
| **Live heart rate** | 🟡 Partial. Only one of the ring's channels ever arrives near-live, and it is quality-filtered, so it does not tile continuously the way a chest-strap or WHOOP feed does. *Ring 5 ✓* |
| **SpO₂** | 🟡 Mostly there. The ring's own overnight SpO₂ percentage is decoded, stored and drawn on the Deep Timeline, and MOVA can switch the ring's SpO₂ sensing on from its own Test Centre (iOS/macOS) — no Oura account needed. A nightly **Blood Oxygen** number (the per-sample ceiling-at-100 mean the wire's positive bias calls for) is available behind the SpO₂ candidate display toggle in Settings, default off; it has round-matched the value the Oura app displays on every paired night measured so far (4 of 4), which is why it is still labelled a candidate rather than promoted to a scored metric. |
| **Recovery / strain score on a ring-only day** | 🟡 **Sleep and Strain, not Recovery.** The ring's own hypnogram feeds the scorer (#1183), so a ring-only day gets a Sleep score and a Strain score (from the ring's banked and live HR — light on exercise HR, which stays server-gated, see the last row). **Recovery does not score:** it requires an HRV baseline, and the ring's banked intervals cannot give one (see the HRV row), so the Today screen shows no Recovery on a ring-only day. |
| **Step count** | 🚧 Estimated only, and not shown as a step count. The ring does **not** transmit a step total MOVA can read; what exists is a research estimate derived from activity intensity, which over-reads badly on very active days. |
| **HRV (RMSSD / SDNN) and the Rhythm screen** | ❌ **Not possible from this data.** The ring banks its intervals in records rather than sending true beat-to-beat values, which inflates HRV spread beyond anything physiological. MOVA **refuses** to show a number here rather than showing a plausible-looking wrong one. |
| **Respiratory rate** | ❌ **Not possible from this data**, for the same reason — it is derived from beat timing, and the ring's banked intervals carry no breathing signal (shuffling them at random produces the identical answer). The Oura app shows respiration because it computes it from data the ring does not transmit. |
| **Exercise / activity heart rate** | ❌ Server-gated by Oura's cloud; unreachable on a MOVA-only pairing (but see the Auth Key note below). |

> ### Optional: pairing with your ring's own Auth Key
>
> There are two ways to pair. The **standard** path provisions **MOVA's own** key, which requires a
> factory reset of the ring and carries **none** of your Oura account's server-side entitlements.
>
> The **Advanced** path reuses the `auth_key` the genuine Oura app already holds for **your own** ring,
> extracted from **your own** local iPhone backup (Apple's standard, unencrypted backup — no jailbreak,
> no decryption bypass). Because that key is tied to your account, the ring keeps whatever cloud
> configuration the real app already unlocked for it, which is what makes otherwise server-gated
> streams (SpO₂, Exercise HR, real steps) start arriving. Step-by-step recipe:
> [`docs/OURA_PROTOCOL.md` §3.7](docs/OURA_PROTOCOL.md).
>
> **Read the limits honestly before counting on it:**
>
> - It **requires an active paid Oura membership** at the time you enable each feature. These are
>   account-side entitlements; MOVA cannot set them, and a free account does not carry them.
> - **What happens after a membership lapses is untested.** We don't know whether the unlock persists,
>   needs a server re-check, or reverts. Treat it as good for the period actually tested (one billing
>   month), not as permanent.
> - It **does not unlock the ❌ rows above.** HRV and respiratory rate are limited by what the ring's
>   interval stream physically contains, not by an entitlement — no key changes that.
> - Treat the key like a password. MOVA stores it locally (Keychain / EncryptedSharedPreferences) and
>   transmits it nowhere.

### What to expect when you start

MOVA computes your scores on your own device, so like any recovery wearable it
needs a little data before everything fills in:

- **Live heart rate** shows the moment the strap connects.
- **Strain and sleep** appear after you've worn it and synced — the strap's last
  ~14 days offload automatically over the first few minutes.
- **Recovery** needs a few nights for the app to learn your personal baseline,
  then sharpens each night. WHOOP makes you wait for the same reason.
- **In a hurry?** Import your WHOOP export in Data Sources and your full history
  fills in about a minute.

---

## Architecture

The repository is split into platform-pure Swift packages plus a macOS app target.
All packages declare both `.iOS(.v16)` and `.macOS(.v13)`; framework-specific UI is
guarded with `#if canImport(UIKit)` / `#if canImport(AppKit)`.

```
Strand/                  macOS SwiftUI reference app (this is what you build)
Packages/
  WhoopProtocol/         BLE frame parsing, CRC, command/event/packet decode
  OuraProtocol/          clean-room Oura ring BLE protocol (framing, auth, decoders, driver)
  PolarProtocol/         Polar PMD decoder (HR / PPI / ECG / ACC streams)
  WhoopStore/            GRDB/SQLite persistence (migrations, streams, caches)
  StrandAnalytics/       HRV / recovery / strain / sleep / correlation math
  StrandImport/          WHOOP CSV + Apple Health importers
  StrandDesign/          SwiftUI design system (palette, components, charts)
  MovaLocalAccess/       local read-only data-access layer (on-device, no network)
Tools/Backfill/          CLI tool for backfilling decoded data
Fixtures/                sample WHOOP export for tests
```

### `WhoopProtocol` — the protocol-support core

Platform-pure (no CoreBluetooth import) so it runs in tests and CLI tools
unchanged. It implements the on-wire frame format for both strap generations,
so MOVA can speak to a device you own:

```swift
public enum DeviceFamily: String, Sendable, CaseIterable {
    case whoop4   // CRC8 (poly 0x07) header check; service 61080001-…
    case whoop5   // CRC16-Modbus header check, "puffin" packet types; service fd4b0001-…
}
```

Decoding is schema-driven (`Resources/whoop_protocol.json`) and includes CRC8,
CRC16-Modbus, and zlib CRC-32 implementations, frame framing, value
interpretation, and historical-stream reassembly. The app layer (`Strand/BLE/`,
`Strand/Collect/`) wraps these UUID *strings* in `CBUUID` and handles bonding,
offload, and live notifications.

### `WhoopStore` — local SQLite via GRDB

Everything is stored on-device in SQLite (using
[GRDB.swift](https://github.com/groue/GRDB.swift)). The schema is a versioned
migrator (`Database.swift`, currently past `v28`). Examples of decoded-stream
tables created in `v1`–`v3`:

```sql
CREATE TABLE hrSample      (deviceId TEXT, ts INTEGER, bpm INTEGER, PRIMARY KEY(deviceId, ts));
CREATE TABLE rrInterval    (deviceId TEXT, ts INTEGER, rrMs INTEGER, PRIMARY KEY(deviceId, ts, rrMs));
CREATE TABLE spo2Sample    (deviceId TEXT, ts INTEGER, red INTEGER, ir INTEGER, PRIMARY KEY(deviceId, ts));
CREATE TABLE skinTempSample(deviceId TEXT, ts INTEGER, raw INTEGER, PRIMARY KEY(deviceId, ts));
CREATE TABLE respSample    (deviceId TEXT, ts INTEGER, raw INTEGER, PRIMARY KEY(deviceId, ts));
```

Later migrations add server-derived metric caches (`sleepSession`, `dailyMetric`),
cursors, a raw frame outbox, and more.

### `StrandAnalytics` — transparent, on-device math

Pure, database-free analyzers. Each is documented and grounded in published
methods (and is explicitly an approximation, not a reproduction of any proprietary
model):

| File | Computes |
|---|---|
| `HRVAnalyzer.swift` | RMSSD + SDNN from R-R intervals (Task Force 1996), with range + Malik ectopic filtering. |
| `RecoveryScorer.swift` | A 0–100 recovery score: HRV-dominant z-score + logistic composite vs personal baselines. |
| `StrainScorer.swift` | A 0–21 logarithmic strain scale from %HRR (Karvonen) and Edwards / Banister TRIMP. |
| `SleepStager.swift` | Sleep/wake detection + approximate 4-class staging from cardiorespiratory + gravity features. |
| `CorrelationEngine.swift` | Pearson r, OLS regression, day-aligned and lagged correlations between two series. |
| `WorkoutDetector.swift`, `Baselines.swift`, `BehaviorInsights.swift`, `AnalyticsEngine.swift` | Workout detection, rolling baselines, behavioral insights, and the per-day orchestrator. |

### `StrandImport` — bring your own history

- **WHOOP CSV export** (`WhoopExportImporter.swift`): header-name-driven, tolerant
  parser for `physiological_cycles.csv`, `sleeps.csv`, `workouts.csv`, and
  `journal_entries.csv`, from a folder or `.zip`. The same schema covers WHOOP 4 /
  5 / MG.
- **Apple Health export** (`AppleHealthImporter.swift`): a **streaming** SAX parser
  (`XMLParser`) for `export.xml` (which can exceed 1 GB), with correlation-dedupe,
  unit normalization (e.g. SpO₂ fraction → %), and sleep-stage mapping.
- **Nutrition CSV** — a tolerant importer for daily-nutrition exports from
  **Cronometer** and **MacroFactor**, so calories and macros line up alongside your
  recovery and sleep on a shared timeline.

### `StrandDesign` — the SwiftUI design system

Palette, typography, motion, and reusable components/charts (`RecoveryRing`,
`StrainGauge`, `Hypnogram`, `Sparkline`, `TrendChart`, `YearHeatStrip`,
`StrandCard`, `StatePill`, …) — no external UI dependencies.

---

## Quickstart (macOS)

**Requirements:** macOS 13+, Xcode 15+ (Swift 5.9), and a Mac with Bluetooth. To
pair live, you need your own WHOOP strap; to just explore, you can import a CSV /
Apple Health export instead.

The Xcode project is generated from [`project.yml`](project.yml) with
[XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
# 1. Clone
git clone https://github.com/evoveotech/mova.git MOVA
cd MOVA

# 2. (Re)generate the Xcode project from project.yml
brew install xcodegen   # if you don't have it
xcodegen generate

# 3. Open and run
open Strand.xcodeproj
# Select the "Strand" scheme → Run (⌘R). The built app is named MOVA.
```

Notes:

- Bundle id `com.evoveo.mova`, product name **MOVA**, sandboxed with the
  Bluetooth and user-selected-files entitlements.
- Swift Package Manager resolves the only third-party dependencies automatically:
  **GRDB.swift** (SQLite) and **ZIPFoundation** (export unzip).
- Run the tests from Xcode (the `StrandTests` target + each package's test target),
  or per-package with `swift test` inside `Packages/<Name>/`.

To explore without an Xcode project, the packages build on their own:

```bash
cd Packages/WhoopProtocol && swift build && swift test
```

---

## Contributing

MOVA verifies **local-first**: every gate CI runs is mirrored by
[`Tools/check.sh`](Tools/check.sh), and a pre-push hook runs it on every `git push`
so a red pipeline never reaches the remote. One-time setup per clone:

```bash
Tools/install-hooks.sh    # wire the pre-push gate into this clone
Tools/check.sh --quick    # smoke-test the always-on gates
```

`Tools/check.sh` is diff-scoped — it runs every gate your change would trigger in
CI and skips the rest (see `Tools/check.sh --help` for `--all`, `--skip`, `--base`).
A push is blocked until the gate is green; the full contributor flow, what each
gate covers, and the merge process live in
[`docs/CONTRIBUTING.md`](docs/CONTRIBUTING.md#before-you-push).

---

## How your data flows

```
WHOOP strap ──BLE──▶ Strand/BLE + Strand/Collect ──▶ WhoopProtocol (decode)
                                                          │
WHOOP CSV   ─┐                                            ▼
Apple Health ├─▶ StrandImport (parse) ──────────▶ WhoopStore (local SQLite)
Nutrition CSV┘                                            │
                                                          ▼
                                            StrandAnalytics (recovery/strain/
                                            HRV/sleep, on-device)
                                                          │
                                                          ▼
                                          Strand (SwiftUI) + StrandDesign
```

Every arrow stays on your machine unless you sign in. With a **MOVA account**, a copy of the synced
tables additionally travels over TLS to MOVA's own backend — your device stays the authority, the
server keeps your data available on every device you own.

---

## Privacy

**You choose where your data lives.** Sign in with a MOVA account and your synced data is stored on
MOVA's own backend — over TLS, per-user isolated, with right-to-erasure and data-export endpoints
(GDPR Art. 17/20 — see [`docs/SYNC_PROTOCOL.md`](docs/SYNC_PROTOCOL.md)). Prefer no account?
Everything works fully offline: strap data, imports, and computed metrics stay in a local SQLite
database on your device and leave only through an export or a network feature you deliberately
configure (e.g. Android's default-off one-way push to your own endpoint). Details in
[`docs/PRIVACY_SECURITY.md`](docs/PRIVACY_SECURITY.md).

The [canonical network inventory](docs/PRIVACY_SECURITY.md#11-network-paths-canonical-inventory)
explains what each feature sends and how to control it. The default-on release check sends no
health data and never installs an update. AI requests can include health summaries with your
consent; exports and platform services have their own boundaries.

---

## Attribution

MOVA is derived from [NOOP](https://github.com/ryanbr/noop) and maintained by **Evoveo Tech**.
See [Attribution](ATTRIBUTION.md) for the upstream contributors and projects. MOVA contains no WHOOP proprietary code,
firmware, logos, or assets, and performs no DRM circumvention. Third-party components
and protocol-research provenance are credited in [`NOTICE`](NOTICE).

---

## Disclaimer

MOVA is an independent, unofficial interoperability product of Evoveo Tech. It is
**not affiliated with, endorsed by, or connected to WHOOP, Inc.** All references to
"WHOOP" are nominative — used only to identify the third-party hardware MOVA
interoperates with.

**MOVA is not a medical device.** Heart rate, HRV, recovery, strain, sleep stages,
SpO₂, respiratory rate, and skin temperature are **approximations** computed from
published methods. They are not clinically validated and are not medical advice. Do
not use them to diagnose, treat, or make health decisions — consult a qualified
professional.

Provided **as-is**, with **no warranty**, for internal Evoveo Tech use. You
use it at your own risk.

---

## License

MOVA is licensed under the **PolyForm Noncommercial License 1.0.0** — see
[`LICENSE`](LICENSE). © Evoveo Tech. Free for personal and other non-commercial
use — read it, run it, fork it, contribute. Commercial use is not granted.

---

## Docs

**[Documentation index](docs/README.md)** — installation, everyday use, contributing, architecture,
analytics and protocol research, grouped by what you need to do. Release history and design records
are listed separately from current guides.

---

## Activity

A live snapshot of the last 30 days — issues, pull requests, pushes, and the people moving MOVA
forward.

---
*MOVA is built and maintained by Evoveo Tech under the PolyForm Noncommercial License 1.0.0.*
