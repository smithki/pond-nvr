# The Timeline's lanes: how they move

The Timeline's ruler and lanes are drawings (`TimelineLanes.drawRuler`, `drawLanes`): a time axis, and a lane a
camera of what was recorded, its events, privacy, gaps, the present. Until now each was a SwiftUI `Canvas`, redrawn
every frame of a seek's glide, a zoom, playing and panning: within 60 Hz on an M6 after its drawing was made cheaper
(2026-11-14), with little to spare ([smoothness.md](smoothness.md)). This moves the drawing's motion to Core Animation,
as Events and Live were moved, for room to spare on slower Macs and at 120 Hz.

## What stays, what moves

- **Stays SwiftUI:** the labels (cameras, other Ponds' headings, folding, reordering by dragging), hover and its
  callout, scrubbing, the ruler dragged, two-finger panning, the lanes' vertical scroll; and where each Pond's rows
  are, as Ponds are chosen and folded (below).
- **Moves to AppKit (`LanesSurface`):** the ruler's drawing, the lanes' and the playhead's line. A drawing is made
  once, as an image, over the stretch in view and as much again either side, and moved by Core Animation; drawn again
  only when what it shows changes.

## Every case, as it was

| Case | The `Canvas` | The surface |
|---|---|---|
| A seek's glide, the view following the playhead, playing, panning | redrawn every frame, the view's start and length sprung (`.snappy(0.35)`) | the image moved through the same sprung start and length (sampled into keyframes), not redrawn |
| Zoom | redrawn every frame at each moment's length | the same: drawn frame by frame through the zoom (a picture scaled isn't the drawing at the lengths between), then an image again |
| Words held to the view's edges ("Private", "Not recorded" at the start of a bar's part in view; a camera's "… added"; "Recording starts" beside its line) | placed for each frame | layers of their own, placed by the same rules for each moment of a move (`EdgeLabel`) |
| What moves with the clock (today's recording growing at 1 h and 15 m; a kind of event fading; other Ponds' lanes waiting) | 30 times a second | the same, the view's stretch drawn 30 times a second while it lasts |
| Another day | goes where the model goes, at once (a day that has to be read first shows whole and without its playhead till it's read) | fades out as it's drawn, stays out till the day's read and its playhead placed, and fades in there (below) |
| A jump out of view (live from long ago, an event far off) | the lanes' crossfade | the same |
| A Pond's lanes folded away or opened, which Ponds are shown | the rows at once, the panel's height eased after them (0.35 s) | the rows move, in their parts (below) |
| A midnight's line | drawn at each midnight in view but one at the view's very start (the day's name is there still: half the line showed, a sliver down the lanes' edge) | the same: a layer of its own, there once it's inside the view (`EdgeLabel`) |
| Hover's outline, new events, recordings | redrawn | drawn again |
| The lanes' accent | the app's (the Mac's accent) | the same (drawn apart from the window, given it) |

Checked side by side with the `Canvas` in the demo (`tlprivacy`, `timeline-loop`; `tlponds` for the rows at rest), and
timed (`timeline`).

## Ponds chosen, a Pond folded: the rows in their parts

The rows come and go in parts (`LaneRows`): each other Pond's heading, and each Pond's cameras' lanes. A part is a row
of its names with a surface of its own beside them drawing its lanes, so names and lanes are one thing, moved together;
nothing's drawn for a move (a folded Pond's lanes are drawn already; rows leaving keep the drawing they had).

What happened is what moves ([motion.md](motion.md)), and nothing's ever drawn over anything else, or in two places:

| Change | What's seen | Moves or fades |
|---|---|---|
| A Pond's lanes folded away | they slide up into its heading, cut off at its edge, fading over the last of the way; their room closes a moment after them, what's below (and the panel's edge) following | moves: they've gone into the heading, to come out of it |
| Opened | their room's begun, then they slide down out of the heading | moves |
| Every Pond, from one | what's there moves to make the room, as one piece (as Live's tiles do); then the other Pond's heading fades in where it belongs, and its lanes come down out of it. (This Mac's lanes have no heading: they fade in where they belong) | the rows there move; the heading fades in (it wasn't anywhere); its lanes move out of it |
| One Pond, from every | the other Pond's lanes go up into its heading, which fades with the last of them; then its room closes, what stays moving there as one piece. (Folded already, only its heading fades; this Mac's lanes fade where they are) | the reverse |
| One Pond's lanes for another's (nothing that's seen staying; so too a folded Pond shown alone) | all the rows fade where they are, and the next fade in where they'll be; the panel's edge goes to its new height meanwhile (after the first have gone, when it's coming down over where they were; before the next come, when it's going up to make their room) | fades, one after the other, never both at once: nothing travelled |

How it's built:

- Each part's place is numbers SwiftUI moves (`LaneMotions`): the room it has, how far its lanes are up in their
  heading, how much it shows as it goes and as it comes; and for all the rows, how tall the panel's made for, and
  whether they're faded out for another set. Each is moved once (`LaneMotionSource`) and given to every part
  (`LaneBlockPlace`), to the rows' height and to the panel's, so everything reads the same numbers each frame.
- A part never shows with less than its room (`LaneMotions.shows`), whatever the numbers say mid-move: that's what
  keeps one off another.
- A move is steps (`LaneMoves.steps`: which number, where to, how, how long after the move begins), taken in their
  turns (`LaneRowsClock.take`) rather than put off inside the animations. One begun while another's under way leaves out
  the steps that one hadn't come to, and is worked out from what the parts have been told so far and what's still to
  be seen of them: lanes on their way up turn round, a Pond half faded comes back, springs carrying on from where
  they are.
- Only what's asked for moves: rows that come or go by themselves (a Pond heard from, a camera added), and the view
  opening, are placed at once; so is everything with motion reduced.
- While the panel's made for more rows than there are (fewer coming for more), the rows wait at its foot, moved there
  on whole pixels (`LaneRowsHeight`), not laid out there: laid out a hair's breadth on each frame, every row was drawn
  again, 20 to 30 ms a frame. What's over the rows (the playhead's line, the pointer's doings) reaches from the ruler to
  their foot whatever room is between, so the line never parts from its knob.
- Another Pond's "Recording starts", in its heading, shows as much as its lanes do at each moment (`HeadingSurface`):
  it goes into the heading with them and comes out with them. (When its Pond's first heard from mid-move, it's there at
  once, as its lanes' recordings are.)
- The kinds' chips, in the row the panel's height moves, come and go once the panel has its height
  (`LaneRowsClock.still`, told by the move; not so long after the kinds changed). They're the chips Events has, one row
  for both (`FilterChipRow`, FilterChips.swift): a count rolls to its new number as a ticker does, its chip's width and
  the chips after it following on the same clock; a chip going is drawn in toward its middle as it blurs and fades
  (its glass dissolving, the system's materialize), keeping the count it had, and then the others slide over; one
  coming has its place made, and grows from its middle into focus in it; several at once go together, then one slide.
  It's the chip's own glass that's drawn in, by its shape, and its words from inside it: glass takes no notice of a
  scale, a blur or a fade put on it from outside, nor do the words on it; and a still picture of the chip, put in its
  place to scale instead, shows in the frame it's put there (flatter and darker than the glass, its edge's light gone).

Checked in the demo with `tlponds` (each of these, changes made 0.15 s into the one before, a folded Pond hidden and
shown) and `tlstart` (the day another Pond began recording), the window recorded 60 times a second
(`scripts/motion-capture.sh`) and every frame of each looked at, at a day's zoom (and a Pond's coming and going at 15
minutes, where the lanes are drawn with the clock).

Timed by `tlponds` (2026-11-14, an M6; three runs of its twenty changes, the window not recorded; an answer is how long
the main thread took to come back): a Pond's lanes folding or opening, 7 to 12 ms at the slowest, never over 16; Ponds
chosen, 8 to 20 ms, one answer over 16 ms in 5 of the 36; a second choice made 0.15 s into the first, 14 to 28 ms, up
to three answers over 16. With the window recorded, 9 to 28 ms. Before (the lanes drawn again every frame of the
panel's resize; recorded): 40 to 90 ms, 12 to 19 answers over 16 ms, in all but the three changes to the other Pond
alone. What's left is for a later round: the late answers come at the choice itself, or about 0.1 s after it, when
the other Pond's data arrives mid-move and every part whose `RowShows` changed is drawn again in the one frame
(`LanesSurfaceView.update`).

## Another day

The day's buttons, the calendar, Today, and going live from another day (`TimelineModel.show(day:)`): the ruler, the
lanes, the playhead's line and other Ponds' "Recording starts" fade out as they're drawn (0.12 s), and fade in (0.18 s)
at the day's last recorded moment (or live), with its recordings and events. The cameras' names and the panel stay.
Nothing's seen of the way there. (It was two cuts: to the day whole, midnight to midnight, without its playhead, for as
long as the day took to read; then to its last recorded moment. The lanes' crossfade never showed.)

- The model says it's on its way (`changingDay`) from the day's being asked for till its playhead's placed. What it
  passes through meanwhile is as it was (no playhead, the day's noon in the middle).
- The surfaces fade themselves out when told (`LanesSurfaceView.fade`, by Core Animation) and take nothing in while
  they're out, so nothing's drawn of the way there; back, they draw the view where it is, once, and fade in. They stay
  the views they were (a day's change isn't counted a jump): the lanes made again at each of the two cuts were most of
  what a day's change took.
- A day gone by that's read already (a day or two back, as a rule) is shown from that at once: out and in, 0.3 s. It's
  read again 1.2 s later, so the days round it are read for the next step. Today, or a day not read, is read first, the
  lanes out a little longer (0.1 to 0.2 s more in the demo), but never out more than half a second: another Pond slow
  to answer, they come back with what there is (the day whole, no playhead), and the rest follows as it did.
- The filters' counts wait with the lanes (`dayCounts`) and roll to the day's as the lanes come back.
- A day asked for while another's on its way takes over from it: the lanes stay out, and come back at the last asked
  for.
- The `Canvas` isn't faded; it goes where the model goes. To a day read already that's one cut, to its last recorded
  moment; a day read first shows whole and without its playhead till it's read, as it did.

Checked in the demo with `tldays` (back a day and forward, two days back, back twice 70 ms apart, to today; at an hour's
zoom, paused and playing; from live, and live again from the day before), recorded 60 times a second and every frame of
each looked at; the lanes kept out half a second, with another Pond's answers held back three seconds.

Timed by `tldays` (2026-11-15, an M6; two runs, the window not recorded, each change watched for two seconds): 10 to
24 ms at the click, 8 to 19 ms as the lanes come back, 12 to 23 ms where they're drawn again after (their wide
drawings; a day read again whose stretch has moved on a day); none to two answers over 16 ms a change. Before (the
build before this, run straight after): 120 to 165 ms at the click and 60 to 115 ms again as the day was read, at a
day's zoom; 38 to 49 ms at an hour's; three to five answers over 16 ms a change.

## How it's built

- `TimelineLanes` isn't animated by SwiftUI on the surface (its range given as it ends up, with the transaction's
  animation); the surface animates, through SwiftUI's own spring, sampled.
- A drawing is `drawLanes` into an image (`ImageRenderer` of the same `Canvas`), at the window's scale. It's made
  again when what it's given differs from what it was drawn with (`LanesSurfaceView.Given`: its rows, what each shows of
  the model (`TimelineLanes.RowShows`), what's highlighted, the clock, the accent). The words in it are drawn once
  each and kept.
- There's a surface for the ruler, one for each part of the lanes, and one for the playhead's line over them all.
- A wide drawing's words by the view's edges, and its midnights' lines, aren't in it: they're layers, placed for each
  moment of a move by the rules the `Canvas` draws them by (`EdgeLabel`).
- Behind a setting (`timelineSurface`) till it's checked against the `Canvas`, case by case.
