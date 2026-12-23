# Study flow and motion

New sessions choose one city and follow its route. Explore/random-pin controls are removed; existing free-run history can still decode. The setup caps a solo session at the remaining journey distance and explains when this finishes the city, rather than reversing or sitting at the finish for an oversized session.

Tapping Start begins the timer, then presents a skippable private goal sheet. The timer deliberately continues while the person reflects. Dismissing the sheet is equivalent to skipping; saving never resets the clock. An ID check prevents a stale sheet changing a later session. Done above the keyboard, submit, and interactive scroll dismissal make the keyboard escapable.

The running avatar stays still by default. Settings → Motion → Animate running avatar turns bouncing/tilting on, and the choice is remembered. iOS Reduce Motion takes precedence. With either opt-out, no animation timeline is constructed for the sprite. The timer, Live Activity and map progress continue. Automatic map camera transitions also avoid animation when Reduce Motion is on.

Street View's existing stable snapshot inset remains. Look around opens Apple's navigable viewer, with a fixed initial scene and a Back to run action; dragging there does not fight each incoming route update. MapKit owns its attribution and road labels. The inset's X still hides it completely.

Journey contains You and all shared friend positions, with an explicit virtual-position recenter button. Friends links to that tab instead of duplicating the map. No physical location is requested.

## Validation

Tests cover the motion accessibility override and setting, post-start goal timing, and stale session identity. CI includes a native SwiftUI rendering attachment of the goal form and static avatar; this is component layout proof, not an end-to-end interaction test. The release gate still needs a signed phone for keyboard dismissal, system Reduce Motion, persistence across relaunch, Look Around dragging/coverage, background completion while a sheet is open, and a final-city short session.
