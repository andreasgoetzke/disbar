# Display wake observations

Run `python3 scripts/observe-wakes.py --last 2h` after normal use. The script reads
local unified logs and power history and prints selected timestamps in UTC. It does not change settings,
record the screen, or initiate sleep. Each observation window ends at display
off, the next display on, or ten seconds, whichever comes first.

The script matches full wakes logged by `pmset` from ten seconds before display
on to one second after it, allowing for coarse timestamp precision. It excludes
scheduled wake requests and dark wakes. An unmatched event remains unclassified.
Run `python3 Tests/test_wake_observations.py` to check the parser.

## Baseline on macOS 27.3 (26C62), December 18, 2026

Four display-on events appeared in the two-hour sample. One had both of these
AXVisualSupportAgent messages in the observation window.

| Time relative to display on | Event |
| --- | --- |
| +617 ms | The agent requested a status item scene. |
| +622 ms | AppKit restored the menu extra as hidden and the agent chose to show it anyway. |
| +627 ms | The agent logged that it added the menu extra. |
| +637 ms | MenuBarAgent registered the scene. Its initial logged state was Background. |

A separate review of the scene logs supplied the first and last rows. The
scene name included “Presentation”, but the events described a connection
and lifecycle state. No frame presentation timestamp was established. A
three-hour follow-up matched none of the four display events to full wakes.

This is evidence that the saved hidden state was read and explicitly overridden
in this instance. None of these timings measure time on screen. Missing events in
the other windows do not establish that the icon stayed hidden. Display on
alone does not establish that the Mac slept. The installed development build
reported 1.4.0 and contained the dual-host changes. The logs do not identify
the Disbar build running during each event.

## Repeating the observation

Record the OS build, Disbar build, display refresh rate, and whether the session
was locked. Separate confirmed system sleep, display-only sleep and lock-only
trials. Use the power history (`pmset -g log`) to corroborate system sleep.
For visible duration, use a high-frame-rate external camera pointed only at the
menu bar. Count consecutive frames containing the icon and divide by the camera
frame rate. Record trials with no visible frames separately from unusable footage.
Keep footage local. Compare repeated trials under the same conditions before
drawing conclusions about release differences.
