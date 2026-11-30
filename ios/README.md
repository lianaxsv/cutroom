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
| Room | Projects, the saved style, New cut (Photos, Files, or the built-in sample). Long-press a project to rename, reset or delete it. |
| Import | Copies the video into the app, measures silences, transcribes with word timings, splits it into beats, flags suggested cuts, applies the saved style. |
| Edit | The transcript, with cuts colored by reason. Tap a cut to see why and keep or cut it. Tap a line to play from it. Press and hold any line to cut it yourself. |
| Review | One suggestion per card. Swipe left to cut, right to keep, or use the buttons. "Hear it" plays that moment of the original. In long videos, short pauses the style would keep anyway are held back until you ask for them. |
| Story | Hold and drag beats to reorder. Takes: open as shot, or on a line lifted from later in the video (it then plays once, not twice). |
| Pacing | Drag a beat's handle to change its speed (0.75× to 1.5×, pitch corrected). The timeline shows each beat's new length. |
| Compare | Original and edit side by side, and every change with a switch to undo it. |
| Export | Renders a real MP4 of the edit, with optional burned-in captions. Save to Photos or share. |

Undo is the arrow next to Export. Projects and the style are saved on the phone.

### The style

Four settings, shown as chips above the editor. Corrections change them, and each new import starts from them:

- **Asides**: keep an aside and future asides are suggested as keep; cut one and they go back to cut.
- **Pauses**: cut a pause shorter than the current threshold and the threshold tightens (0.8s → 0.5s → 0.25s). Keep two that would have been cut and it loosens.
- **Order**: move a beat earlier and new projects put the beat with the strongest line second.
- **Pace**: speed up two or more beats and new projects speed up beats spoken slower than the rest.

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

33 unit tests and 3 UI tests. All pass on the iPhone 17e and iPhone 17 Pro simulators (iOS 26.5).

**Unit tests (`CutroomTests`)**

- **Edit model**: default cuts, keep and cut, style defaults against explicit choices, the cold open playing its line once, reorder keeping cuts attached to their beat, per-beat speed, time mapping, the changes list, caption timing.
- **Analysis**: each kind of cut found in a scripted transcript, ordinary "like" left alone, a restart the recognizer writes as "1st", the closing line never treated as an aside, measured silence overriding word timings, beat splitting, cold-open choice, messy and missing transcripts, titles, style applied to a new project, corrections updating the style, save and reload.
- **Media, on the bundled video**: composition length matches the model, silence detection, and a real export checked for length, audio, orientation and a burned-in caption.

**UI tests (`CutroomUITests`)** drive the real app in the simulator:

- `testSampleWalkthrough`: open the sample, play, open a cut and undo, swipe and tap through Review, drag a beat to reorder, pick Take 2, drag pacing handles, toggle a change in Compare, export, save to Photos, return to the Room, relaunch and find the edit still there.
- `testEdgesOfTheApp`: edit the style directly, rename, press and hold a line to cut it, switch every change on from Compare, switch tabs quickly during playback, delete with confirmation, bring the sample back.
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
| 3 min 5s narrated screen recording, real speech | Length | 10 beats, 77 suggestions (32 shown in Review, 45 short pauses held back), exports at 2:41 |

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
