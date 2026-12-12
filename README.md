# SecVisual

**Use an iPhone or iPad as an extended display for your Mac.** SecVisual creates a separate Mac desktop, streams it to the nearby device, and sends touch and keyboard input back to that desktop. This is an **experimental preview**, tested locally on Apple hardware.

## What it does

- Creates a Mac extended display. You can move the pointer and windows onto it.
- Streams H.264 video to the SecVisual Receiver over an authenticated, encrypted local TCP connection.
- Accepts touch, two-finger right-click and scroll, and keyboard input from the Receiver to control the **Mac** desktop.
- Lets you stop the display while staying paired, or disconnect and pair again with a new six-digit code.
- Offers stream presets and an optional donation prompt. Declining a donation does not restrict the app.

SecVisual currently has one mode, **Seccond Screen**. It does not mirror or control iOS from the Mac. A USB cable does not automatically carry SecVisual video; the current stream uses the local network.

## Requirements and important limits

- A Mac running macOS 15 or later, and an iPhone or iPad running iOS/iPadOS 26 or later.
- Both devices on a reachable local network. The Mac needs Screen & System Audio Recording and Accessibility permissions; the Receiver needs Local Network access.
- The Mac display is created with **`CGVirtualDisplay`, a private macOS API**. Apple may change or remove it. This build is not suitable for the Mac App Store, and compatibility beyond the tested setup is not guaranteed.
- Closed-lid Mac operation has not been validated. SecVisual does not change macOS sleep or power policies.
- The macOS DMG contains the Host only. Build and install the iOS/iPadOS Receiver from source with your own Apple development signing team. No public iOS binary is included.
- The preview DMG is ad hoc signed and **not notarized for general distribution**. macOS may refuse to open it. Building from source is the supported path for testers until a Developer ID and notarized release exist.

## Build from source

The project was built with Xcode 27.2 and [XcodeGen](https://github.com/yonaskolb/XcodeGen). `project.yml` is the project definition; the generated `SecVisual.xcodeproj` is included for convenience.

```sh
xcodegen generate
xcodebuild -project SecVisual.xcodeproj -scheme SecVisualHost -destination 'platform=macOS' build
xcodebuild -project SecVisual.xcodeproj -scheme SecVisualReceiver -destination 'generic/platform=iOS' DEVELOPMENT_TEAM=YOUR_TEAM_ID CODE_SIGNING_ALLOWED=YES build
```

Use Xcode's Signing & Capabilities settings for your own team when installing the Receiver on a device. Keep signing identities, device IDs, and provisioning profiles out of commits and issue reports.

## Pair and use

1. Open SecVisual Host on the Mac and complete its permission guide. Restart it if macOS requires that for a newly granted permission.
2. Open SecVisual Receiver on the iPhone or iPad, choose the Mac, and enter the code currently shown on the Mac. Keep the Receiver in the foreground. Do not share pairing codes in logs or issues.
3. Choose **Seccond Screen** on the Mac. Move a window or pointer onto the new display.
4. Choose **Stop Mode** to remove the display while remaining paired, or **Disconnect** to end the session.

## Verification status

On 12 December 2026, both targets built and the Host and Receiver lifecycle suites passed. An iPad Air (5th generation) running the release Receiver displayed the Mac's extended desktop from a locally signed Host. The user confirmed that the new hover handler moves the Mac pointer when moving an iPad mouse/trackpad without pressing. The packaged Mac release binary itself has not been tested end to end; the physical session used a signed debug Host with the same effective low-latency encoder setting. The iPhone target built, but this release has not been retested end to end on a physical iPhone. These checks do not establish a measured latency or displayed FPS improvement. A before/after motion measurement under identical conditions is still needed.

The Mac capture pipeline uses ScreenCaptureKit and VideoToolbox. The Receiver builds H.264 sample buffers on a worker queue and enqueues them with `AVSampleBufferVideoRenderer`. The on-screen frame counter counts submitted samples, not confirmed displayed frames.

## Development

`Host/` contains the Mac app, `Receiver/` the iPhone/iPad app, `Shared/` the pairing protocol and session messages, `Tests/` the lifecycle and UI checks, and `Research/` small platform probes. Generated builds and local test logs are intentionally excluded from this repository.

Dependency license and notice files are in `ThirdPartyLicenses/` and included in the preview DMG.

This repository does not include a software license. Please contact the maintainer before redistributing modified binaries.
