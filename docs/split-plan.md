# Should index.html be split?

## Short answer

Yes, but in a limited way, and it is not the most urgent fix in the repo.

Size is not the problem. `index.html` is 252 KB raw and 76 KB gzipped, which loads quickly even on mobile data. The real costs are maintenance ones. Every change, whether a CSS tweak, a course pin fix or a new feature, lands in the same file, so diffs are hard to read and two pieces of work in parallel will collide. The course data sits on two very long lines (14 KB and 30 KB), so a single pin correction shows up as a 30 KB changed line. And the browser cannot cache the stable parts (CSS, course data, libraries) separately from the parts that change weekly.

The bigger risk today is that the live database has drifted from `supabase/migrations/` and the `tour-brief` function is not in the repo at all. If the Supabase project were lost, the app could not be rebuilt. That is worth fixing before any split.

## What the file holds now

| Part | Lines | Size |
| --- | --- | --- |
| CSS | 8 to 247 | 28 KB |
| Markup (screens, dialogs) | 248 to 378 | 17 KB |
| Top 100 course data (`D`) | 383 | 15 KB |
| Application JavaScript | 384 to 1397 | 99 KB |
| Other SA course data (`OTH`) | 1398 | 30 KB |
| Application JavaScript (other courses, witnessing, corrections, tour planner) | 1399 to 1999 | 61 KB |

## Constraints that shape the split

The JavaScript relies on about 130 top-level `let`/`const` globals and 17 inline `onclick=` handlers in the markup. Converting to ES modules (`<script type="module">`) would give each file its own scope and break those handlers and the shared state unless the code is rewritten to export and import explicitly. That is a large, risky change for no user-facing gain.

There is also no build step, and that is a strength: deploying is "push the files". A split should keep it that way, so no bundler, no npm and no framework.

## Recommended plan

**Step 1. Pull out the CSS and data (low risk, do it).** Move the `<style>` block to `styles.css`. Move `D` and `OTH` to `data/courses.js` and `data/other-courses.js`, still as plain `const` assignments loaded by classic `<script>` tags before the app script, and reformat them to one course per line so a pin correction is a one-line diff. Leave the JavaScript as it is. `index.html` drops from 252 KB to about 180 KB of mostly app code, behaviour is unchanged, and the yearly Golf Digest ranking update becomes a data-only commit.

**Step 2. Move the app JavaScript into ordered classic scripts (medium risk, do it when the next big feature starts).** Split along the seams the file already marks with comments: core (auth, state, helpers, map), league and scoring, bookings, the 19th Hole board, extras (milestones, Hundred card, course of the month), other SA courses, witnessing, course corrections, and the tour planner. Load them as classic `<script src>` tags in that order so they keep sharing globals exactly as today. This is mostly cut and paste, but test every screen afterwards, because function declarations hoist across one inline script and will not hoist across separate files. Any code that calls a function defined in a later file before that file has loaded will fail.

**Step 3. Add cache busting.** With several files, a phone could load a new `index.html` alongside an old cached script. Add a version query string (`app.js?v=42`) and bump it on each release, or let the host set short cache headers.

**Not recommended for now:** moving to ES modules, a bundler, or a framework such as React or Svelte. They only pay off with several regular contributors or a test suite, and this project has neither.

## Suggested order of work

1. Capture the live schema and the `tour-brief` source into the repo (`supabase db pull`, `supabase functions download tour-brief`).
2. Step 1 of the split.
3. A short manual test checklist (sign in, log a round, book, post a photo, plan a tour) to run after every structural change.
4. Step 2, timed with the next large feature.
