# Cutroom demo dry run on December 2

The native app has a passing simulator walkthrough on the current main commit. The real-video web backend also imported, transcribed, edited and exported the bundled recording successfully in this review. A physical iPhone run is still needed before declaring the phone demo ready.

## Choose the app to run

| Entry point | What it does |
| --- | --- |
| `ios/Cutroom.xcodeproj` in Xcode | Native SwiftUI app. Imports, analyzes, previews and exports on the phone. Follow `ios/README.md` for signing. |
| `python real_editor.py` | Real-video browser editor with a local Python, Whisper and FFmpeg backend. On the phone, use Safari at the computer's LAN address on port 8000. |
| `npm run dev` | Earlier React sample prototype. Sample cuts and playback are simulated; export produces an edit-plan JSON file. |

Run `python real_editor.py --check` in the Python virtual environment before the web demo. This downloads the speech model the first time. Keep the server computer awake. Import a short raw take before the meeting and keep a copy available for a fresh import.

## Checks completed

The source was retrieved at main commit `44b784cedb6010544b308c8e4403c3c1fc31b60b`. All 113 tracked files were verified against their Git blob hashes.

| Check | Evidence |
| --- | --- |
| JavaScript state and DOM interactions | 18 tests passed after the fixes below. Includes cuts, restoration, reorder, per-beat speed, preview requests, export-link creation, persistence and import state. These run in jsdom. |
| React production build | `npm run build` passed. |
| FFmpeg regressions | Five tests passed, one optional speech test skipped in the unit suite. Covers reordered audio/video, mixed speeds, 24 short intervals, acoustic silence and transcription retry. |
| Actual web speech recognition | Imported the bundled caffeine reel through HTTP and transcribed it with tiny English Whisper. Twelve transcript segments, no warning, about nine seconds for import and analysis in this environment. |
| Actual web render and export | Rendered source seconds 20–25 at 0.75×, followed by 0–4 at 1.5×. Expected 9.333s. Output audio and video were each 9.333s, the download returned HTTP 200, and FFmpeg decoded it successfully. Render took about 0.83s. |
| Safari media transport | Original footage responded to a `bytes=0-1` request with HTTP 206 and a correct Content-Range. This checks the server response, not Safari itself. |
| Native simulator tests | Main's GitHub Actions run 46979385418 passed 36 unit/media tests and two UI walkthroughs. The optional imported-video UI test was skipped. Includes the real MP4 export and middle-beat speed regression. |
| Native visuals | Inspected 21 screenshots from that CI run, including Room, transcript, review cards, Story, Pacing, Compare, export and deletion confirmation. |

## Fixes from this review

The web Room's style controls previously did nothing before a first import. They now respond, persist their values, and supply those values to the first imported project.

The web editor retained the previous project's reorder undo after importing a new project. Undo could insert old beat IDs into a different recording. Successful import now clears that undo and the previous inspection, text-editing and preview state. A DOM regression covers both fixes.

## Before handing over the iPhone

1. Install the current native app and open the built-in coffee project. Play it with the phone's audio audible.
2. Import a new 20–40 second raw video through Photos. Accept the speech permission request. Allow the first speech-model download to finish. Check that the words belong to that recording.
3. Tap a suggested cut, listen to it, choose Keep or Cut, then Undo. Switch between Transcript and One by one and verify both show the same decision.
4. Reorder two beats. Toggle the opening line if offered. Change the speed of a middle beat, then play across that beat's boundary.
5. Compare the original and edited versions. Export with captions off, save to Photos, and play the saved file in Photos. Repeat with captions on if that feature will be shown.
6. Return to Room, reopen the project, then quit and relaunch. Verify the edit persists. Try the same actions in a different order.

The bundled reel is already edited and has music underneath it, so it contains few removable pauses. A raw take gives clearer examples of filler words, pauses and restarts.

## Remaining demo checks

Physical iPhone speech recognition, Photos permissions, playback and save/share have not been verified in this workspace. The connected browser could not reach the command workspace, so this review has not completed a live browser click-through. The HTTP/media and DOM tests above have different coverage.

Match the final feature list against the requirements approved at the mentor meeting. In the native app, Review is inside Edit, Compare is read-only, and the opening switch moves a later sentence to the beginning. It does not choose between recorded alternative takes. The web editor offers detected alternative takes. Native pacing changes playback speed from 0.75× to 1.5×; the web controls support 0.5× to 2×. Neither current real-video implementation offers aspect-ratio or resolution selection.

The TA checklist also requires a brief explanation of the problem, a complete narrative scenario, realistic data, independent use on the intended device, and the ability to explain the design choices. Have at least two teammates at the meeting. Physical-device confirmation and the team's approved requirement list are needed to finish that check.

AI assistance for this review was provided by OpenAI ChatGPT/Codex. It retrieved the repository, reviewed the code and CI evidence, ran the local tests and actual-media HTTP checks, implemented the two web fixes and their regression, and wrote this report. The request was to clone and test both web and iOS flows against the TA demo requirements, perform a dry run and implement necessary fixes.
