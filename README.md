# Cutroom

A mobile-first transcript-based video editing prototype for CIS 4120. The application runs locally in the browser; editing suggestions and sample footage are demonstration data.

Development changes are reviewed through pull requests.

## Real-video iPhone editor

The original React/Vite sample prototype is preserved. The real-video editor uses the same design tokens and workflow and runs on a local computer over Wi-Fi. It does not require an API key or cloud storage.

1. Install Python 3.10+ and FFmpeg (on macOS: `brew install ffmpeg`).
2. In the repository root, run `python3 -m venv .venv`, `source .venv/bin/activate`, and `pip install -r requirements-cutroom.txt`.
3. Download the speech model once with `python -c "from faster_whisper import WhisperModel; WhisperModel('tiny.en', device='cpu', compute_type='int8')"` (internet needed).
4. Run `python real_editor.py`. On the Mac, find the Wi-Fi IP in System Settings → Wi-Fi → Details → TCP/IP. On an iPhone on the same trusted Wi-Fi, open `http://YOUR_MAC_IP:8000` in Safari. Allow incoming connections in the Mac firewall if prompted.
5. In Safari, Share → Add to Home Screen. The computer and server must remain running. If campus Wi-Fi blocks device-to-device connections, use a personal hotspot or another trusted network.

Use New cut to import a video. Imported media stays on the server computer in `.cutroom-media`; browser editing decisions persist in localStorage. This is a local single-project prototype, not an authenticated multi-user deployment. Do not expose port 8000 publicly. Automatic transcription uses the English tiny Whisper model; without the model, the app explains the limitation and permits manual text/cut editing. Detected fillers and repeated phrases are heuristic and must be reviewed. Text corrections are annotations; use timestamped cut suggestions to remove footage. Edited preview and export are rendered MP4 with H.264 video and AAC audio when present. The original video is normalized to MP4 for Safari; the camera-roll original is untouched. The 500 MB upload limit and CPU transcription/rendering may be slow. The app does not currently burn in captions, implement aspect-ratio/resolution selection, or replicate every Figma state exactly. Native share sheets depend on Safari security context; use Download video as a fallback.

### Testing and AI disclosure

For JavaScript tests, install Node.js 24 and run `npm install` then `node --test`. Run `python -m unittest discover -s test -p 'test_*.py'` for real FFmpeg render and silence detection. Set `CUTROOM_TEST_SPEECH=1` to include a speech-transcription test (requires the downloaded model and FFmpeg's optional flite filter). Verified locally: 11 JavaScript tests, three Python tests including Whisper timestamped speech, and an HTTP import/render/byte-range smoke check. The DOM test exercises editor navigation, decisions, reorder, export-link creation and persistence with a mocked render response; it is not a browser/device test. The original Vite build also succeeded. Physical iPhone validation remains outstanding because the workspace's browser binary was missing and its download was blocked. The Figma-based sample prototype remains separate.

AI assistance: ChatGPT/Codex inspected the existing branch and Figma transcript screen, proposed and implemented the local real-video editor, added timeline/server logic, generated tests and setup instructions, and ran the automated tests. Prompt supplied by the team: “Complete my Cutroom HCI group project autonomously, from implementation through testing,” followed by the requirements for iPhone Safari, import, transcripts, suggestions, gestures, pacing, comparison, undo, export and persistence. The team should review this code and honestly report physical-device validation in its submission.

