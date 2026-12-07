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

The fork polls only while something consumes events: from the first observer
(`subscribe`, `stateMachineSubscribe`, `stateMachineInternalSubscribe`) or a
started state machine, whose internal events open URLs, until the last observer
unsubscribes and no state machine runs. While it polls, delivery is exactly
upstream's: the same 16 ms timer, callbacks on the main run loop after the call
that queued the event. The timer is added to `RunLoop.main` explicitly, so a
state machine started off the main thread still polls.

A player nobody listens to schedules no timer and drains nothing. The core
keeps at most 16 pending player events and drops the oldest, so the queue stays
bounded; a later first observer receives those pending events, as a subscriber
right after `DotLottieAnimation.init` does upstream.

An earlier version (`0.18.0-grow.1`, `0.18.0-grow.2`) drained events
synchronously after each call instead. Review found that this dropped `onLoad`
for observers subscribed after a synchronous load, reordered and re-entered
callbacks, and missed events from `setConfig`, `setAutoplay` and `setMarker`;
this design replaced it.

This is a candidate to send upstream.

### State machine release during polling (`DotLottiePlayerBridge.swift`)

Upstream bug, kept as a fix here: an observer that loads another state machine
from its callback releases the machine `pollEvents` is still polling, and
`handleStateMachineEvent` reads each event's strings again for every observer
after that. The fork stops polling a pointer that is no longer the current state
machine, and copies an event's strings once before calling observers.

This is a candidate to send upstream.

### watchOS links the C++ runtime (`Package.swift`)

The watchOS slices of `DotLottiePlayer.xcframework` are static archives of
C++ code (ThorVG), while the iOS slices are dynamic frameworks that carry their
own C++ runtime. Upstream's manifest declares no C++ library, so any watchOS
target linking `DotLottie` fails with undefined `std::__1::` and `__cxa_*`
symbols. The fork links `c++` on watchOS only.

This is a candidate to send upstream.
