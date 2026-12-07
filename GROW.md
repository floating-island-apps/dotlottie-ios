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

The fork polls only while something consumes events: a player observer
(`subscribe`), or a running state machine, whose internal events open URLs and
which is the only state in which state machine observers are called. While it
polls, delivery is upstream's: the same 16 ms timer on the run loop of the
thread that created the player, callbacks there after the call that queued the
event. The timer is a `CFRunLoopTimer` added to that run loop explicitly, so a
state machine started from another thread still polls on the player's thread.

A player nobody listens to keeps no timer running. After each call that can
queue events, and whenever polling stops, it schedules one one-shot discard
16 ms out on its run loop (at most one pending), which drops what nobody
consumed: upstream's always-on timer drained within the same 16 ms. An observer
subscribing within that window, such as right after a synchronous load or after
a main-queue hop, still receives the pending events; one subscribing later never
sees stale ones, such as an earlier run's `onComplete`. An idle player schedules
nothing.

Loading another state machine while one runs releases, and so stops, the
running one; the fork then stops treating a machine as running (upstream kept
`isStateMachineRunning` set and ticked the new, unstarted machine).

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
