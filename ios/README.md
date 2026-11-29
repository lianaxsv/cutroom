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
| Edit | The transcript, with cuts coloured by reason. Tap a cut to see why and keep or cut it. Tap a line to play from it. Press and hold any line to cut it yourself. |
| Review | One suggestion per card. Swipe left to cut, right to keep, or use the buttons. "Hear it" plays that moment of the original. |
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
xcodebuild test -project Cutroom.xcodeproj -scheme Cutroom -destination 'platform=iOS Simulator,name=iPhone 17 Pro' CODE_SIGNING_ALLOWED=NO
```

24 tests, all passing on the iPhone 17 Pro simulator (iOS 26.5):

- **Edit model**: default cuts, keep and cut, style defaults against explicit choices, the cold open playing its line once, reorder keeping cuts attached to their beat, per-beat speed, time mapping, the changes list, caption timing.
- **Analysis**: each kind of cut found in a scripted transcript, ordinary "like" left alone, measured silence overriding word timings, beat splitting, cold-open choice, messy and missing transcripts, style applied to a new project, corrections updating the style, save and reload.
- **Media, on the bundled video**: composition length matches the model, silence detection, and a real export checked for length, audio, orientation and a burned-in caption.

The GitHub workflow in this repository does not build the iOS app.

## Limits and what is not verified

- **Not yet run on a physical iPhone.** Everything above was exercised in the iOS Simulator. Xcode on the development Mac was not signed in to an Apple ID, so the app could not be installed on a device.
- **Speech recognition does not run in the Simulator.** There, import falls back to pauses only and says so. The transcription code was checked by running the same API (`SpeechAnalyzer`) on macOS 26 against the sample's audio and against scripted speech with fillers, a repeat and an aside. The iOS 17–18 fallback (`SFSpeechRecognizer`) has not been run.
- On iOS 26 transcription is on device. On iOS 17–18 it is on device where the phone supports it, otherwise it goes through Apple's servers. English only.
- Suggestions are heuristics. The recogniser drops some hesitations ("uh", a doubled word) before the app sees them, so those are not flagged. Beat titles are picked from nouns and can be odd. Asides are found by a short list of opening phrases.
- The cold open is one sentence chosen by simple scoring. Videos shorter than about 12 seconds are a single beat and get no cold open.
- Export uses the highest-quality preset at the source resolution. There is no resolution or aspect-ratio choice.
- One language, one video per project, no cloud sync.

## The sample project

The built-in project is Jean Tran's (@jeans.scenes) caffeine reel, used with her permission. Its transcript is real output of the pipeline above (three misheard words corrected by hand) and is stored with word timings in `sample-caffeine.words.json`. Its beats and suggestions are computed on first launch by the same analysis as any import. The reel is already edited and has music under the voice, so the app finds only a few short pauses and one aside in it. A raw, unedited take shows more.

Funnel Display is licensed under the SIL Open Font License (`Resources/Fonts/OFL.txt`).

## AI disclosure

Claude (Anthropic), running as Claude Code, wrote this iOS app, its tests and this document, and ran the simulator checks described above. The request from the team was to turn the project into a fully working app that runs on a phone as a Swift project instead of through a local server, based on the interface designed in the Figma prototype, and to open a pull request. The design decisions in the prototype (transcript editing, swipe review, storyboard, takes, pacing, compare, the style strip) were made with the team beforehand. The team should review the code and report physical-device results in its submission.
