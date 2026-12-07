# 0005: Playback and text/audio synchronization

Status: implemented 2026-12-06 under the maintainer's instruction to work
through the roadmap; the design has not been reviewed separately.

## Problem
SPEC §4.5 asks for playback position, duration, state, speed, navigation and
text/audio synchronization and events, without the library owning an audio
device or decoding audio.

## Decision
`src/playback.zig`:

- `Timeline` turns every SMIL file of a publication into one list of segments:
  an audio clip and/or a text target, with its place in book time.
- `Player` is a state machine over a timeline. The application's audio output
  is the clock: the application plays `current()`, reports the position it has
  reached in the audio file with `update`, and acts on the event that comes
  back. `ended` covers clips with no stated end and segments without audio.

The library never reads a clock, starts a thread or opens a device. `rate` is
stored for the application to apply.

## Rejected
Advancing by elapsed wall time inside the library: it drifts from the real
audio position and needs to know output latency.

## Limits
- A clip without `clipEnd` has unknown length, so `Timeline.complete` is false
  and book time after it is too early by that length.
- Escapable structures are recognised by DAISY 3 `end="DTBuserEscape..."` or by
  a `class` or `epub:type` naming a table, list, figure, note or sidebar.
- `end="DTBuserResume"` pauses are not performed.
