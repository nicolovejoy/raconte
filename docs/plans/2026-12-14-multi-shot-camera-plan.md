# Multi-shot camera Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** On iOS, "Take Photo…" on an entry opens a camera that stays open: shoot, see the
shot join a strip, shoot again, press Done; then each shot goes through the crop screen.

**Architecture:** A pure `CameraShotRoll` holds the shots of one camera session. An
`AVCaptureSession` wrapper (`CameraSessionController`) produces JPEG bytes per shutter press.
`MultiShotCameraView` shows the viewfinder, shutter, strip and Done, and hands `[Data]` back.
`ImageCapturePickerSheet` enqueues every shot into the existing `PendingFramingQueue` once the
camera cover is down, so crop, add, tally and error handling are the code that exists today.

**Tech Stack:** SwiftUI, AVFoundation (`AVCaptureSession`, `AVCapturePhotoOutput`,
`AVCaptureDevice.RotationCoordinator`), Swift 6 strict concurrency, XCTest.

**Spec:** https://github.com/nicolovejoy/raconte/issues/195 plus two owner rulings of
2026-12-14: (1) our own viewfinder, not a re-presented system picker; (2) the crop screen runs
after Done, once per shot, as a library multi-pick does today. Shots are therefore held in
memory until cropped; quitting the app mid-session loses them. The owner accepted that.

## Global Constraints

- iOS only. Every new UI file is wrapped in `#if os(iOS)`. The macOS unit suite must still build.
- The journal cover sheet (`JournalCoverPickerSheet`) keeps `CameraCapture` untouched: a cover
  is one photo.
- The camera must never touch the audio session: add no audio input and set
  `session.automaticallyConfiguresApplicationAudioSession = false`. Audio is ground truth.
- Shots are JPEG (`AVVideoCodecType.jpeg`), taken from `AVCapturePhoto.fileDataRepresentation()`
  so the camera's EXIF (`DateTimeOriginal`, orientation) arrives intact. Each becomes
  `PendingFramingItem(id:data:type: .jpeg, origin: .camera)`.
- The camera surface is black. Every control on it pins `.environment(\.colorScheme, .dark)`.
- Text takes a `TypeRole` font (`Raconte/App/TypeScale.swift`), never a bare text style or size.
- A new source or test file needs `xcodegen generate` before it is built or run. Verify the
  executed test count went UP, not just the exit code.
- Unit tests (macOS), one line, foreground, Bash `timeout: 600000`:
  `xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'platform=macOS' -derivedDataPath "$PWD/.superpowers/dd" CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGN_ENTITLEMENTS="$PWD/Raconte/Raconte-nocloud.entitlements" test`
  Never `CODE_SIGNING_ALLOWED=NO` on macOS. Add `-only-testing:RaconteTests/<Class>` for one class.
- iOS compile check, one line, foreground, `timeout: 600000`:
  `xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'generic/platform=iOS' -derivedDataPath "$PWD/.superpowers/dd-ios" CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO build`
- Never background a build or test run. Never create or delete simulators. Never launch or
  drive `/Applications/Raconte.app`.
- Commits end with `Co-Authored-By: Claude Fable 5.2 <noreply@anthropic.com>`.
- Branch: `feat/195-multi-shot-camera`, which is stacked on `fix/210-mac-direct-image-pick`.
  Work in `/Users/nico/src/raconte` on that branch; do not create a worktree.

## Review Focus

1. The owner takes many shots (20+): each full JPEG is held in memory until cropped. Expected:
   no crash. `CameraShotRoll.limit` caps a session at 20 and the shutter disables at the cap
   (Task 1 test).
2. Camera permission denied or restricted. Expected: a plain message and a working Cancel,
   never a black screen with a dead shutter (Task 2, state `.denied`).
3. A double tap on the shutter. Expected: one shot per completed capture; the shutter is
   disabled while a capture is in flight (Task 2).
4. One shot of several fails to add. Expected: the others land, one alert, raised after the
   last crop cover is down (Task 3 tests).
5. The phone is rotated between shots. Expected: each photo is stored upright; the rotation
   angle is read at each shutter press, not once at start. No unit test can prove it; it is
   step 4 of the owner's device look.

---

### Task 1: The shot roll (pure)

**Files:**
- Create: `Raconte/Library/CameraShotRoll.swift`
- Test: `RaconteTests/CameraShotRollTests.swift`

**Interfaces:**
- Produces:

```swift
struct CameraShot: Identifiable, Equatable, Sendable {
    let id: UUID
    let data: Data          // the full JPEG
    let thumbnail: Data?    // ImageThumbnailer.generate(from: data, longEdge: 160); nil is allowed
}

struct CameraShotRoll: Equatable, Sendable {
    static let limit = 20
    private(set) var shots: [CameraShot]          // oldest first
    init()
    mutating func add(_ shot: CameraShot)          // no-op once isFull
    var count: Int
    var isEmpty: Bool
    var isFull: Bool                               // count >= limit
    var closeButtonTitle: String                   // "Cancel" when empty, else "Done"
    var countLabel: String                         // "" when empty, "1 photo", "N photos"
    var payload: [Data]                            // shots' data, oldest first
}
```

- [ ] **Step 1: Write the failing tests** in `CameraShotRollTests`:
  - `testAnEmptyRollOffersCancelAndNoCount`: `closeButtonTitle == "Cancel"`, `countLabel == ""`, `payload.isEmpty`.
  - `testShotsKeepTheirOrderAndTheCloseButtonTurnsToDone`: add shots with data `Data([1])`, `Data([2])`, `Data([3])`; `payload == [Data([1]), Data([2]), Data([3])]`, `closeButtonTitle == "Done"`.
  - `testCountLabelIsSingularThenPlural`: `"1 photo"` after one, `"2 photos"` after two.
  - `testTheRollStopsAtTheLimit`: add `limit + 1` shots; `count == 20`, `isFull`, and the 21st shot's id is absent from `shots`.
- [ ] **Step 2:** `xcodegen generate`, run `-only-testing:RaconteTests/CameraShotRollTests`. Expected: compile failure, `CameraShotRoll` not found.
- [ ] **Step 3:** Implement the two types.
- [ ] **Step 4:** Run the class. Expected: 4 tests, 0 failures.
- [ ] **Step 5:** Commit `feat(#195): a roll of camera shots, capped at twenty`.

### Task 2: The camera session and its screen (iOS)

**Files:**
- Create: `Raconte/Capture/UI/CameraSessionController.swift`
- Create: `Raconte/Capture/UI/MultiShotCameraView.swift`
- Modify: `project.yml` line 54, then regenerate (`Raconte/Info.plist` is generated and committed)

**Interfaces:**
- Consumes: `CameraShot`, `CameraShotRoll` (Task 1); `ImageThumbnailer.generate(from:longEdge:)`.
- Produces:

```swift
// CameraSessionController.swift, #if os(iOS)
@MainActor @Observable final class CameraSessionController {
    enum State: Equatable { case starting, running, denied, unavailable }
    private(set) var state: State                  // .starting initially
    private(set) var isCapturing: Bool
    nonisolated let session: AVCaptureSession
    func start() async       // requests .video access; configures back wide camera + photo output; startRunning off the main thread
    func stop()              // stopRunning off the main thread
    func capturePhoto() async -> Data?   // nil on failure, or when already capturing or not running
}

// MultiShotCameraView.swift, #if os(iOS)
struct MultiShotCameraView: View {
    let onFinish: ([Data]) -> Void   // called exactly once; [] means cancelled or nothing taken
}
```

The simulator has no camera and macOS never compiles these files, so this task has no unit
test. Its gate is the iOS compile check plus the reviewer reading it against the list below.

- [ ] **Step 1:** Implement `CameraSessionController`.
  - Authorization: `.authorized` proceeds; `.notDetermined` awaits `AVCaptureDevice.requestAccess(for: .video)`; anything else sets `.denied`. No back camera or a failed `addInput`/`addOutput` sets `.unavailable`.
  - `sessionPreset = .photo`; `automaticallyConfiguresApplicationAudioSession = false`; no audio input.
  - `capturePhoto` builds `AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])`, sets the photo connection's `videoRotationAngle` from an `AVCaptureDevice.RotationCoordinator`'s `videoRotationAngleForHorizonLevelCapture` at THAT moment, and returns `photo.fileDataRepresentation()` through a one-shot delegate bridged to `async`. The delegate object must be retained until its callback.
  - `isCapturing` is true from the call until the delegate reports; a call made while it is true returns nil without capturing.
- [ ] **Step 2:** Implement `MultiShotCameraView`.
  - Layout on black, ignoring safe areas: the preview (`UIViewRepresentable` whose layer is an `AVCaptureVideoPreviewLayer`, `videoGravity = .resizeAspect`) above a bottom bar with a horizontal thumbnail strip (newest scrolled into view), the count label, a round shutter, and the close button.
  - `@State` roll: `CameraShotRoll`. Shutter: `await controller.capturePhoto()`; on data, build the thumbnail off the main actor and `roll.add`. Shutter disabled when `controller.isCapturing || roll.isFull || controller.state != .running`.
  - Close button titled `roll.closeButtonTitle`; it calls `controller.stop()` then `onFinish(roll.payload)`.
  - `.denied`: the text "Raconte can’t use the camera. Allow it in Settings, under Privacy & Security, Camera." and the close button. `.unavailable`: "The camera isn’t available." and the close button.
  - `controller.start()` from `.task`; `controller.stop()` in `.onDisappear`.
  - Accessibility identifiers: `multiShot.shutter`, `multiShot.close`, `multiShot.strip`, `multiShot.count`, `multiShot.message`. The shutter's accessibility label is "Take photo".
- [ ] **Step 3:** In `project.yml` set `NSCameraUsageDescription: Take photos for your journals and entries.`, run `xcodegen generate`, and confirm `Raconte/Info.plist` carries the new string.
- [ ] **Step 4:** Run the iOS compile check. Expected: `BUILD SUCCEEDED`, no concurrency warnings from the two new files.
- [ ] **Step 5:** Run the macOS unit suite. Expected: 0 failures; the count equals Task 1's result (nothing here adds a test).
- [ ] **Step 6:** Commit `feat(#195): a camera that stays open, with a strip of what was taken`.

### Task 3: The entry sheet uses it

**Files:**
- Modify: `Raconte/Library/UI/ImageCapturePickerSheet.swift`
- Modify: `RaconteTests/PendingFramingQueueTests.swift`, `RaconteTests/CameraErrorRelayTests.swift`
- Modify: `docs/overview.md` (section 7, Images; and its next-steps list), `CLAUDE.md` (State, Next steps)

**Interfaces:**
- Consumes: `MultiShotCameraView(onFinish:)` (Task 2); `PendingFramingQueue`, `CameraErrorRelay`, `ImageCaptureBatch` as they are.

- [ ] **Step 1: Write the tests.** These pin behaviour the sheet now relies on with several
  camera items; the types already behave this way, so they pass on arrival. Prove each can
  fail by a temporary mutation, and name the mutation in the commit body.
  - `PendingFramingQueueTests.testACameraOnlyRunOfThreeNeverReadsAsALibraryBatch`: enqueue three `.camera` items; `beginResolving`/`finishResolving` each, the second with `landed: false`; `libraryBatchIsOver` is false after every step and `isEmpty` is true at the end. Mutation: make `enqueue` set `libraryBatchOpen = true` unconditionally.
  - `CameraErrorRelayTests.testAFailureMidRunIsRaisedOnceWhenTheLastCoverComesDown`: `cameraPresented()`; `addFailed()` is false; a second `addFailed()` is false; `coverDismissed()` is true; a further `coverDismissed()` is false. Mutation: make `addFailed` return true while the cover is up.
- [ ] **Step 2:** In the sheet, replace `@State private var pendingShot: Data?` with `@State private var pendingShots: [Data] = []`. The camera cover's content becomes `MultiShotCameraView { shots in pendingShots = shots; showingCamera = false }.ignoresSafeArea()`. Its `onDismiss` takes `pendingShots`, clears it, and enqueues one `PendingFramingItem(id: UUID(), data:, type: .jpeg, origin: .camera)` per shot, in order, with `enqueue(contentsOf:)`. `resolveHead` is unchanged. Update the type's doc comment: the #134 paragraph now says the camera stays open and the sheet returns with the tally after the crops. `import UIKit` and the `isSourceTypeAvailable(.camera)` guard stay.
- [ ] **Step 3:** Grep `Raconte RaconteTests RaconteUITests` for `pendingShot\b` and for comments that say a camera shot "dismisses" or is "one shot"; drive stale present-tense hits to zero.
- [ ] **Step 4:** Docs. `docs/overview.md` section 7 gains one sentence: on iPhone and iPad the camera stays open for several photos, and each is cropped after Done. Remove the #195 line from its next-steps list. `CLAUDE.md`: remove next step 4 and renumber; add a State bullet that the multi-shot camera is on `feat/195-multi-shot-camera`, awaiting an owner device look, in no build.
- [ ] **Step 5:** Run the macOS unit suite (expected: Task 1's count plus 2, 0 failures), the iOS compile check, and `ImageCaptureUITests` on the iPhone 17 simulator, one line, foreground, `timeout: 600000`:
  `xcodebuild -project Raconte.xcodeproj -scheme RaconteUI -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath "$PWD/.superpowers/dd-ui" -only-testing:RaconteUITests/ImageCaptureUITests test`
  Expected: 8 tests, 0 failures.
- [ ] **Step 6:** Commit `feat(#195): the entry's camera takes several photos in one go`.

## Owner device look (after a TestFlight build; not part of any task)

1. About shows the new build number.
2. Open an entry, Capture Image…, Take Photo…. Pass: a live viewfinder with a shutter.
3. Take three photos. Pass: each joins the strip, the count reads "3 photos", the camera stays open.
4. Turn the phone sideways and take a fourth. Press Done. Pass: the crop screen comes up four times; all four land upright in the entry.
5. Open one of the new photos' entry date suggestion. Pass: the shot carries today's date.
6. Start a recording, then take a photo in another entry if the app allows it. Pass: the recording is unbroken.
