# Gigsieve

**A second opinion on every delivery offer.** Gigsieve is an iPhone app for delivery drivers. You start screen
watching once. When a delivery app shows an offer card, Gigsieve reads it on the phone and says **TAKE**,
**SKIP** or **CLOSE CALL**, judged by your own rules and your own history.

> Status: early prototype (Phase 2). Not on the App Store yet. Privacy: [PRIVACY.md](PRIVACY.md).

## What it does
- **Reads offer cards on the device.** Apple's Vision text recognition reads the card about once a second, and
  only when the screen changes.
- **Gives a verdict you can hear.** It speaks a short verdict and plays a haptic, with the main reason
  ("$1.21 a mile, under $1.50").
- **Free rules:** minimum $ per mile, minimum $ per hour, longest trip, minimum pay.
- **Pro model (prototype):** offer value = net pay now − what you would likely earn by waiting at this hour − account-metric costs.
  - It learns from your own online hours, including the empty ones.
  - It tracks how honest the shown tips were at each store.
  - It knows whether your week is below or above California's Prop 22 earnings floor.
- **Week view:** for each platform, where your week stands against the Prop 22 floor and how likely it is to stay there.

## What it never does
- **Never taps, accepts or declines for you.** It is advice only; you decide in your delivery app.
- **Never asks for your driver-account login** and never talks to any delivery platform's servers.
- **Never stores or sends screen images.** Only the recognised text of an offer card is kept, on your phone.
- **No server of ours.** The only network use is Apple's: buying Pro, and Apple Maps if the driver switches it on (off by default). A possible future, optional "Coach" subscription (cloud backup,
  AI shift summaries) is the only place where a server would be used. It is gated in code by
  [`CloudGate`](OfferKit/Sources/OfferKit/CloudGate.swift), with a daily cost cap.

## Not affiliated
Gigsieve is an independent project. It is not affiliated with, endorsed by or sponsored by any delivery or rideshare
platform. Platform names appear in the app only so you can say which app you are driving for. The sample offer cards
in this repository and in screenshots are our own made-up designs with invented store names.

## Prop 22 note
California's Proposition 22 guarantees app-based drivers, for engaged time, 120% of the applicable minimum wage plus
a per-mile amount ($0.37 in 2026). Tips don't count toward that floor. Gigsieve uses these figures to estimate,
and the rates are kept as data in [`Prop22.swift`](OfferKit/Sources/OfferKit/Prop22.swift). **This is information, not
legal or financial advice.** Your platform's statements are the source of truth.

## How it works
| Part | What it is |
|---|---|
| [`OfferKit/`](OfferKit) | All logic as a Swift package with tests: parser, value model, Prop 22 table, event ledger, opportunity model, weekly regime forecast, cost gate, frame-change gate, Vision OCR, synthetic card renderer. |
| [`Gigsieve/`](Gigsieve) | SwiftUI app: Live (verdict, watcher, sample offers), Week, Settings, first-run consent. |
| [`GigsieveWatcher/`](GigsieveWatcher) | ReplayKit Broadcast Upload Extension. It makes a 64×128 thumbnail about every 0.6 s, runs fast OCR on the band that changed, speaks the verdict, and hands only text to the app. Used on iOS 26. |
| [`Gigsieve/Watch/`](Gigsieve/Watch) | The shared watch pipeline, the iOS 27 in-app ScreenCaptureKit watcher, and the Live Activity controller. |
| [`GigsieveWidgets/`](GigsieveWidgets) | Live Activity: the latest verdict in the Dynamic Island and on the Lock Screen. |

CI:
- [`ios-testflight.yml`](.github/workflows/ios-testflight.yml): `swift test` for OfferKit (including OCR golden tests that render each sample card and read it back), then a signed build for TestFlight.
- [`screenshots.yml`](.github/workflows/screenshots.yml), started by hand: the demo tour on iPhone, iPad and iPhone Duo simulators.

Build locally on a Mac with Xcode 27:

```sh
brew install xcodegen && xcodegen generate && open Gigsieve.xcodeproj
cd OfferKit && swift test
```

## License
MIT. See [LICENSE](LICENSE).
