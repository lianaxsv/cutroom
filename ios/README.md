# cutroom for iPhone

A native SwiftUI app. It edits real video on the phone: no Mac server, no Wi-Fi setup, no terminal.

Hi-fi prototype this follows: <https://www.figma.com/design/hGKfYyHpU6fwZH8OpKGkOh>

## Run it on an iPhone

You need a Mac with Xcode 26 and an iPhone on iOS 17 or later. iOS 26 gives the best transcription.

1. Open `ios/Cutroom.xcodeproj` in Xcode.
2. Xcode → Settings → Accounts: add your Apple ID if it isn't there. A free account works.
3. Select the **Cutroom** target → Signing & Capabilities → pick your team. If Xcode says the bundle identifier is taken, change it to something unique, for example `edu.upenn.cis4120.cutroom.yourname`.
4. Plug in the phone (or use the same Wi-Fi), pick it in the run destination menu, and press Run.
5. First run only, on the phone: Settings → General → VPN & Device Management → trust your developer certificate.

To keep your team ID out of the shared project file, put it in `ios/Local.xcconfig` instead (git-ignored):

```
DEVELOPMENT_TEAM = YOURTEAMID
CUTROOM_BUNDLE_ID = edu.upenn.cis4120.cutroom.yourname
```

With a free Apple ID the install expires after 7 days. Press Run again to renew it.

To try it without a phone, pick an iPhone simulator and press Run. Everything works there except speech recognition (see Limits).

## What it does

| Screen | What works |
| --- | --- |
| Room | Projects in two lists, In progress and Exported, the default cuts, and New cut (Photos, Files, or the built-in sample). Long-press a project to rename, reset or delete it. |
| Import | Copies the video into the app, measures silences, transcribes with word timings, splits it into beats, flags suggested cuts, applies the saved style. |
| Edit | The one place to keep or cut, with two views of the same suggestions. **Transcript**: cuts colored by reason; tap a cut to see why and keep it or cut it, tap a line to play from it, press and hold any line to cut it or fix its text. **One by one**: the same suggestions as cards; swipe left to cut, right to keep. A choice made in either view shows in the other, and the app remembers which view you used last. |
| Story | Hold and drag beats to reorder. Tap a beat to list its takes: record that part again with the camera or choose another video of it, then pick which recording plays. The original is always one of the choices. One switch, "Start the video with this line", opens on a strong line from later in the video; the line then plays once, at the start. |
| Pacing | Drag a beat's handle to change its speed (0.75× to 1.5×, pitch corrected). The timeline shows each beat's new length. |
| Compare | Original and edit side by side, how much shorter the edit is, and a "What changed" list grouped by kind (pauses, fillers, retakes, asides, your own cuts, the opening line, beat order, speed). It is read-only: nothing to decide here. |
| Export | Renders a real MP4 of the edit, with optional burned-in captions (off until switched on). Save to Photos or share. |

Undo is the arrow next to Export. Projects and the style are saved on the phone.

### Default cuts

Two settings, shown as chips above the editor. Each new import starts from them, and a keep or cut that goes against one updates it, for the video being edited and for the next ones:

- **Pauses**: silences longer than 0.8s, 0.5s or 0.25s are cut. Cut a shorter one by hand and the limit drops; keep two that would have been cut and it rises.
- **Asides**: cut or keep. Keep an aside and asides stay in; cut one and they go back to being cut.

Beat order and speed are not settings. They are set by hand in Story and Pacing.

## How it works

The footage is never changed. A project is a list of decisions in source time: beat order, keep or cut for each piece, a speed per beat, and whether a cold open is used. `EditEngine` turns that into clips. `Composer` turns clips into an `AVMutableComposition`, which is what plays and what gets exported, so the preview and the exported file are the same edit.

```
ios/Cutroom/Model   Models, EditEngine (the edit as clips), Analyzer (beats and suggestions), Store (saving, style learning)
ios/Cutroom/Media   Composer, PlayerModel, AudioAnalysis (silences), Transcriber (speech to text), Exporter, ImportModel
ios/Cutroom/Views   One file per screen or tab
ios/CutroomTests    Unit tests
```

The project file is generated from `ios/project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen). After adding or removing files, run `xcodegen generate` in `ios/`. The generated project is committed, so XcodeGen is only needed when the file list changes.

## Tests

```
cd ios
xcodebuild test -project Cutroom.xcodeproj -scheme Cutroom -destination 'platform=iOS Simulator,name=iPhone 17e' CODE_SIGNING_ALLOWED=NO
```

47 unit tests and 3 UI tests. All pass on the iPhone 17e simulator (iOS 26.5). The 36 unit tests written before alternate takes also passed on the iPhone 17 Pro simulator.

**Unit tests (`CutroomTests`)**

- **Edit model**: default cuts, keep and cut, style defaults against explicit choices, the cold open playing its line once, reorder keeping cuts attached to their beat, per-beat speed, time mapping, the "What changed" overview, caption timing.
- **Analysis**: each kind of cut found in a scripted transcript, ordinary "like" left alone, a restart the recognizer writes as "1st", the closing line never treated as an aside, measured silence overriding word timings, beat splitting, cold-open choice, messy and missing transcripts, titles, style applied to a new project, corrections updating the style, save and reload.
- **Media, on the bundled video**: composition length matches the model, silence detection, and a real export checked for length, audio, orientation and a burned-in caption.

**UI tests (`CutroomUITests`)** drive the real app in the simulator:

- `testSampleWalkthrough`: open the sample, play, cut a short pause and see the Pauses chip follow it, undo, switch to One by one, decide two cards, switch back and find those choices in the transcript, drag a beat to reorder, switch the opening line on, drag pacing handles, read the Compare summary and the What changed list, export, save to Photos, return to the Room, relaunch and find the edit still there.
- `testEdgesOfTheApp`: change the default cuts, rename, press and hold a line to cut it, correct a line's text, change one video's cuts from its chip, switch tabs quickly during playback, delete with confirmation, bring the sample back.
- `testImportedVideos`: imports each video you name, opens it, plays, visits every tab and exports. Skipped unless you pass videos:

```
TEST_RUNNER_CUTROOM_TEST_VIDEOS=/path/a.mp4:/path/b.mov xcodebuild test ... -only-testing:CutroomUITests/WalkthroughTests/testImportedVideos
```

Add `TEST_RUNNER_CUTROOM_SHOTS=/some/folder` to save a screenshot of every step.

### Videos it was run against

| Video | What it checks | Result |
| --- | --- | --- |
| 39s portrait raw take with "um", "you know, I mean", "basically", a restart, an aside and long pauses (synthesized voice) | Every kind of suggestion | 4 beats; 8 pauses, 4 fillers, 1 retake, 1 aside found; exports at 0:26 |
| 22s landscape take, different voice | Landscape layouts | 2 beats; stacked Compare and landscape export preview |
| Jean's 33s coding reel, speech over music | Real speech, few silences | 4 beats, 1 pause, a cold-open line |
| 16s iPhone clip, 4K 60fps HEVC with a second audio track | Camera-roll format | 1 beat, plays and exports |
| 18s screen recording with no audio track | No sound | Imports with a clear message, plays and exports |
| 3 min 5s narrated screen recording, real speech | Length | 10 beats, 77 suggestions, 32 of them cut by default, exports at 2:41 |

The transcripts for these came from the same speech API run on a Mac (see the next section). To check that cuts land where they should, the edited audio of three of them was transcribed again and compared with the text that was meant to survive: 2% to 9% of words differed, most of that the recognizer hearing a word differently the second time.

### Transcripts in the Simulator

The Simulator has no speech recognizer. In Debug builds running there, import looks for a ready-made transcript at `Documents/SimTranscripts/d<duration in tenths of a second>.json` (a list of `{"text", "start", "end"}`) before falling back to pauses only. This is how the videos above were tested with real transcripts. The code is compiled out of device builds.

The GitHub workflow in this repository does not build the iOS app.

## Limits and what is not verified

- **Not yet run on a physical iPhone.** Everything above was exercised in the iOS Simulator. Xcode on the development Mac was not signed in to an Apple ID, so the app could not be installed on a device.
- **Speech recognition does not run in the Simulator.** On a phone the app calls `SpeechAnalyzer` (iOS 26) directly; that exact call was run on macOS 26, not on iOS hardware. The iOS 17–18 fallback (`SFSpeechRecognizer`) has not been run.
- **Cuts inside a fluent phrase are approximate.** The recognizer's word times are only good to about a fifth of a second mid-sentence, so cutting a single word such as "basically" can leave a sliver of it. Cuts at pauses and between sentences are clean. "Hear it" and the edited preview show what a cut sounds like before export.
- On iOS 26 transcription is on device. On iOS 17–18 it is on device where the phone supports it, otherwise it goes through Apple's servers. English only.
- Suggestions are heuristics. The recognizer removes some hesitations (a doubled word, some "uh"s) before the app sees them, so those are not flagged. Beat titles are picked from nouns and can be odd. Asides are found by a short list of opening phrases.
- The cold open is one sentence chosen by simple scoring. Videos shorter than about 12 seconds are a single beat and get no cold open.
- Storyboard thumbnails can take a few seconds to appear on large or unusually encoded files.
- Export uses the highest-quality preset at the source resolution. There is no resolution or aspect-ratio choice.
- One language, one video per project, no cloud sync.

## The sample project

The built-in project is Jean Tran's (@jeans.scenes) caffeine reel, used with her permission. Its transcript is real output of the pipeline above (three misheard words corrected by hand) and is stored with word timings in `sample-caffeine.words.json`. Its beats and suggestions are computed on first launch by the same analysis as any import. The reel is already edited and has music under the voice, so the app finds only a few short pauses and one aside in it. A raw, unedited take shows more.

Funnel Display is licensed under the SIL Open Font License (`Resources/Fonts/OFL.txt`).

## AI disclosure

Claude (Anthropic), running as Claude Code, wrote this iOS app, its tests and this document, chose and prepared the test videos, and ran the simulator checks described above. The request from the team was to turn the project into a fully working app that runs on a phone as a Swift project instead of through a local server, based on the interface designed in the Figma prototype, and to open a pull request. The design decisions in the prototype (transcript editing, swipe review, storyboard, takes, pacing, compare, the style strip) were made with the team beforehand. The team should review the code and report physical-device results in its submission.



## Native follow-up fixes

- Scrubbing during “Hear it” restores the edited composition before seeking. Late callbacks from earlier auditions cannot start a newer preview.
- Projects snapshot their style defaults. Learning or changing Room defaults no longer changes other existing edits. The editor’s Style sheet changes the current project; Room settings apply to future imports. Legacy documents acquire their last saved defaults when loaded.
- Long-press a transcript line and choose **Edit text** to correct recognition errors. Corrections update captions and persist without changing footage or time ranges; the existing Undo button restores the prior project.
- The former Takes section is labelled **Opening**, with **As shot** and **Cold open**, to accurately describe its behavior. It does not select between repeated recorded takes.
- Added preview restoration/playback, cross-project style isolation, and transcript/caption persistence regressions. `.github/workflows/ios.yml` runs Xcode simulator tests including the existing real-media and UI tests. See its run result for verification; a source edit alone is not evidence of passing tests. Actual iPhone speech recognition still needs hardware verification.

AI assistance for this follow-up: OpenAI ChatGPT/Codex reviewed and changed the native player, project defaults, transcript correction UI, regression tests and CI configuration. These changes were prepared in a Linux workspace; native execution is delegated to the macOS GitHub Actions job.

## Second follow-up: review of the merged branch

Checked after the native app was merged into `feature/cutroom-app` together with the follow-up fixes above. Everything was built and run locally on the iPhone 17e and iPhone 17 Pro simulators, not only in CI.

Fixed:

- **Corrections now teach the cut being edited again.** After styles became per project, keeping an aside or cutting a short pause changed only the default for new cuts, so the chips in the editor stopped changing and the cut's other suggestions did not follow. A correction now updates the project it was made in and the default for new cuts, in one undoable step. Other existing projects are still left alone.
- The green "learned" outline on a chip is tracked per project, so it no longer appears in projects where nothing was learned.
- **Backing out of an import could leave a broken project.** Leaving during the last step added a project whose video copy had just been deleted. A cancelled import now adds nothing, removes its copy, and cannot change the screen of a newer import.
- **Choosing a video from Photos gave no feedback** while Photos handed it over, which takes seconds for a large or iCloud-only video. The import screen now opens immediately.
- A video picked from Photos is moved into the library instead of being copied twice.
- Players are registered weakly, so discarded ones no longer accumulate.
- The per-cut style sheet says that switching Pace or Order replaces speeds or an order set by hand.

Added tests: a correction teaching its own project and not another; the whole import pipeline on a real file, including backing out at four different moments and replacing a running import; UI checks for the chip following a correction, "Edit text", and the per-cut style sheet leaving the Room default alone. The six-video import run was repeated and passes.

Still not verified: anything on a physical iPhone, including on-device speech recognition. The first import on a phone may also need a one-time download of the speech model.

AI assistance for this follow-up: Claude (Anthropic), running as Claude Code, reviewed the merged branch, made these changes and ran the tests locally in the iOS Simulator.

## Third follow-up: one way to do each thing

After using the app on a phone, the team found it offered the same action in several places and asked more questions than it needed to. This pass removes the duplicates. Nothing about the edit model, playback or export changed.

- **Swipe review is a view of Edit, not its own tab.** Review used to be a separate tab that did what the transcript does. It is now a switch at the top of Edit, "Transcript | One by one". Both show the same suggested cuts; the cards suit someone who would rather decide one cut at a time than read the whole transcript. The editor has four tabs: Edit, Story, Pacing, Compare.
- **The opening is one switch.** The branching diagram with "As shot" and "Cold open" became a card showing the line and a switch, "Start the video with this line".
- **Compare lists what changed, read-only.** The old Changes list had a checkbox on every row, which made it a third place to keep or cut. It is now a short overview grouped by kind, such as "2 pauses cut · saves 1.1s" and "Beats reordered", under a line saying how much shorter the edit is.
- **Two default-cut settings instead of four.** Pace and Order are no longer settings and nothing is reordered or sped up automatically on import, since Story and Pacing do those by hand. The remaining two are named for what they do: "Pauses: cut over 0.5s" and "Asides: cut".
- Shorter instructions on the transcript and pacing screens. Undo now also clears the green mark on a setting it reverts.
- **Fixed: thumbnails swallowed taps around them.** A video frame that fills its box is larger than the box and only cropped visually, so touches still landed on the hidden part. On the card view this blocked the switch back to Transcript. Thumbnails no longer take touches.

Saves made before this change still open. Tests were updated to match: 35 unit tests and the UI walkthroughs pass on the iPhone 17e simulator, and the six-video import run passes.

AI assistance for this follow-up: Claude (Anthropic), running as Claude Code, made these changes from the team's feedback and ran the tests.

## Fourth follow-up: a first-time walkthrough with four creator videos

Four of the creator's finished reels (48 to 79 seconds, 720×1280) were picked through the Photos picker in the Simulator and taken through every tab to export, the way someone new to the app would. One real bug came out of it, plus some smaller fixes.

- **Fixed: export failed after re-timing a beat in the middle.** Changing the speed of any beat that has footage after it made export stop with "The operation could not be completed" (AVFoundation error -16364). The first and last beats were not affected, which is why earlier tests passed. Export now always renders through a video composition, the path captions already used. `testExportWithAMiddleBeatRetimed` fails without the fix.
- **Captions start off.** They were on for every import, which drew a second set over a video that already has captions.
- **The Room has two lists.** Exported projects used to sit under "In progress". They now have their own list, most recently exported first.
- Imported titles drop a word left hanging at the end ("…the science of"). The line being played is shaded gray instead of a red that read as the Retake color. A one-word storyboard title shrinks to fit instead of breaking. "1 cut", not "1 cuts".

36 unit tests and the 3 UI walkthroughs pass on the iPhone 17e simulator, and the import-to-export run passes on the four videos.

Still not verified: import, speech recognition and export on a physical iPhone. Recognition makes mistakes on technical words ("biotech", "BRCA2"); a title can be renamed from the Room and a line corrected with Edit text.

AI assistance for this follow-up: Claude (Anthropic), running as Claude Code, ran the walkthrough, found and fixed the export failure, and made the other changes.

## Fifth follow-up: alternate takes

Story now lets a creator replace one beat with another recording of it. Tap a beat, then "Record a take" (the system camera) or "Choose a video" (Photos). The new take goes straight into the edit and the beat plays from its start, so it is heard in place. The Takes list shows the original and every take with its length and words; tapping one puts it in the edit, and the trash button removes a take. Undo takes back adding, switching and deleting.

How it works:

- **The footage is still never changed.** A take is a separate file in the app's Documents/Media folder. A project stores its takes per beat and which one is in use; a beat with none in use plays its original footage, with its cuts as before.
- **A take is fitted to the main video once, when it is added.** Phones store portrait video on its side with a rotation, and a take may be a different size or shape from the main video. The take is re-encoded to the main video's frame: turned upright, scaled to fill, cropped evenly if the shape differs. After that it sits on the same track as the main video, so preview and export need no special handling.
- **Silence at the ends is left out.** The stretch before the first sound and after the last is trimmed, with a little room kept so no word is clipped.
- **A take is transcribed like any import.** Its words show in the transcript in place of the beat's own lines and are used for captions, spread across the take by length because a take has no cut suggestions of its own.
- **What a replaced beat no longer contributes.** Its own cuts are not counted or offered for review while a take is in use, and come back if the original is chosen again. The beat keeps its place in the order and its speed in Pacing. A cold open lifted from that beat is switched off while the take plays, because the line would be said twice.

Compare lists "1 beat uses another take" and the export summary says "1 new take". Saves made before this change still open.

Tests: 11 new unit tests cover the edit model, saving and loading, Undo-relevant store changes, the trim, the frame-fitting math, the playhead when a take is switched, and a real take (the sample turned on its side) being fitted, composed and exported. 47 unit tests and the UI walkthroughs pass on the iPhone 17e simulator. By hand in the simulator: a take was added from Photos, switched with the original, deleted, restored with Undo, kept across a relaunch, and exported; frames of the exported file show the original, then the take, then the original.

Not verified: recording a take with the camera. The Simulator has no camera that records video, so "Record a take" is hidden there and that path has only been compiled, not run. Fitting a take recorded on a phone is covered by the rotation tests but has not been run with a real camera file. As before, nothing has been verified on a physical iPhone beyond install and launch.

AI assistance for this follow-up: Claude (Anthropic), running as Claude Code, designed and wrote alternate takes and its tests from the team's request, and ran the tests and the Simulator check.
