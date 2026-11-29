# Cutroom

A mobile-first transcript-based video editing prototype for CIS 4120. The application runs locally in the browser; editing suggestions and sample footage are demonstration data.

Development changes are reviewed through pull requests.

## Real-video iPhone editor

The original React/Vite sample prototype is preserved. The real-video editor uses the same design tokens and workflow and runs on a local computer over Wi-Fi. It does not require an API key or cloud storage.

1. Install Python 3.10+ and FFmpeg (on macOS: `brew install ffmpeg`).
2. In the repository root, run `python3 -m venv .venv`, `source .venv/bin/activate`, and `pip install -r requirements-cutroom.txt`.
3. Run `python real_editor.py --check` to verify FFmpeg and download/load the speech model before opening the app (internet needed the first time).
4. Run `python real_editor.py`. On the Mac, find the Wi-Fi IP in System Settings → Wi-Fi → Details → TCP/IP. On an iPhone on the same trusted Wi-Fi, open `http://YOUR_MAC_IP:8000` in Safari. Allow incoming connections in the Mac firewall if prompted.
5. In Safari, Share → Add to Home Screen. The computer and server must remain running. If campus Wi-Fi blocks device-to-device connections, use a personal hotspot or another trusted network.

Use New cut to import a video. Imported media stays on the server computer in `.cutroom-media`; browser editing decisions persist in localStorage. This is a local single-project prototype, not an authenticated multi-user deployment. Do not expose port 8000 publicly. Automatic transcription uses the English tiny Whisper model; without the model, the app explains the limitation and permits manual text/cut editing. Detected fillers and repeated phrases are heuristic and must be reviewed. Text corrections are annotations; use timestamped cut suggestions to remove footage. Edited preview and export are rendered MP4 with H.264 video and AAC audio when present. The original video is normalized to MP4 for Safari; the camera-roll original is untouched. The 500 MB upload limit and CPU transcription/rendering may be slow. The app does not currently burn in captions, implement aspect-ratio/resolution selection, or replicate every Figma state exactly. Native share sheets depend on Safari security context; use Download video as a fallback.

### Testing and AI disclosure

For JavaScript tests, install Node.js 24 and run `npm install` then `node --test`. Run `python -m unittest discover -s test -p 'test_*.py'` for real FFmpeg render and silence detection. Set `CUTROOM_TEST_SPEECH=1` to include a speech-transcription test (requires the downloaded model and FFmpeg's optional flite filter). Verified locally: 11 JavaScript tests, three Python tests including Whisper timestamped speech, and an HTTP import/render/byte-range smoke check. The DOM test exercises editor navigation, decisions, reorder, export-link creation and persistence with a mocked render response; it is not a browser/device test. The original Vite build also succeeded. Physical iPhone validation remains outstanding because the workspace's browser binary was missing and its download was blocked. The Figma-based sample prototype remains separate.

AI assistance: ChatGPT/Codex inspected the existing branch and Figma transcript screen, proposed and implemented the local real-video editor, added timeline/server logic, generated tests and setup instructions, and ran the automated tests. Prompt supplied by the team: “Complete my Cutroom HCI group project autonomously, from implementation through testing,” followed by the requirements for iPhone Safari, import, transcripts, suggestions, gestures, pacing, comparison, undo, export and persistence. The team should review this code and honestly report physical-device validation in its submission.

### Follow-up: transcription failures and Figma alignment

After device feedback, import was changed to a background job with progress polling instead of a single long transcription request. H.264 videos are remuxed when compatible and other formats use faster normalization. Whisper retries without VAD when its first pass finds no speech. Empty transcripts and model errors are displayed explicitly with a Retry transcription button that reuses the imported file. Run `python real_editor.py --check` before testing to validate the model; if retry fails, read the specific error in the app and the traceback in Terminal. The real editor now has Figma-derived project cards, camera-roll import rows, a custom player, transcript and suggestion cards, horizontal storyboard thumbnails, export preview, palette and SVG icons. Dynamic footage thumbnails come from the actual file. An end-to-end Chromium test at 390 × 844 verified video upload, progress, real transcription, editor navigation, comparison rendering and export link; physical Safari still needs retesting. The models may misrecognize words and speech must be audible. AI assistance also includes these fixes and the browser test.

### Follow-up: live previews and beat speed

Original footage plays continuously without intentional edits. New imports normalize phone timestamps and frame rate; re-import an older video if its original playback stutters. Adjacent unchanged beats are merged rather than rendering unnecessary cuts. Edit, Review, Story and Pacing automatically render a new preview after a timeline modification, with an explicit updating state while FFmpeg runs. Pace presets set overall speed; individual handles range from 0.5× to 2×, with audio tempo adjusted along with video. Pauses and Asides presets apply to detected suggestions, with explicit keep/cut decisions taking precedence. Asides detection is limited to obvious spoken transition phrases. Older projects keep their explicit decisions while the new speed and preference controls initialize at neutral defaults. Compare and export use the same clip order, cuts and speed settings. Verified 14 JavaScript tests and four Python tests (optional speech test skipped for this update), including a mixed-speed real audio/video render. A mobile-sized Chromium browser test with an actual MP4 verified automatic preview refresh after a pace preset, storyboard reorder and speed slider change, then comparison and export link. Physical iPhone playback requires confirmation after updating. AI assistance includes these follow-up improvements and tests.

