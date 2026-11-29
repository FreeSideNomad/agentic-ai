# 00 — Decisions Log

Decisions taken during Phase 0 review. Each entry is referenced by the ADRs in `02-architecture.md`.

| # | Date | Question | Decision (user) | Design consequence |
|---|---|---|---|---|
| D1 | 2026-11-28 | Claude Code authentication | 1-year token from `claude setup-token`, linked to the corporate Claude account (`CLAUDE_CODE_OAUTH_TOKEN`) | Drive the **installed `claude` CLI** in headless stream-json mode; **no Agent SDK** (avoids SDK subscription-login terms). Token is inherited from the environment, never read, stored or logged by the voice app. → ADR-002 (revised) |
| D2 | 2026-11-28 | Activation method | No push-to-talk hotkey. Running the app = consent to listen; mute control; **spoken phrase ends the turn** | Continuous local listening with VAD segmentation; nothing is sent to Claude unless the draft ends with the commit phrase. → ADR-003 (revised) |
| D3 | 2026-11-29 | Commit phrase | **"send it"** (configurable) | Phrase must be the final words of a segment followed by silence; stripped before submission |
| D4 | 2026-11-29 | Local controls | Stop/mute/status act **immediately**; **cancel task requires confirmation** ("yes" or key) | Intent router fast path; two-step cancel |
| D5 | 2026-11-28/29 | Audio setup | **Beats headphones for now**; USB speakerphone later | Headphones remove acoustic echo → listening during playback and spoken "stop talking" (barge-in) become feasible in MVP. Use **Mac built-in mic + Beats output** to avoid Bluetooth hands-free (HFP) quality loss **[A: Beats are Bluetooth — to confirm]** |
| D6 | 2026-11-28 | Dependencies | PyPI + Hugging Face allowed, **but no GPL** | Excludes espeak-ng/phonemizer (so `kokoro-onnx`, default `kokoro`/`misaki[en]`, Piper, KittenTTS), Homebrew `ffmpeg`. Licence audit becomes a Phase 1 gate. → ADR-010 |
| D7 | 2026-11-28 | Permission approval | (proposed, not objected) keyboard only | ADR-006 unchanged |
