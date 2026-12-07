# Grow's fork of dotlottie-ios

Fork of [LottieFiles/dotlottie-ios](https://github.com/LottieFiles/dotlottie-ios),
maintained by Floating Island for the Grow iOS and watchOS apps.

## Branches and tags

- `main` mirrors upstream. Update it from `upstream/main`; never commit to it.
- `grow` is upstream plus the changes below. Rebase it onto a new upstream
  release to update.
- Grow pins tags named `<upstream version>-grow.<n>`, cut from `grow`, for
  example `0.18.0-grow.1` on upstream `v0.18.0`.

## Changes from upstream

### No idle event-polling timer (`DotLottiePlayer`)

Upstream schedules a repeating 16 ms main-run-loop `Timer` in every
`DotLottiePlayer.init` and keeps it until the player is deallocated, so each
loaded animation wakes the main thread 60 times a second even while paused,
off screen or in the background. Grow keeps many players alive at once (tab bar
icons, avatars, watch faces of the app), so this costs CPU and battery on iOS
and especially on watchOS.

The fork drains the player's event queue right after each call that can queue
events: `load*`, `play`, `pause`, `stop`, `tick`, `render` and `setFrame`.
Observers therefore get their callbacks synchronously, during the call that
caused them, instead of up to 16 ms later. A running state machine still polls
on the timer, started by `stateMachineStart` and stopped by `stateMachineStop`,
because its events can arise outside those calls.

The core keeps at most 16 pending player events and drops the oldest, so the
queue cannot grow without the timer; draining after each call keeps callbacks
current instead of replaying stale events to a later subscriber.

`stateMachineStop` delivers the events stopping queues before it stops polling,
and loading another state machine stops a running one's polling first.

This is a candidate to send upstream.

### watchOS links the C++ runtime (`Package.swift`)

The watchOS slices of `DotLottiePlayer.xcframework` are static archives of
C++ code (ThorVG), while the iOS slices are dynamic frameworks that carry their
own C++ runtime. Upstream's manifest declares no C++ library, so any watchOS
target linking `DotLottie` fails with undefined `std::__1::` and `__cxa_*`
symbols. The fork links `c++` on watchOS only.

This is a candidate to send upstream.
