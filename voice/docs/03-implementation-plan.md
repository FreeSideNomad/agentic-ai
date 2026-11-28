# 03 — Phased Implementation Plan

Status: **Proposed — awaiting approval. No implementation has started.**

Effort estimates are focused engineering days assisted by Claude Code, assuming dependencies are approved without delay. Every phase ends with a demo + report and an explicit go/no-go.

---

## Approval gates

| Gate | Before | What needs approval |
|---|---|---|
| G0 | Phase 1 | Design + plan (this document set); answers to Q1–Q6 |
| G1 | Phase 1 install | Python toolchain; PyPI packages: `mlx`, `parakeet-mlx`, `mlx-whisper`, `onnxruntime`, `kokoro-onnx`, `sounddevice`, `numpy`, (`mlx-audio` for challengers); GPL espeak-ng via `espeakng-loader`; Homebrew `ffmpeg` (optional) |
| G2 | Phase 1 models | One-time downloads from Hugging Face (pinned revisions): Parakeet TDT 0.6B v2 (CC-BY-4.0), Whisper large-v3-turbo MLX (MIT), Kokoro-82M ONNX + voices (Apache-2.0), Silero VAD ONNX (MIT), challengers (Pocket TTS, Qwen3-TTS) |
| G3 | Phase 2 | `claude-agent-sdk`; confirmation that SDK use with the corporate auth mode is permitted; `textual` |
| G4 | Phase 4 | Any wake-word model; Xcode/Swift helper; barge-in on speakers |

---

## Phase 0 — Discovery (in progress)

- [x] Research: Claude Code CLI/SDK semantics, STT, TTS, AEC, wake word, existing OSS (`01-discovery-and-research.md`).
- [x] Proposed architecture + ADRs (`02-architecture.md`).
- [ ] **Run `voice/discovery/mac-discovery.sh` on the Mac** and review output together.
- [ ] Resolve Q1–Q6; update ADRs; freeze Phase 1 scope.

Effort: 0.5–1 day remaining (mostly waiting on discovery and decisions).

---

## Phase 1 — Audio proof of concept and bake-off (no agent)

**Scope:** `claude-voice bench` and `claude-voice echo` commands. Built-in mic/speakers, device selection, push-to-talk in terminal, local STT and TTS, measurements.

Deliverables:
1. Project skeleton (`voice/`), `pyproject.toml` with **pinned** versions + lockfile, model manifest (`models.toml`: repo, revision, SHA256, licence).
2. `scripts/fetch-models.sh` (explicit, one-time, after G2) → `~/Library/Application Support/claude-voice/models`.
3. `AudioInput`/`AudioOutput` (sounddevice), `SpeechToText` (Parakeet, Whisper), `TextToSpeech` (Kokoro, challengers, `say`), Silero VAD trim — each in a worker process.
4. **Recognition corpus**: ~60 scripted utterances (≥ 20 required) — acronyms (gRPC, OAuth, SQS, JWT), identifiers (`useEffect`, `payment_service.py`, `kubectl get pods -n prod`), filenames, numbers, natural commands — recorded by the user (audio kept only locally, in a user-chosen folder, deletable).
5. Bench harness: WER (normalised) + case-sensitive WER + **jargon-term recall**, with/without vocabulary hints; latency end-of-speech→final text (p50/p95, warm/cold); RAM/CPU/GPU (`powermetrics` optional).
6. TTS bake-off: same 15 technical response sentences on ≥ 2 voices per engine; time-to-first-audio p50/p95; user scores clarity/naturalness/pronunciation (1–5).
7. Offline test: Wi-Fi off, `HF_HUB_OFFLINE=1`, both STT and TTS still work; `nettop` shows no egress.

Acceptance:
- STT: proposed threshold (to be confirmed with data) **WER ≤ 8 % and jargon recall ≥ 90 %** on the user's corpus; p95 ≤ 2 s warm.
- TTS: p95 ≤ 1 s to first audio warm; user picks a primary voice.
- Report with numbers; ADR-004 updated with winners.

Effort: 4–6 days.

---

## Phase 2 — Agent MVP (half-duplex)

**Scope:** `claude-voice` TUI driving a voice-owned Claude Code session.

Deliverables:
1. `AgentAdapter` on Claude Agent SDK, `cli_path` = installed CLI; session open/resume by project; session registry (ids only).
2. Textual UI: transcript/detail pane, status bar (mic / agent / speech), text input with edit-before-send, approval modal.
3. `canUseTool` bridge → keyboard approval; spoken "approval needed" alert.
4. Intent router (local controls), narration policy v1 (ack + final spoken summary), sanitiser + pronunciation lexicon.
5. Task lifecycle: start / complete / fail announcements; cancel via `interrupt()` with receipt reporting; stop-speech.
6. Error handling: missing model, mic denied, device unplugged, CLI not found / wrong version, auth expired, network failure, process crash → actionable messages; resume same session after crash.

Acceptance (from brief §8):
- Session continuity: follow-up depending on prior turn works; cwd and session id unchanged and visible.
- Permissions: controlled request (e.g. `touch /tmp/claude-voice-test`) is shown verbatim; no auto-approval; deny works; managed settings honoured.
- Cancellation: stop playback without cancelling; cancel a running task and verify actual state.
- Privacy: mic released on mute/exit (verified by macOS mic indicator); no transcripts in app logs.

Effort: 6–9 days.

---

## Phase 3 — Conversational experience

Deliverables:
1. Rate-limited progress milestones from tool events; stale-message supersession; local "what are you working on" answer.
2. Sentence-buffered streaming TTS (speak first sentence of summary as soon as complete).
3. External audio devices: USB headsets / speakerphones, hot-plug handling, per-device profile (device-AEC flag).
4. Echo test: 20+ responses played on speakers in half-duplex mode — 0 interpreted as commands.
5. Long-running task test (≥ 30 s safe task, e.g. run the test suite) with responsive controls.
6. Performance report: warm/cold latency, p50/p95, memory and CPU/GPU over a 30-minute session.

Effort: 5–7 days.

---

## Phase 4 — Optional hands-free (only after privacy & false-trigger tests)

Options, each separately approved:
- Barge-in with headphones (VAD on during playback).
- Barge-in on speakers via Swift VPIO helper or WebRTC APM; validated echo test.
- Automatic end-of-utterance (Silero / smart-turn) in toggle mode.
- Opt-in wake word with a licence-clean model (custom-trained openWakeWord or microWakeWord), false-accept test over ≥ 8 h of office audio.
- Global hotkey / menu-bar indicator (if Input Monitoring approved).
- Multiple concurrent sessions with explicit routing (F15).

Effort: 5–12 days depending on selection.

---

## Test strategy

| Level | Approach |
|---|---|
| Unit | Intent router grammar, narration policy (supersession, rate limits), sanitiser (secrets, Markdown, paths), state machines — pure Python, `pytest` |
| Contract | Fake `AgentAdapter` replaying recorded stream-json fixtures (success, error, permission, interrupt receipt); fake STT/TTS engines |
| Integration | Real CLI against a scratch git repo in a temp dir, safe tasks only, default permission mode |
| Audio | Recorded corpus WER/latency regression; TTS first-audio latency; offline/egress check |
| Manual acceptance | Brief §8 checklist run on the Mac, results recorded in `docs/acceptance/` |

CI (optional, later): unit + contract tests only (no audio, no models, no Claude access).

---

## Installation (proposed, after approvals)

```bash
# from repo root, user-level only, no sudo
cd voice
uv venv --python 3.12 && uv sync --frozen         # pinned lockfile
./scripts/fetch-models.sh                           # one-time, after G2
export HF_HUB_OFFLINE=1
uv run claude-voice doctor                          # checks mic permission, devices, models, CLI path/version, auth status (no secrets)
uv run claude-voice bench                           # Phase 1
uv run claude-voice --project ~/src/payment-service # Phase 2+
```

## Rollback / removal

```bash
rm -rf voice/.venv
rm -rf "~/Library/Application Support/claude-voice"   # models
rm -rf ~/.config/claude-voice ~/Library/Logs/claude-voice
# Optional: revoke microphone permission for the terminal app in System Settings → Privacy & Security → Microphone
```

No system settings, launch agents, shell profiles or Claude Code settings are modified. Claude session transcripts created by the tool live in the standard `~/.claude/projects` location and follow existing retention.

---

## Effort summary

| Phase | Estimate |
|---|---|
| 0 remaining | 0.5–1 d |
| 1 | 4–6 d |
| 2 | 6–9 d |
| 3 | 5–7 d |
| 4 (optional) | 5–12 d |
| **MVP (0–2)** | **~11–16 d** |
