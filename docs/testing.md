# Run and test Cutroom

## Local setup

Use Node.js 22 and npm.

```sh
git clone https://github.com/lianaxsv/cutroom.git
cd cutroom
git switch feature/cutroom-app
npm install
npm run dev
```

Open the local URL printed by Vite. Run `npm test` for state tests and `npm run build` for a production build.

## Demo walkthrough

1. Room → New cut → The biology behind coffee → Open editor.
2. In Edit, tap Filler or Like, then Cut filler. Expected duration: 52.6 seconds.
3. Review: Cut pause; Keep aside. Expected duration: 52.0 seconds. Also test the opposite choices.
4. Story: Move The crash earlier, then select Take 2. Expected duration: 51.2 seconds. Test Undo reorder and drag or arrow controls.
5. Pacing: Tighten pauses. Expected duration: 48.0 seconds; adjust individual sliders and reset to Natural.
6. Compare: Open Original and Edited previews; restore the pause. Expected edited duration: 48.6 seconds. Cut again and verify 48.0.
7. Export: change settings, open destinations, cancel, reopen, save the edit plan. Verify downloaded JSON contains current settings and decisions.
8. Start next project. Check inherited preferences, then keep or cut the 0.7-second pause.
9. Refresh and reopen the project to verify local storage.

## Scope and limitations

This version uses sample transcript and edit metadata, placeholder footage art, and simulated playback for the built-in example. Local uploaded video can be played, but is not automatically transcribed or edited. Export downloads JSON edit metadata rather than a rendered MP4. Local video URLs do not persist across refreshes. Browser-level interaction testing and exact comparison with Figma remain to be completed. Follow course requirements for documenting assistance and contributions.
