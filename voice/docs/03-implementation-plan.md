# 03 — Phased Implementation Plan

Status: **Proposed (rev 2, after review round 1) — awaiting approval. No implementation has started.** See `00-decisions-log.md`.

Effort estimates are focused engineering days assisted by Claude Code, assuming dependencies are approved without delay. Every phase ends with a demo + report and an explicit go/no-go.

---

## Approval gates

| Gate | Before | What needs approval |
|---|---|---|
| G0 | Phase 1 | Design + plan (this document set); answers to Q1–Q6 |
| G1 | Phase 1 install | Python 3.12 toolchain (`uv`); PyPI packages (all GPL-free, audited with `pip-licenses`): `mlx`, `parakeet-mlx`, `mlx-whisper`, `onnxruntime`, `sounddevice`, `numpy`, `mlx-audio`, `pocket-tts` (+PyTorch), `kokoro` (`--no-deps`), `misaki` (no extras), `spacy`, `num2words`. **Not** `kokoro-onnx`, `espeakng-loader`, `phonemizer*`, Homebrew `ffmpeg` |
| G2 | Phase 1 models | One-time downloads from Hugging Face (pinned revisions): Parakeet TDT 0.6B v2 (CC-BY-4.0), Whisper large-v3-turbo MLX (MIT), Silero VAD ONNX (MIT), Kokoro-82M + voices (Apache-2.0), `en_core_web_sm` (MIT), Pocket TTS (CC-BY-4.0, click-through; **CC0/CC-BY voices only**), Qwen3-TTS 0.6B (Apache-2.0), Marvis (Apache-2.0) |
| G3 | Phase 2 | `textual`, `mcp` (stdio permission server). **No Agent SDK** — the installed `claude` CLI is driven directly (ADR-002 rev 2) |
| G4 | Phase 4 | Xcode/Swift helper (VPIO AEC for speakers); speakerphone full-duplex profile |

---

## Phase 0 — Discovery (in progress)

- [x] Research: Claude Code CLI/SDK semantics, STT, TTS, AEC, wake word, existing OSS (`01-discovery-and-research.md`).
- [x] Proposed architecture + ADRs (`02-architecture.md`).
- [ ] **Run `voice/discovery/mac-discovery.sh` on the Mac** and review output together.
- [x] Review round 1: decisions D1–D7 recorded, ADRs revised.
- [ ] Confirm Beats model/connection (O2); approve this plan (G0).

Effort: 0.5–1 day remaining (mostly waiting on discovery and decisions).

---

## Phase 1 — Audio proof of concept and bake-off (no agent)

**Scope:** `claude-voice bench` and `claude-voice listen` (no agent). Built-in mic in, Beats out, device selection, continuous listening with Silero VAD segmentation, live draft, "send it" commit detection (prints the committed text instead of sending it), local controls, local STT and TTS, measurements.

Deliverables:
1. Project skeleton (`voice/`), `pyproject.toml` with **pinned** versions + lockfile, model manifest (`models.toml`: repo, revision, SHA256, licence).
2. `scripts/fetch-models.sh` (explicit, one-time, after G2) → `~/Library/Application Support/claude-voice/models`.
3. `AudioInput`/`AudioOutput` (sounddevice), `Segmenter` (Silero VAD), `SpeechToText` (Parakeet, Whisper), `TextToSpeech` (Kokoro GPL-free, Pocket TTS, Qwen3-TTS, Marvis, `say`) — each in a worker process. Licence audit (`pip-licenses`) passes with zero GPL/AGPL.
4. **Recognition corpus**: ~60 scripted utterances (≥ 20 required) — acronyms (gRPC, OAuth, SQS, JWT), identifiers (`useEffect`, `payment_service.py`, `kubectl get pods -n prod`), filenames, numbers, natural commands — recorded by the user (audio kept only locally, in a user-chosen folder, deletable).
5. Bench harness: WER (normalised) + case-sensitive WER + **jargon-term recall**, with/without vocabulary hints; latency end-of-speech→final text (p50/p95, warm/cold); RAM/CPU/GPU (`powermetrics` optional).
6. TTS bake-off: same 15 technical response sentences on ≥ 2 voices per engine; time-to-first-audio p50/p95; user scores clarity/naturalness/pronunciation (1–5).
7. Offline test: Wi-Fi off, `HF_HUB_OFFLINE=1`, both STT and TTS still work; `nettop` shows no egress.
8. **Commit-phrase test:** 50 prompts ending in "send it" (false-reject rate), 30 min of natural speech / office audio / a podcast without the phrase (false-accept count), 30 utterances containing "send it" mid-sentence (must not commit).
9. **Control test:** each local control ×10 while TTS is playing on headphones; stop-talking latency (speech end → audio stops).
10. Kokoro OOV test: the 15 technical sentences with and without the lexicon pre-pass (dropped-word count).

Acceptance:
- STT: proposed threshold (to be confirmed with data) **WER ≤ 8 % and jargon recall ≥ 90 %** on the user's corpus; p95 ≤ 2 s warm.
- TTS: p95 ≤ 1 s to first audio warm; zero dropped words on technical sentences (with lexicon); user picks a primary voice.
- Commit phrase: false-reject ≤ 5 %, **zero** false accepts in 30 min non-phrase audio, zero mid-sentence commits.
- "Stop talking": p95 ≤ 1.5 s from end of utterance to silence.
- Report with numbers; ADR-004 updated with winners.

Effort: 5–7 days.

---

## Phase 2 — Agent MVP (half-duplex)

**Scope:** `claude-voice` TUI driving a voice-owned Claude Code session.

Deliverables:
0. **Day-1 spike** against the installed CLI version: stream-json multi-turn on one process; `--permission-prompt-tool` input schema and response; SIGINT behaviour mid-turn; `--resume` after process restart. Record fixtures for contract tests. Go/no-go on ADR-002.
1. `AgentAdapter` over the installed `claude` CLI (stream-json child process, env passed through unchanged, CLI version range check); session open/resume by project; session registry (ids only).
2. Textual UI: transcript/detail pane, status bar (mic / agent / speech), text input with edit-before-send, approval modal.
3. Permission bridge: stdio MCP server (`mcp__voice__approve`) ↔ Unix socket ↔ keyboard approval modal; spoken "approval needed" alert.
4. Intent router (local controls), narration policy v1 (ack + final spoken summary), sanitiser + pronunciation lexicon.
5. Task lifecycle: start / complete / fail announcements; confirmed cancel via SIGINT with observed-outcome reporting; stop-speech.
6. Error handling: missing model, mic denied, device unplugged, CLI not found / wrong version, auth expired, network failure, process crash → actionable messages; resume same session after crash.

Acceptance (from brief §8):
- Session continuity: follow-up depending on prior turn works; cwd and session id unchanged and visible.
- Permissions: controlled request (e.g. `touch /tmp/claude-voice-test`) is shown verbatim; no auto-approval; deny works; managed settings honoured.
- Cancellation: stop playback without cancelling; cancel a running task and verify actual state.
- Privacy: mic released on mute/exit (verified by macOS mic indicator); no transcripts in app logs.

Effort: 6–9 days (incl. 1-day spike).

---

## Phase 3 — Conversational experience

Deliverables:
1. Rate-limited progress milestones from tool events; stale-message supersession; local "what are you working on" answer.
2. Sentence-buffered streaming TTS (speak first sentence of summary as soon as complete).
3. External audio devices: USB headsets / speakerphones, hot-plug handling, per-device profile (device-AEC flag).
4. Echo test: 20+ responses on headphones (full duplex) and on laptop speakers (controls-only-during-playback profile) — 0 interpreted as commands or draft text.
5. Long-running task test (≥ 30 s safe task, e.g. run the test suite) with responsive controls.
6. Performance report: warm/cold latency, p50/p95, memory and CPU/GPU over a 30-minute session.

Effort: 5–7 days.

---

## Phase 4 — Optional hands-free (only after privacy & false-trigger tests)

(Continuous listening, end-of-turn by spoken phrase and barge-in on headphones moved into Phases 1–3 per D2/D5.) Options, each separately approved:
- USB speakerphone profile: device AEC validation, full duplex, hardware-mute detection (HID telephony) where possible.
- Barge-in on laptop speakers via Swift VPIO helper or WebRTC APM; validated echo test.
- Semantic end-of-turn (smart-turn model) as an alternative to the commit phrase.
- Menu-bar mic/agent indicator.
- Multiple concurrent sessions with explicit routing (F15).
- Multilingual STT (Parakeet v3 / Whisper).

Effort: 5–12 days depending on selection.

---

## Test strategy

| Level | Approach |
|---|---|
| Unit | Intent router grammar, commit-phrase detector, echo guard, narration policy (supersession, rate limits), sanitiser (secrets, Markdown, paths, commit phrase), state machines — pure Python, `pytest` |
| Contract | Fake `AgentAdapter` replaying recorded stream-json fixtures (success, error, permission, interrupt receipt); fake STT/TTS engines |
| Integration | Real CLI against a scratch git repo in a temp dir, safe tasks only, default permission mode |
| Audio | Recorded corpus WER/latency regression; TTS first-audio latency; offline/egress check |
| Manual acceptance | Brief §8 checklist run on the Mac, results recorded in `docs/acceptance/` |

CI (optional, later): unit + contract tests only (no audio, no models, no Claude access).

---

## Installation (proposed, after approvals)

> **Not runnable yet.** These commands describe the intended install once Phase 1 code exists; `pyproject.toml`, `scripts/fetch-models.sh` and the `claude-voice` command have not been written. Running them today fails with "file not found".

```bash
# Prerequisite: uv (user-level install, no sudo) - only after approval G1
brew install uv

# From the repository root, after Phase 1 is delivered
cd voice
uv sync --python 3.12 --frozen                       # creates voice/.venv from the pinned lockfile
./scripts/fetch-models.sh                            # one-time model download, after approval G2
export HF_HUB_OFFLINE=1                              # never contact Hugging Face at runtime
uv run claude-voice doctor                           # mic permission, devices, models, CLI path/version, auth works (no secrets printed)
uv run --with pip-licenses pip-licenses --fail-on 'GPL;AGPL'   # licence gate
uv run claude-voice bench                            # Phase 1
uv run claude-voice --project ~/src/payment-service  # Phase 2+
```

## Rollback / removal

Runnable at any time. Each command is a no-op if the path does not exist.

```bash
# From the repository root
rm -rf voice/.venv

# Models, config, logs
rm -rf "$HOME/Library/Application Support/claude-voice"
rm -rf "$HOME/.config/claude-voice" "$HOME/Library/Logs/claude-voice"

# Optional: remove uv if it was installed only for this
brew uninstall uv

# Optional: revoke microphone access for your terminal app (resets the prompt for that app)
#   System Settings -> Privacy & Security -> Microphone -> toggle off Terminal / iTerm
```

No system settings, launch agents, shell profiles or Claude Code settings are modified. Claude session transcripts created by the tool live in the standard `~/.claude/projects` location and follow existing retention.

---

## Effort summary

| Phase | Estimate |
|---|---|
| 0 remaining | 0.5–1 d |
| 1 | 5–7 d |
| 2 | 6–9 d |
| 3 | 5–7 d |
| 4 (optional) | 5–12 d |
| **MVP (0–2)** | **~12–17 d** |
