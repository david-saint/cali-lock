<div align="center">
  <br />
  <img src="Assets/Mascot/Cali/Renders/app_icon/cali_lock_alpha_2k.png" alt="CaliLock mascot" width="116" />
  <br /><br />
  <h1>CaliLock</h1>
  <p><strong>Progressive, calisthenics-gated screen locking across Mac, iPhone, and Apple Watch.</strong></p>
  <p>
    <code>Swift 6</code> &nbsp;·&nbsp;
    <code>macOS 15+</code> &nbsp;·&nbsp;
    <code>iOS 18+</code> &nbsp;·&nbsp;
    <code>watchOS 11+</code> &nbsp;·&nbsp;
    <code>On-Device Vision &amp; HealthKit</code>
  </p>
  <br />
</div>

---

CaliLock periodically locks your screens and unlocks them only after verified bodyweight movement. Instead of dropping sedentary beginners straight into punitive 15-minute lockouts, it pairs a **readiness-gated 4-stage progression ladder** with **64 zero-equipment calisthenics movements** and **on-device Apple Vision + Apple Watch verification**.

Finish a reset on your Mac or your iPhone and private CloudKit unlock tokens clear both devices automatically. Camera frames are processed strictly in memory and never leave the device.

<br />

## Architecture & Sensor Fusion

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/architecture-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/architecture-light.svg" />
    <img alt="CaliLock cross-device architecture and hybrid sensor fusion diagram" src="docs/assets/architecture-light.svg" width="100%" />
  </picture>
</p>

Each exercise in `CalisthenicsCatalog.json` defines calibrated sensor weights (`w_pose + w_watch = 1.0`), joint-angle thresholds, and biometric targets. `HybridFusionEngine` continuously blends **Vision body-pose quality** (`P`) with **Apple Watch heart-rate lift and wrist acceleration** (`B`):

- **Both sensors active** — Weighted fusion (`S = w_pose · P + w_watch · B`) requiring a rolling average `≥ 0.72` across the station's target work duration.
- **Automatic failover** — Watch disconnect re-normalizes cleanly to camera-only (`1.0 / 0.0`); camera occlusion re-normalizes to Watch-only (`0.0 / 1.0`).
- **Anti-spoof & thermal safety** — Stationary elevated heart rate without wrist motion is rejected, optical wrist-flexion spikes are dampened, and Vision inference automatically steps down from **12 FPS → 8 FPS** under thermal pressure.

<br />

## Progressive 4-Stage Ladder

Most exercise-gated blockers fail in week one from DOMS shock, mid-meeting lockouts, or psychological reactance. CaliLock separates daily **Anchor Sessions** from brief **60–90 second Exercise Snacks**, and advances capacity only when objective readiness gates are met.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/progression-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/progression-light.svg" />
    <img alt="CaliLock 4-Stage Progressive Intensity Ladder" src="docs/assets/progression-light.svg" width="100%" />
  </picture>
</p>

Built-in safeguards keep the habit sustainable without breaking trust:

- **Meeting & call awareness** — Automatically defers macOS locks during active microphone/camera calls or calendar meetings, always preceded by a 2-minute heads-up.
- **Autonomous agency** — Pick **Floor** or **Standing Quiet** at lock time, take one proactive daily **Pause**, or tap **Active Recovery** when sore or low-energy to unlock with gentle mobility.
- **Exercise Debt & graceful regression** — Emergency snoozes add `+2 min` to the next anchor instead of locking you out of an urgent deploy, and missing 3 consecutive days steps down gently for re-entry instead of wiping streaks.

<br />

## 64-Exercise CALI 3D Catalog

Every exercise ships with a custom Blender-rendered **HEVC-with-alpha 3D demonstration loop**, 15-joint Apple Vision geometry rules, form-fault voice cues, and 4-tier leverage progressions across six movement patterns (**Push**, **Pull**, **Squat**, **Hinge**, **Core**, and **Cardio & Mobility**).

<p align="center">
  <img src="Assets/Mascot/Cali/Renders/demos_contact_sheet.png" alt="CALI 3D contact sheet showing all 64 calisthenics exercises and victory celebration" width="100%" />
</p>

<br />

## Repository Layout

| Module | Platform | Role |
| :--- | :--- | :--- |
| [`Packages/CaliLockCore`](Packages/CaliLockCore) | macOS · iOS · watchOS | Pure Swift 6 domain engine: 64-exercise catalog, `PoseAngleEvaluator`, `HybridFusionEngine`, `ProgressionEngine`, `LockPolicyEngine`, Partner PIN store, and CloudKit sync contracts. |
| [`Packages/CaliLockStudio`](Packages/CaliLockStudio) | macOS · iOS · watchOS | Shared Studio Black design system (`StudioPalette`, typography, timing strips, motion policies) and bundled CALI pose illustrations. |
| [`Apps/CaliLockMac`](Apps/CaliLockMac) | macOS 15+ | Menu bar agent, multi-display kiosk overlay, 720p webcam / Continuity Camera Vision pipeline, call deferral, LaunchAgent installer, and on-device / cloud TTS coach. |
| [`Apps/CaliLockiOS`](Apps/CaliLockiOS) | iOS 18+ | `FamilyControls` + `ManagedSettings` + `DeviceActivity` Screen Time app with front/rear Vision pose mirror, HealthKit Workout Mirroring receiver, and Partner PIN controls. |
| [`Apps/CaliLockWatch`](Apps/CaliLockWatch) | watchOS 11+ | `HKWorkoutSession` + `CMMotionManager` biometric streamer over Bonjour LAN / HTTP and HealthKit Mirroring, with live session cues on the wrist. |
| [`Assets/Mascot/Cali`](Assets/Mascot/Cali) | Blender 5.3 / Python | Procedural pose scripts, icon composer, contact sheets, and alpha-channel demo renders for CALI. |

<br />

## Building & Testing

### Run Swift Package Test Suites

```bash
swift test --package-path Packages/CaliLockCore
swift test --package-path Packages/CaliLockStudio
swift test --package-path Apps/CaliLockMac
swift test --package-path Apps/CaliLockiOS
swift test --package-path Apps/CaliLockWatch
```

### Build the macOS App Bundle

```bash
./Apps/CaliLockMac/Scripts/bundle-app.sh
```

### Build iOS & watchOS Apps in Xcode

```bash
# iOS Simulator build
xcodebuild -project Apps/CaliLockiOS/CaliLockiOS.xcodeproj \
  -scheme CaliLockiOS \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build

# watchOS Simulator build
xcodebuild -project Apps/CaliLockWatch/CaliLockWatch.xcodeproj \
  -scheme CaliLockWatch \
  -destination 'generic/platform=watchOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

> **Note:** On-device builds for `CaliLockiOS` (`FamilyControls`, `HealthKit`, `CloudKit`) and `CaliLockWatch` (`HealthKit`) require setting your own Apple Developer Team ID and bundle identifier prefix in `Apps/CaliLockiOS/project.yml` and `Apps/CaliLockWatch/project.yml`.

<br />

## Privacy

- **Zero video upload:** Camera frames are evaluated locally via Apple Vision (`VNDetectHumanBodyPoseRequest`) and discarded immediately.
- **Minimal sync:** Cross-device unlock sync writes only lightweight completion tokens and progression snapshots to your private CloudKit database.
- **Local secrets:** Optional TTS API keys, LAN pairing passcodes, and Stage 4 Partner PIN hashes are stored exclusively in the system Keychain.

---

<p align="center">
  <sub>Design and architecture documentation: <a href="docs/implementation_plan.md"><code>docs/implementation_plan.md</code></a></sub>
</p>
