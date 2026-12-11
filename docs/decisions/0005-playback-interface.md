# 0005: Playback and text/audio synchronization

Status: implemented 2026-12-06; accepted by the maintainer 2026-12-07: audio
output belongs to the application that renders the book.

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
- A SMIL file that cannot be read is left out of the timeline (the problem is
  put in the diagnostic and `complete` is false); running out of memory or of the
  unpacking budget still fails the build.
- A clip with an unreadable clock value or an end before its begin also makes
  `complete` false.
- Navigation targets may name a `par`, its `text`, a `seq` or an `audio`
  (Z39.86-2005 §8).
- At the end of the book, `next` gives nothing but `escape` and `ended` give
  `finished`, after which `play` does nothing until the player is moved or
  stopped (`Player.at_end`). A book whose segments are all skipped starts there.
