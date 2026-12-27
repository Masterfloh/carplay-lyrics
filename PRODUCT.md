# Product
<!-- impeccable:product-schema 1 -->

## Platform
ios

## Stack
User specified Swift, SwiftUI, WidgetKit, ActivityKit, AppIntents, XcodeGen, iOS 26 minimum. No external runtime dependencies.

## Users
One Spotify Premium listener with an iPhone 15 and wireless CarPlay in a 2025 Opel Grandland Electric. Development and sideloading happen on Windows.

## Product Purpose
Show the current and next synchronized lyric line on the CarPlay widget page. A Dashboard Live Activity is optional and unverified with Blitzer.de Pro.

## Operating Context
Setup and troubleshooting happen while parked or at home. Driving requires no phone interaction. Sideloadly free-account renewal is weekly. Three widget columns are available in the user's car.

## Capabilities and Constraints
English, MIT, public repository, no spend, backend, push, paid Apple account or CarPlay entitlement. Transparent high-contrast small widget. Big, Medium, Compact presets. Simulator tests must not be presented as car confirmation. Secrets stay out of reports and git.

## Product Principles
- Display uncertainty rather than invent timing.
- Keep widget operation independent of Live Activities.
- Make unsupported sharing and background suspension observable.
- Respect Spotify playback and battery life.

## Accessibility & Inclusion
Large bold text, at most two lyric lines, native controls, VoiceOver labels, Dynamic Type on phone. Long content needs a readable word-boundary excerpt when finite car space cannot fit the entire line.
