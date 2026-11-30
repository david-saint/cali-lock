# Implementation Plan: CaliLock — Progressive Calisthenics-Gated Screen Locking

## Goal Description

Design and build **CaliLock** (working title), a personal cross-device Apple ecosystem application (**macOS + Apple Watch + iOS**, targeting your local **macOS 27.0.1 / Xcode 27.2** toolchain) that periodically locks your screens and unlocks them through verified **5, 10, or 15-minute calisthenics sessions**.

Rather than launching directly into rigid 15-minute lockouts that cause beginners to suffer soreness, resent the app, and uninstall within a week, this plan integrates **three foundational pillars** before writing Phase 1 production code:

1. **Evidence-Based Habit & Progressive Intensity Design** — Separates daily **Anchor Calisthenics Sessions** (starting at 5 min and earning progression to 10 → 15 min via readiness gates) from brief **60–90 sec sedentary-break "exercise snacks,"** while ramping lock cadence and strictness progressively without triggering psychological reactance or overuse injury.
2. **High-Quality Curated Calisthenics Data (`CalisthenicsCatalog v1`)** — A schema-validated, zero-equipment-first (apartment-quiet) exercise knowledge base with 4-tier leverage progression ladders, machine-readable Apple Vision joint-angle specifications, and Apple Watch physiological metadata (plus optional pull-up bar / parallettes unlocks).
3. **Adaptive Dual-Mode Hybrid Verification** — Fuses on-device **Apple Vision (`DetectHumanBodyPoseRequest`)** with live **Apple Watch (`HKWorkoutSession`)** biometrics, weighting Pose vs. Heart Rate per exercise type and degrading gracefully if either sensor is unavailable.

---

## Research Foundation: Preventing Beginner Burnout & Abandonment

Before locking down a single schedule, behavioral science and exercise physiology point to **four predictable failure modes** that cause sedentary users to abandon exercise-gated screen blockers:

| Failure Mode | Research Basis | Concrete Design Countermeasure in CaliLock |
| :--- | :--- | :--- |
| **Overtraining & DOMS Shock** | Untrained beginners need 6–10 hard sets/movement pattern/week and 48h recovery between heavy loads; tendons lag behind muscle strength by **6–8 weeks**. Firing a 15-min workout every 90 min would equal 60–90 min/day of intense calisthenics → tendonitis and quitting. | Split locks into **1–2 Daily Anchor Sessions (5 → 10 → 15 min)** with alternating A/B movement patterns + brief **60–90 sec Exercise Snacks** (Gibala et al., >90% adherence) between anchors. Cap weekly hard sets per pattern. |
| **Psychological Reactance** | Brehm's Reactance Theory shows blunt *"Access Denied"* walls feel like external coercion, sparking anger, loophole hunting, and the *"what-the-hell"* uninstall spiral. | Frame every lock as autonomous user agency (*"Your 5-min reset is ready — pick Floor or Standing Quiet"*). Include a 1-tap **"Sore / Low Energy? Swap to Active Recovery"** path that still unlocks via verified gentle mobility. |
| **Motivation Crashes** | Fogg's Behavior Model ($B = MAP$): motivation is high at 9 AM and crashes by 4 PM. High-friction locks during low-motivation states get force-deleted. | Keep Stage 1 friction low (5-min Tier 1 leverage, 30s work / 30s rest, 2–3 Reps in Reserve). Never jump stages purely on a calendar date—require **Readiness Gates** (completion rate & low snooze rate). |
| **Workflow Sabotage** | Locking someone out mid-Zoom call or during an urgent deploy destroys trust immediately. | Automatic **active mic/camera detection** + `EventKit` calendar deferral on macOS, a mandatory **2-minute heads-up countdown**, and an **Exercise Debt** valve (borrow 15 min now → add +2 min next anchor) instead of an all-or-nothing trap. |

### The 4-Stage Coupled Progression Ladder

Both **workout capacity** (5 → 10 → 15 min) and **lock interval intensity** ramp together only when the user passes objective readiness gates:

| Stage & Name | Target Window | Anchor Workout (Strength) | Between-Anchor Locks (Snacks) | Lock Strictness & Escape Valve | Readiness Gate to Advance |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Stage 1: Ignition** | Weeks 1–2 | **5 min** · 1×/day · Tier 1 leverage · 30s work / 30s rest | Every **120 min** · 60s posture/mobility snack | **Soft Lock:** 2 free snoozes/day (15m) + 1-tap Active Recovery swap + 1 proactive Pause/day (defers; not during the heads-up; not when it would push the due lock out of today) | ≥ 8 of last 10 days completed; avg RPE ≤ 7/10; < 25% snooze rate (snooze rate counts reactive snoozes only) |
| **Stage 2: Momentum** | Weeks 3–4 | **10 min** · 1×/day (or 2×5m split) · Tier 1–2 · 35s / 25s | Every **90 min** · 75s standing snack | **Firm Lock:** 1 free snooze/day; 2nd snooze adds **+2m Debt** to next anchor + 1 proactive Pause/day (defers; not during the heads-up; not when it would push the due lock out of today) | ≥ 10 completed 10m anchors; form score ≥ 80%; low debt balance |
| **Stage 3: Resilience** | Weeks 5–6 | **Daily Wave:** 5m morning warm-up + **15 min** afternoon anchor · Tier 2–3 · 40s / 20s | Every **75–90 min** · 90s light squat/mobility | **Strict Lock:** 0 free snoozes; debt-only override (30s hold + reason tag, max 1/day) + 1 proactive Pause/day (defers; not during the heads-up; not when it would push the due lock out of today), resume time 30m/1h/2h | ≥ 12 completed 15m anchors; ≥ 6 weeks tendon prep elapsed |
| **Stage 4: Mastery** | Week 7+ | **15 min** full calisthenics circuit · Tier 3–4 (+ optional pull-up/parallette pack) · 45s / 15s | Configurable **60–90 min** sedentary break snacks | **Strict + Optional Partner PIN:** full kiosk + optional friend-held iOS Screen Time PIN + 1 proactive Pause/day with the Stage 3 rules (defers; not during the heads-up; not when it would push the due lock out of today), resume time 30m/1h/2h | Self-sustaining; periodic deload week every 5th week (−30% volume) |

Never lock on launch: nothing fires earlier than launch + one interval, and every lock gets its 2-minute heads-up. The one exception: a relaunch later the same day with a lock already due (no snooze or pause active) waits at most 10 minutes, so quitting and relaunching cannot push a lock out. The day's first launch keeps the full interval.

> [!TIP]
> **Graceful Regression (Anti-Streak-Death):** If the user misses 3 consecutive days (illness, travel, crunch week), CaliLock automatically steps down one stage for 3 "re-entry" days rather than resetting a streak to zero or slamming them with an overdue 15-minute strict lock.

---

## High-Quality Calisthenics Dataset (`CalisthenicsCatalog v1`)

Open JSON datasets like `yuhonas/free-exercise-db` and `RepDB/exercise-dataset` provide general muscle tags and text descriptions, but lack **three data layers** essential for this system: (1) strict bodyweight leverage progression trees, (2) Vision 2D/3D joint-angle geometry with form-error thresholds, and (3) Apple Watch isometric-vs-cardio sensor weights.

We will author a curated, versioned **`CalisthenicsCatalog.json`** (32 exercises: **28 zero-equipment apartment-quiet baseline movements** + **4 optional pull-up bar / parallette unlocks**) organized across **6 balanced movement patterns** so consecutive sessions rotate load safely:

| Movement Pattern | Tier 1 (5m Ignition) | Tier 2 (10m Momentum) | Tier 3 (15m Resilience) | Tier 4 (15m Mastery / Optional Gear) |
| :--- | :--- | :--- | :--- | :--- |
| **Push (Horizontal/Vertical)** | Wall Push-Up | Incline Desk/Chair Push-Up | Knee Push-Up / Standard Push-Up | Diamond Push-Up / Pike Push-Up / Parallette Dip* |
| **Pull & Posture** | Standing Wall Angels | Standing Scapular Retractions | Prone Floor Y-T-W Raises | Towel Doorway Row / Pull-Up* / Negative Pull-Up* |
| **Squat (Knee-Dominant)** | Chair-Assisted Box Squat | Full Bodyweight Squat | Split Squat (Static) | Reverse Lunge / Bulgarian Split Squat / Tempo Squat |
| **Hinge (Posterior Chain)** | Standing Hip Hinge (Hands on Hips) | Floor Glute Bridge | March Glute Bridge | Single-Leg Glute Bridge / Hamstring Walkout |
| **Core (Anti-Extension)** | Dead Bug (Slow) | Bird-Dog Hold | Forearm Plank (Isometric) | Hollow Body Hold / Side Plank |
| **Cardio & Mobility (Snacks)** | March-in-Place + Shoulder Rolls | Quiet Step-Jacks / Calf Raises | High-Knee March / Squat-to-Reach | Quiet Mountain Climbers / Step-Back Burpee |

*\*Unlocked only when the user enables the optional Pull-Up Bar / Parallettes toggle AND has ≥ 6 weeks of baseline tendon prep.*

### Machine-Readable Exercise Schema (Example Entry)

Every exercise in `CalisthenicsCatalog.json` carries strict verification geometry, biometric weighting, and progression links:

```json
{
  "id": "pushup_incline_t2",
  "name": "Incline Desk Push-Up",
  "pattern": "push",
  "tier": 2,
  "equipment": ["none"],
  "quietApartmentSafe": true,
  "requiresFloorMat": false,
  "minWeeksTendonPrep": 1,
  "regressionId": "pushup_wall_t1",
  "progressionId": "pushup_standard_t3",
  "visionSpec": {
    "cameraView": "side",
    "trackingMode": "isotonicRep",
    "primaryTriplet": ["shoulder", "elbow", "wrist"],
    "sideSelection": "higherConfidence",
    "upThresholdDeg": 155,
    "downThresholdDeg": 95,
    "hysteresisDeg": 12,
    "minRepDurationSec": 1.2,
    "maxRepDurationSec": 8.0,
    "formChecks": [
      {
        "id": "plank_line",
        "triplet": ["shoulder", "hip", "ankle"],
        "minValidDeg": 155,
        "maxValidDeg": 185,
        "faultCue": "Keep hips in line — avoid sagging"
      }
    ],
    "minJointConfidence": 0.55
  },
  "watchSpec": {
    "expectedMET": 3.8,
    "poseWeight": 0.70,
    "watchWeight": 0.30,
    "targetHRDeltaOverRestingBPM": 18,
    "wristFlexionArtifactRisk": "high",
    "expectedWristAccelBand": "low_cyclic"
  },
  "coaching": {
    "framingCue": "Stand sideways to camera with hands on sturdy desk edge",
    "cues": [
      "Brace core and keep a straight line from heels to shoulders",
      "Lower chest smoothly for 2 seconds until elbows pass 90 degrees"
    ]
  }
}
```

---

## Adaptive Dual-Mode Hybrid Sensor Fusion Architecture

### 1. Adaptive Per-Exercise Weighting & Graceful Degradation

Different calisthenics exercises produce wildly different sensor signatures—an isometric **Forearm Plank** produces minimal wrist movement and modest heart-rate lift (making Vision pose dominant), whereas **Jumping Jacks** or **Pull-Ups** produce high HR elevation and wrist motion even when the camera loses framing.

For each active work interval, `HybridFusionEngine` computes an adaptive effort score $S \in [0, 1]$:

$$S = w_{\text{pose}} \cdot P_{\text{quality}} + w_{\text{watch}} \cdot B_{\text{effort}}$$

- **Both Sensors Active (Default):** Uses each exercise's calibrated weights (`Forearm Plank`: `0.85 Pose / 0.15 Watch`; `Bodyweight Squat`: `0.65 Pose / 0.35 Watch`; `Quiet Mountain Climbers`: `0.45 Pose / 0.55 Watch`; `Optional Pull-Up`: `0.30 Pose / 0.70 Watch`). Unlock requires completing the target interval duration with average fused score $S \ge 0.72$ (allowing genuine beginner fatigue/pauses without failing them unfairly).
- **Watch Disconnected / Dead Battery:** Automatically re-normalizes to `1.0 Pose / 0.0 Watch` and displays an unobtrusive *"Watch offline — Camera verification active"* indicator.
- **Camera Occluded / Away from Desk:** Automatically re-normalizes to `0.0 Pose / 1.0 Watch`, requiring **both** sustained heart-rate lift above resting baseline (`HKQuantityType.restingHeartRate`) AND `CMMotionManager` wrist activity (preventing false unlocks from sitting still with high caffeine HR).
- **Thermal & Battery Governor:** Vision runs on Apple's Neural Engine at **12 FPS @ 720p** by default, observing `ProcessInfo.thermalStateDidChangeNotification` to step down to 8 FPS if an iPhone hits `.serious` during a 15-minute session.

### 2. Multi-Device Architecture & Telemetry Transport

```mermaid
flowchart LR
    subgraph Shared["CaliLockCore (Swift Package)"]
        Catalog["CalisthenicsCatalog.json"]
        Prog["ProgressionEngine + LockPolicyEngine"]
        PoseEval["PoseAngleEvaluator (State Machine)"]
        Fusion["HybridFusionEngine (Adaptive Weights)"]
    end

    subgraph Watch["CaliLockWatch (watchOS)"]
        HK["HKWorkoutSession + LiveBuilder"]
        HRFilter["Wrist-Artifact HR Filter"]
        LANAdv["NWListener Bonjour (_calilock._tcp)"]
    end

    subgraph Mac["CaliLockMac (macOS Direct App)"]
        Kiosk["KioskLockController (.screenSaver)"]
        CallDet["ActiveCallDetector + EventKit"]
        MacCam["AVCapture 12 FPS + Vision Pose"]
        LANRx["NWBrowser LAN Receiver"]
        Agent["LaunchAgent (KeepAlive)"]
    end

    subgraph iOS["CaliLockiOS (iOS + Extensions)"]
        FC["FamilyControls + ManagedSettings"]
        DAM["DeviceActivityMonitor Extension"]
        iOSCam["iPhone Vision Pose + HK Mirror"]
    end

    CK["CloudKit Private DB (Schedule + Unlock Tokens)"]

    HK --> HRFilter --> LANAdv
    LANAdv -- "Direct LAN <100ms" --> LANRx
    HRFilter -- "HK Workout Mirror" --> iOSCam
    MacCam --> PoseEval
    LANRx --> Fusion
    PoseEval --> Fusion
    Fusion --> Kiosk
    Fusion --> CK
    CK --> FC
    DAM --> FC
    Agent --> Kiosk
```

### 3. Cross-Device Lock & Unlock Sequence

```mermaid
sequenceDiagram
    participant Sched as Local Schedules (Mac + iOS)
    participant Mac as CaliLockMac (Kiosk)
    participant Watch as CaliLockWatch (LAN)
    participant iOS as CaliLockiOS (ManagedSettings)
    participant CK as CloudKit Private DB

    Note over Sched: Deterministic lock fires offline on both devices
    Sched->>Mac: Arm 2-min heads-up (checks mic/camera/calendar)
    Sched->>iOS: DeviceActivityMonitor applies .all(except:) shield
    Mac->>Mac: Raise .screenSaver NSWindow + PresentationOptions
    Mac->>Watch: Connect via Bonjour (_calilock._tcp)
    loop Every work interval (5 / 10 / 15 min)
        Mac->>Mac: Vision Pose @ 12 FPS -> rep/hold state machine
        Watch->>Mac: Stream {bpm, wristRMS, activeKcal} @ 1 Hz
        Mac->>Mac: HybridFusionEngine updates live progress ring
    end
    Mac->>Mac: Target met -> release the kiosk lock
    Mac->>CK: Write signed WorkoutCompletionToken
    CK-->>iOS: Sync completion record -> clear ManagedSettingsStore shield
```

---

## Approved Decisions (Locked for Phase 1)

All review gates and open questions have been confirmed by the user:

- **Project Name & Workspace:** `CaliLock` inside a dedicated project folder (`~/clients/playground/CaliLock` or `~/clients/CaliLock`, opened as the active Antigravity workspace).
- **Split Anchor + Exercise-Snack Cadence:** Approved — 1–2 daily Anchor strength sessions (5 → 10 → 15 min with 48h muscle-pattern rotation) paired with 60–90s sedentary snacks between anchors.
- **macOS Emergency Escape Valve:** Approved — deliberate 15-second continuous hold of `Ctrl+Opt+Cmd+Esc` (or 32-character recovery phrase) logs an emergency override.
- **Active Hours Window:** Default `09:00 – 21:00`, fully configurable (start/end time + weekday/weekend schedule) in settings.
- **Audio Coaching:** Included in Phase 1 — on-device `AVSpeechSynthesizer` voice cues for rep counts, form-error alerts, and 3-2-1 station transitions during floor exercises.
- **Apple Developer Readiness:** Phase 1A (`CaliLockCore`) and Phase 1B (`CaliLockMac`) require \$0 and build locally on Xcode 27.2; Phase 2 (`CaliLockWatch` + `CaliLockiOS`) uses the user's \$99/yr Apple Developer Program Team ID.

---

## Proposed Changes

Implementation is structured into **two clean build phases** inside the `CaliLock` project root (`~/clients/playground/CaliLock` or `~/clients/CaliLock`) so we prove data quality, Vision pose accuracy, and macOS kiosk locking before layering Watch + iOS Screen Time signing.

---

### Component 1: `CaliLockCore` — Shared Swift Package (Phase 1A)

Pure Swift 6 package with zero UIKit/AppKit coupling, enabling 100% deterministic unit testing across macOS, iOS, and watchOS.

#### [NEW] `Packages/CaliLockCore/Package.swift`
Swift 6 multi-platform package targeting `macOS(.v15)`, `iOS(.v18)`, `watchOS(.v11)` with bundled `CalisthenicsCatalog.json` resource.

#### [NEW] `Packages/CaliLockCore/Sources/CaliLockCore/Resources/CalisthenicsCatalog.json`
Curated 32-exercise dataset (28 zero-equipment apartment-quiet + 4 optional pull-up/parallette progressions) spanning 6 movement patterns and 4 leverage tiers, complete with Vision angle specs, Watch MET/HR weights, and coaching cues.

#### [NEW] `Packages/CaliLockCore/Sources/CaliLockCore/Models/ExerciseSpec.swift`
Strict `Codable` & `Sendable` data models (`ExerciseSpec`, `VisionPoseSpec`, `FormCheckRule`, `WatchBiometricSpec`, `MovementPattern`, `EquipmentFlag`).

#### [NEW] `Packages/CaliLockCore/Sources/CaliLockCore/Vision/PoseAngleEvaluator.swift`
Pure-math biomechanical state machine evaluating normalized 2D/3D joint coordinates:
- `calculateAngle(a:b:c:)` via `simd` vectors
- Hysteresis-buffered `isotonicRep` counter with `minRepDurationSec` anti-shake rejection
- Continuous `isometricHold` timer (accumulates valid seconds only while alignment stays inside bounds, e.g., plank `165°–185°`)
- `rhythmicCadence` detector for standing cardio/snacks

#### [NEW] `Packages/CaliLockCore/Sources/CaliLockCore/Fusion/HybridFusionEngine.swift`
Adaptive dual-mode verifier combining `PoseFrameResult` and `WatchTelemetrySample`:
- Per-exercise weight lookup (`poseWeight` + `watchWeight`)
- Resting-HR baseline normalization + `wristAccelRMS` movement floor (prevents HR-only spoofing)
- Automatic sensor-dropout re-weighting (`bothActive` / `poseOnly` / `watchOnly`)

#### [NEW] `Packages/CaliLockCore/Sources/CaliLockCore/Progression/ProgressionEngine.swift`
Implements the 4-stage ladder (`ignition5m` → `momentum10m` → `resilience15m` → `mastery15m`):
- Evaluates readiness gates (10-day rolling completion %, avg form score, RPE/soreness logs, snooze ratio)
- Enforces **6-week tendon adaptation gate** before unlocking Tier 4 / pull-up/dip stresses
- Enforces **48-hour movement-pattern recovery** when assembling daily A/B circuits
- Triggers **graceful 3-day regression** after 3 missed days and **deload week** every 5th week

#### [NEW] `Packages/CaliLockCore/Sources/CaliLockCore/Scheduling/LockPolicyEngine.swift`
Computes lock intervals, Anchor vs. Exercise-Snack dispatch, free snooze allowance, Exercise Debt ledger (`+2 min` per borrowed skip, capped to avoid runaway debt), and 1-tap Active Recovery substitutions.

---

### Component 2: `CaliLockMac` — Native macOS App (Phase 1B)

Direct-distributed (non-sandboxed) SwiftUI + AppKit menu-bar application delivering full-display kiosk locking and live webcam verification.

#### [NEW] `Apps/CaliLockMac/Locking/KioskLockController.swift`
Manages borderless `NSWindow` overlays across every connected `NSScreen` at `.screenSaver` level, applies `NSApplication.PresentationOptions` (`[.hideDock, .hideMenuBar, .disableProcessSwitching, .disableForceQuit, .disableSessionTermination, .disableHideApplication]`), re-asserts options on focus changes, and wires the 15-second emergency escape valve.

#### [NEW] `Apps/CaliLockMac/Locking/ActiveCallDetector.swift`
Queries CoreAudio input-device active state + `EventKit` calendar busy/meeting blocks so locks defer automatically until 2 minutes after an active call finishes.

#### [NEW] `Apps/CaliLockMac/Vision/VisionPosePipeline.swift`
`AVCaptureSession` configured at 720p with explicit frame-dropping to **12 FPS** feeding `DetectHumanBodyPoseRequest` into `PoseAngleEvaluator`, plus `ProcessInfo.thermalState` monitoring and Continuity Camera support.

#### [NEW] `Apps/CaliLockMac/Telemetry/WatchLANReceiver.swift`
`NWBrowser` discovering `_calilock._tcp` Bonjour endpoints advertised by `CaliLockWatch`, decoding 1 Hz JSON biometric packets into `HybridFusionEngine`.

#### [NEW] `Apps/CaliLockMac/Persistence/LaunchAgentInstaller.swift`
Generates and bootstraps `~/Library/LaunchAgents/com.saint.calilock.plist` (`KeepAlive = true`, `RunAtLoad = true`) with clean install/uninstall toggle inside Preferences.

#### [NEW] `Apps/CaliLockMac/UI/LockOverlayView.swift`
Calm, distraction-free full-screen workout view in the dark Studio Black look (CALI demonstrating the move on a lit stage, station rail, live joint-angle gauge from the camera skeleton, Apple Watch live BPM, autonomous *"Swap to Active Recovery"* button); the active hours window is set in Preferences.

#### [NEW] `Apps/CaliLockMac/Audio/AudioCoach.swift`
Lightweight on-device `AVSpeechSynthesizer` voice coach (debounced so form alerts don't spam) announcing rep counts, hip-sag/depth corrections, and 3-2-1 work/rest transitions when the user is on the floor facing away from the screen.

---

### Component 3: `CaliLockWatch` — watchOS Companion (Phase 2A)

#### [NEW] `Apps/CaliLockWatch/Workout/CalisthenicsWorkoutManager.swift`
Runs `HKWorkoutSession` (`.functionalStrengthTraining`) + `HKLiveWorkoutBuilder` alongside `CMMotionManager` wrist accelerometer sampling (`wristAccelRMS`).

#### [NEW] `Apps/CaliLockWatch/Workout/HeartRateArtifactFilter.swift`
Filters optical wrist-flexion spikes/dropouts (`maxDeltaJump = 35 BPM`, rolling median smoothing, bounds `40–210 BPM`) and reminds the user on high-risk exercises to slide the watch 1 inch above the wrist bone.

#### [NEW] `Apps/CaliLockWatch/Telemetry/MacBonjourStreamer.swift`
`NWListener` advertising `_calilock._tcp` (`includePeerToPeer = true`) for sub-100ms direct LAN streaming to the Mac, with automatic HealthKit Workout Mirroring fallback when away from Wi-Fi.

---

### Component 4: `CaliLockiOS` — iOS App & Screen Time Extensions (Phase 2B)

#### [NEW] `Apps/CaliLockiOS/ScreenTime/ScreenTimeManager.swift`
Handles `AuthorizationCenter.shared.requestAuthorization(for: .individual)`, `FamilyActivityPicker` allow-list configuration (Phone, Messages, Maps, emergency apps), and `ManagedSettingsStore` `.all(except:)` shielding.

#### [NEW] `Apps/CaliLockiOS/Extensions/DeviceActivityMonitorExtension.swift`
System background extension honoring the ≥ 15-minute `DeviceActivitySchedule` floor so shields engage deterministically even if the iPhone app is force-quit.

#### [NEW] `Apps/CaliLockiOS/Extensions/ShieldConfigurationExtension.swift` & `ShieldActionExtension.swift`
Custom shield screen displaying the active Anchor/Snack prompt and returning `ShieldActionResponse.openParentalControlsApp` to launch straight into the workout camera.

#### [NEW] `Apps/CaliLockiOS/Sync/CloudKitUnlockSync.swift`
Shared between macOS and iOS targets; writes and subscribes to `WorkoutCompletionToken` records in the user's Private CloudKit database so completing a workout on either device clears the lock on both.

---

## Verification Plan

### Automated Tests (`CaliLockCore` — Zero-Hardware CI Suite)

Executed via:
```bash
swift test --package-path Packages/CaliLockCore
```

1. **Catalog Data Integrity Suite (`CatalogValidationTests.swift`):**
   - Decodes every entry in `CalisthenicsCatalog.json` and verifies zero broken `regressionId` / `progressionId` references, zero progression cycles, valid `poseWeight + watchWeight == 1.0`, valid angle thresholds (`downThresholdDeg < upThresholdDeg`), and complete coverage of all 6 movement patterns across Tiers 1–4.
2. **Biomechanical Pose State Machine Suite (`PoseAngleEvaluatorTests.swift`):**
   - Feeds synthetic joint trajectories (clean squats, shallow half-reps, rapid fake shaking `< 1.2s`, sagging-hip push-ups, and drifting planks) and asserts exact rep counts, fault flags, and valid hold durations.
3. **Adaptive Hybrid Fusion Suite (`HybridFusionEngineTests.swift`):**
   - Verifies per-exercise weighting (Plank vs. Jumping Jacks), Watch-offline fallback to Camera-only, Camera-occluded fallback to Watch HR + wrist motion, and rejection of stationary elevated-HR spoofing.
4. **8-Week Behavioral Progression Simulator (`ProgressionEngineTests.swift`):**
   - Simulates a sedentary beginner across 56 virtual days: verifies Stage 1 (5m) → Stage 2 (10m) → Stage 3 (15m) readiness promotion, tendon-prep lock on Tier 4 before Week 6, 48-hour pattern rotation, Exercise Debt caps, and graceful 3-day missed-day regression.

### Manual Hardware Verification

1. **Phase 1B (macOS Kiosk + Webcam Pose):**
   - Trigger a 5-minute Stage 1 lock on a multi-monitor setup; verify `Cmd+Tab`, Mission Control, Dock, and `Cmd+Opt+Esc` are blocked while the lock screen covers all displays.
   - Verify active microphone/Zoom call automatically defers a scheduled lock by 2 minutes after call end.
   - Verify the 15-second emergency escape hold cleanly releases the lock and logs an override.
   - Perform a real 5-minute circuit (wall push-ups, box squats, dead bugs, wall angels) in front of the Mac webcam; verify rep counting accuracy, form-cue timing, and CPU/thermal headroom at 12 FPS.
2. **Phase 2A (Apple Watch Direct LAN + Artifact Filter):**
   - Start a Watch workout while locked on Mac; verify Bonjour auto-discovery connects within < 3 seconds and streams live BPM to `LockOverlayView`.
   - Perform push-ups and planks to verify wrist-flexion HR spikes are filtered smoothly and sensor-dropout fallback works when turning Watch Wi-Fi/BT off mid-set.
3. **Phase 2B (iOS Screen Time + CloudKit Unlock Sync):**
   - Schedule a deterministic lock across Mac + iPhone; verify iPhone shields apps even after force-quitting `CaliLockiOS`.
   - Complete the workout on Mac and confirm `CaliLockiOS` clears the `ManagedSettingsStore` shield via the CloudKit `WorkoutCompletionToken` (and vice versa).
   - Run a full 15-minute iPhone camera session and monitor `ProcessInfo.thermalState` + battery delta (target: < 8% battery, no `.critical` throttling).
