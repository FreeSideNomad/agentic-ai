# 02 — Proposed Architecture and Decision Records

Status: **Proposed (rev 2, after review round 1) — awaiting approval** · Depends on: `00-decisions-log.md`, `01-discovery-and-research.md`

Items tagged **[A]** are assumptions pending Mac discovery; **[?]** must be verified in a spike.

---

## 1. Summary

A single-user, local, **Python asyncio** application ("voice driver") that:

1. **Owns a headless Claude Code session** by running the **corporate-installed `claude` CLI** as a long-lived child process in stream-json mode. Authentication (the existing `CLAUDE_CODE_OAUTH_TOKEN` from `claude setup-token`), model routing, managed settings and permission rules stay exactly those of the installed CLI. The voice app never reads, stores or logs the token (D1).
2. **Listens continuously while running and not muted** (D2). Silero VAD splits speech into segments, which are transcribed locally (Parakeet TDT v2 or Whisper turbo, picked by bake-off). They build up into a **visible draft**, and the draft is sent to Claude **only when it ends with the commit phrase "send it"** (D3).
3. Acts on **local controls immediately**: "stop talking", "mute", "status" and "repeat". "Cancel task" needs confirmation (D4). Local controls never reach the agent.
4. Turns agent events into **curated speech**: an acknowledgement, throttled milestones, and a final spoken summary. Speech is synthesised locally with a **GPL-free** engine (D6). Full detail goes to a terminal UI (Textual).
5. Surfaces every permission request in the UI, where it can be **approved only by keyboard**.
6. Assumes **headphones** (Beats) for output and the **Mac built-in mic** for input (D5). There is no acoustic echo path, so "stop talking" can interrupt playback. An echo guard is still kept for later speaker or speakerphone use.

There are no network listeners, no admin rights, no new credential storage and no cloud speech fallback.

---

## 2. Component diagram

```mermaid
flowchart LR
  subgraph UI[Terminal UI - Textual]
    TX[Transcript and detail pane]
    ST[Status bar: LISTENING/MUTED, agent, speech]
    DR[Live draft - editable, Enter = send]
    AP[Approval dialog]
  end

  subgraph Core[Orchestrator - asyncio]
    EB[(Event bus - bounded queues)]
    IR[Intent router: control fast path / draft / commit phrase]
    AS[Agent state machine]
    SS[Speech state machine]
    NP[Narration policy]
    EG[Echo guard]
  end

  subgraph Audio[Audio subsystem]
    CAP[Capture - built-in mic, sounddevice] --> VAD[Silero VAD segmenter]
    VAD --> STT[STT engine - worker process]
    TTS[TTS engine - worker process] --> PLY[Playback - Beats, sounddevice]
    LEX[Sanitiser + pronunciation lexicon] --> TTS
  end

  subgraph Claude[Claude adapter]
    PROC[claude -p stream-json child process]
    PMCP[permission MCP server - stdio child of CLI]
  end

  STT --> EG --> IR
  IR --> AS
  AS <-->|NDJSON stdin/stdout, SIGINT| PROC
  PROC --> EB
  PROC <-->|stdio| PMCP
  PMCP <-->|Unix socket 0600, user-private dir| AP
  EB --> NP --> LEX
  SS <--> PLY
  EB <--> UI
  PROC -->|existing approved path| ANTH[(Corporate Claude backend)]
```

Only the CLI uses the network, through its existing approved path. Audio, STT, TTS and the UI work offline.

---

## 3. Interfaces (replaceable components)

```python
# Sketch only. Finalised in Phase 1/2.

class AudioInput(Protocol):
    async def start(self, device: DeviceId | None) -> None: ...       # opens mic stream
    async def stop(self) -> None: ...                                  # closes stream, releases mic (mute)
    def frames(self) -> AsyncIterator[np.ndarray]: ...                 # 16 kHz mono, 30 ms frames
    def list_devices(self) -> list[Device]: ...

class Segmenter(Protocol):                                             # Silero VAD
    def segments(self, frames: AsyncIterator[np.ndarray]) -> AsyncIterator[SpeechSegment]: ...

class AudioOutput(Protocol):
    async def play(self, pcm: AsyncIterator[np.ndarray], sr: int, utterance_id: str) -> PlaybackResult: ...
    def stop(self, scope: Literal["current", "all"]) -> None: ...      # immediate, non-blocking
    def set_volume(self, v: float) -> None: ...

class SpeechToText(Protocol):
    name: str; model_revision: str
    async def warm_up(self) -> None: ...
    async def transcribe(self, seg: SpeechSegment, hints: VocabHints) -> Transcript: ...

class TextToSpeech(Protocol):
    name: str; voices: list[Voice]
    async def warm_up(self) -> None: ...
    def synthesize(self, text: str, voice: str, speed: float) -> AsyncIterator[np.ndarray]: ...

class AgentAdapter(Protocol):
    async def open(self, project_dir: Path, session: SessionRef | None) -> SessionInfo: ...
    async def send(self, prompt: str) -> TurnId: ...
    async def interrupt(self) -> InterruptOutcome: ...                  # accurate outcome
    def events(self) -> AsyncIterator[AgentEvent]: ...
    async def close(self) -> None: ...

class ApprovalChannel(Protocol):
    async def request(self, req: PermissionRequest) -> PermissionDecision: ...  # keyboard only
```

Engines run in **separate worker processes**. A model load, an MLX kernel or a crash then cannot block the event loop or the UI.

| Interface | Primary | Alternates / fallback |
|---|---|---|
| SpeechToText | `parakeet-mlx` (TDT 0.6B v2) | `mlx-whisper` (large-v3-turbo, `initial_prompt`); Apple SpeechTranscriber via a small Swift CLI (if macOS 26) |
| TextToSpeech | **Bake-off, all GPL-free:** Kokoro-82M (GPL-free install, §5.7) · Kyutai Pocket TTS (CC0/CC-BY voices only) · Qwen3-TTS 0.6B (mlx-audio) · Marvis (mlx-audio) | macOS `say` / AVSpeech (**local fallback**) |
| Segmenter | Silero VAD ONNX (`onnxruntime`) | energy-based baseline |
| AudioInput/Output | `sounddevice` | Swift VPIO helper (only for speakers later) |
| AgentAdapter | **Installed `claude` CLI**, `-p --input-format stream-json --output-format stream-json --verbose --include-partial-messages` | Agent SDK, only if the company approves it later |
| ApprovalChannel | Textual dialog, keyboard | — |

---

## 4. State and event model

Several state machines run independently and concurrently; the orchestrator composes them. There is no single global state.

### 4.1 Listening and draft

```mermaid
stateDiagram-v2
  [*] --> Muted: app start (until user confirms "start listening")
  Muted --> Listening: unmute (key m / UI button)
  Listening --> Muted: mute (key m, or voice "mute") - mic stream closed
  state Listening {
    [*] --> Idle
    Idle --> Hearing: VAD speech onset
    Hearing --> Transcribing: VAD end of segment (~600 ms silence)
    Transcribing --> Idle: control intent -> executed immediately
    Transcribing --> Drafting: text appended to draft
    Drafting --> Hearing: more speech
    Drafting --> Committed: segment ends with "send it"
    Drafting --> Idle: "scratch that" / Esc / draft timeout
    Committed --> Idle: draft submitted to agent
  }
```

- **Start-up:** the app starts **Muted** and shows a one-line disclosure ("Local listening. Nothing is sent to Claude until you say 'send it'"). One key or button press starts listening. After that, mute and unmute are one keypress (`m`). This keeps the brief's "microphone off until explicitly activated" while honouring D2. **[Option:** a `--listen` flag can start in Listening.**]**
- **Commit detection:** after normalisation (lower-case, punctuation removed), the last segment must **end with** the phrase "send it", and the segment must be followed by VAD silence. The phrase is removed and the remaining draft is submitted. A draft that contains only "send it" submits whatever was there before, or does nothing if the draft is empty.
- **Draft:** segments without the phrase are only **shown** in the draft box, which the user can edit by keyboard (Enter sends as well). The draft is discarded after an idle timeout (default 120 s), on "scratch that", or with Esc. It is never persisted.
- **Low confidence:** if STT confidence is low or the draft contains a likely mis-hear (§5.1), commit becomes "Confirm send? (Enter / 'yes')" instead of sending.
- **Mute** closes the input stream, so macOS's orange mic indicator goes off. Voice "mute" works; unmute needs a keypress, because the mic is closed.

### 4.2 Agent

```mermaid
stateDiagram-v2
  [*] --> NoSession
  NoSession --> Ready: open/resume session (explicit)
  Ready --> Running: prompt submitted
  Running --> AwaitingApproval: permission tool called
  AwaitingApproval --> Running: allow / deny (keyboard)
  Running --> ConfirmCancel: "cancel task"
  ConfirmCancel --> Cancelling: "yes" / key y
  ConfirmCancel --> Running: "no" / timeout 10 s
  Cancelling --> Ready: turn ended (result / aborted)
  Running --> Ready: result success
  Running --> Error: result error / process exit
  Error --> Ready: recovered (respawn CLI with --resume same id)
  Error --> NoSession: unrecoverable (token expired, CLI missing)
```

### 4.3 Speech output

`Silent → Speaking(utterance) → Silent`, with a **priority queue** of utterances:

| Priority | Kind | Supersession rule |
|---|---|---|
| P0 | Errors, approval-needed alert, cancel confirmation and its outcome | Pre-empts everything |
| P1 | Final turn summary | Drops all queued P2 for the same turn |
| P2 | Progress milestones | Coalesced; at most one queued; dropped if stale or superseded |
| P3 | Acknowledgements | Dropped if a P1 for the same turn is ready |

The queue is bounded (default 4). "Stop talking" clears the current and queued speech **only**; the agent is unaffected. Listening continues during playback (headphones). A new draft does not interrupt speech; only control intents do.

### 4.4 Event types (internal bus)

`SegmentStarted, SegmentEnded, TranscriptReady(seg, text, conf), EchoSuppressed, LocalIntent(kind), DraftUpdated, DraftCommitted, DraftDiscarded, PromptSubmitted, AgentInit(session_id, cwd, model), AgentTextDelta, AgentToolStart(name, summary), AgentToolEnd, AgentSubagent*, PermissionRequested, PermissionResolved, AgentResult(status, duration), TurnAborted, SpeechQueued/Started/Finished/Cancelled, MicMuted/Unmuted, DeviceChanged, EngineError, StatusQuery`.

---

## 5. Key behaviours

### 5.1 Intent routing

Each transcribed segment is checked in this order:

1. **Echo guard** (§5.6): drop the segment if it matches recently spoken TTS text.
2. **Control fast path.** The *whole* segment must match a strict grammar; it executes immediately and is never added to the draft:

| Utterance (examples) | Key | Action |
|---|---|---|
| "stop talking", "quiet", "stop" | `s` | Stop playback (agent continues) |
| "mute", "stop listening" | `m` | Close mic |
| "status", "what are you working on" | `?` | Answered **locally** from agent state (current tool category, elapsed time, last milestone); never invents progress |
| "repeat that" | `r` | Replay last summary |
| "scratch that", "clear draft" | `Esc` | Discard draft |
| "cancel task" | `x` | → ConfirmCancel: "Cancel the running task? Say yes or press y." |
| "yes" / "no" | `y`/`n` | Only meaningful in ConfirmCancel. **Never** answers a permission request |

3. **Commit phrase**: append the text to the draft; if the segment ends with "send it", commit.
4. Otherwise, append to the draft.

A near-match ("cancel the… hmm") does not execute; it goes to the draft as text. Agent prompts are passed to the CLI as JSON message data and are never interpolated into a shell.

### 5.2 Narration policy

- **Acknowledgement:** generated locally from a template on `PromptSubmitted` ("Okay, working on it."), spoken within 1 s.
- **Milestones:** derived from tool events, *rate-limited* (at least 20 s apart, configurable) and *categorised* ("Reading files", "Running tests", "Delegating to a sub-agent"). Tool inputs and outputs are never read verbatim.
- **Final summary:** the session is started with `--append-system-prompt`, asking Claude to end each turn with `<spoken_summary>…</spoken_summary>` (at most 2 sentences, no code, no secrets). If that is missing, a local **sanitiser** builds one by stripping Markdown, code, URLs, long paths and secret-like tokens, then taking the first 2 sentences.
- **Sanitiser + lexicon:** run on everything before TTS. The lexicon matters even more with GPL-free engines (§5.7).

### 5.3 Permissions

- The CLI is launched with `--permission-prompt-tool mcp__voice__approve` and an `--mcp-config` that registers a **tiny stdio MCP server shipped with the app**. The CLI spawns it as its own child.
- That server forwards each request over a **Unix domain socket** (mode 0600, in a user-private directory) to the orchestrator and waits for the decision. This is local IPC with no TCP listener.
- The UI modal shows the **tool name, full input, cwd and session**. A spoken alert says "Approval needed. Check the screen."; the command itself is not read aloud.
- Decisions are **keyboard only**: `y` allows once, `n` denies (with an optional message). There is no "always allow". Voice input is never interpreted as approval.
- The return contract is `{"behavior":"allow","updatedInput":…}` or `{"behavior":"deny","message":…}` as a single text block (verified). The exact input schema is **[?]** and is verified in the Phase 2 spike against the installed CLI version.
- The app never passes `--permission-mode` values that loosen control (`bypassPermissions`, `acceptEdits`, `dontAsk`, `auto`) and never `--dangerously-skip-permissions`. Managed policy always wins (verified).
- **Fallback if the prompt-tool route misbehaves:** a `PermissionRequest` hook command that uses the same socket.

### 5.4 Sessions and working directory

- A session is the pair (project_dir, Claude session_id). The CLI child is spawned with `cwd=project_dir`. A new session uses `--session-id <uuid>` generated by the app; an existing one uses `--resume <id>`. The UI always shows the directory and session.
- "Continue where we left off" resumes the **last voice session for the current project** if that is unambiguous; otherwise the app lists candidates and asks.
- Resuming a session that was used in the interactive TUI happens only after a warning that the TUI must not be running on it at the same time; `--fork-session` is offered as the alternative.
- The registry (`~/.config/claude-voice/sessions.json`) holds IDs and names only. Transcripts stay in Claude Code's own store (`~/.claude/projects`, existing retention).

### 5.5 Cancellation

- **Stop speech:** local and immediate (target < 100 ms); the agent is untouched.
- **Cancel task:** confirm first. Then **SIGINT** to the CLI child, which the docs say ends the turn. The app waits for the turn to end (`result`, or messages marked `aborted`), then speaks and displays what actually happened, for example "Cancelled. The test run was stopped; two files had already been edited." That report comes from the observed events, not assumptions. **[?] Spike:** check that SIGINT on a long-lived stream-json process ends the turn rather than the process. If it ends the process, respawn with `--resume <id>` and report it. The `interrupt` control request is a second option, if its use by non-SDK clients proves stable.
- **Discard draft:** "scratch that" or Esc; nothing is sent.

### 5.6 Echo strategy

| Mode | Mechanism |
|---|---|
| **Headphones (default, D5)** | No acoustic path, so full-duplex listening is allowed. The **echo guard** is still on: a segment whose normalised text is ≥ 80 % similar to TTS text spoken in the last 10 s is dropped. That catches open-back leakage and loud volume. |
| Laptop speakers / USB speakerphone (later) | While TTS plays, only the **control fast path** is accepted ("stop talking"); draft input is ignored until playback ends. A speakerphone's own AEC is relied on. Full duplex is enabled per device only after the 20-response echo test passes. |
| Speakers with software AEC (optional, Phase 4) | Swift VPIO helper or WebRTC APM. |

Because of the commit phrase, even an echo that got through could not start an agent turn on its own: it would also have to end with "send it", which the assistant's summaries are told never to say (enforced by the sanitiser).

**Bluetooth note (D5):** if the Beats microphone is selected, macOS switches the headset to the Bluetooth hands-free profile. That gives narrowband audio both ways and noticeably worse STT and TTS quality. The app therefore defaults to **built-in mic for input and Beats for output**, and warns if a Bluetooth headset mic is chosen.

### 5.7 GPL-free TTS (D6)

| Candidate | GPL-free how | Watch-outs |
|---|---|---|
| **Kokoro-82M** | Install `kokoro --no-deps` and `misaki` without extras; add num2words, spacy and `en_core_web_sm` (MIT) by hand; run `G2P(fallback=None)` | Out-of-vocabulary words are **silently dropped**, and those are exactly the technical terms. Our lexicon must pre-expand unknown tokens (spell out acronyms, split identifiers). misaki 0.9.4 requires Python < 3.13. The unreleased misaki main adds an Apache-licensed neural G2P fallback, to watch for. The mlx-audio Kokoro NaN bug on M3 needs re-testing. |
| **Kyutai Pocket TTS** | SentencePiece; no G2P; no GPL in its dependencies | Uses PyTorch; HF click-through gating; **only CC0/CC-BY voices**. The built-in "cosette"/"jean" voices are CC-BY-NC and **excluded**. No speed control found, so speed would come from time-stretching at playback. |
| **Qwen3-TTS 0.6B** (mlx-audio) | BPE tokenizer; Apache-2.0 | Larger (~0.9B); speed ≠ 1.0 leaves the fast path |
| **Marvis 250M** (mlx-audio) | CSM tokenizer; Apache-2.0 | No speed control; less proven |
| macOS `say` / AVSpeech | system | Baseline and fallback |

Excluded: `kokoro-onnx`, default `kokoro`/`misaki[en]`, KittenTTS, Piper, Zonos, NeuTTS (espeak/phonemizer); Supertonic (archived, OpenRAIL-M); F5/Spark (non-commercial); Homebrew `ffmpeg` (GPL build), avoided by passing PCM arrays to the STT engines directly.

---

## 6. Data flow and security analysis

| Data | Origin | Destination | Persistence | Controls |
|---|---|---|---|---|
| Raw audio | Built-in mic, while listening | VAD + STT workers (memory) | **None**; ring buffer of the current segment only | Mic closed on mute, shutdown and crash; app starts muted |
| Ambient transcripts (anything said near the mic) | STT | Draft box only | Memory only; discarded on timeout | **Not sent anywhere unless "send it" is spoken** (or Enter pressed) |
| Committed prompt | Draft | CLI stdin (JSON) → approved Claude path | Claude's own session JSONL | Never shell-interpolated |
| Agent output | CLI stdout | UI; sanitised summary → TTS | Memory; Claude's own JSONL | Untrusted; sanitiser + secret filter before speech |
| Permission request | CLI → MCP stdio child → Unix socket | UI | Memory | Keyboard approval only; socket 0600 in user-private dir |
| OAuth token | Environment (existing) | Inherited by CLI child | Not touched | App never reads, logs or copies it; env is passed through unchanged |
| Models | HF / PyPI (approved, one time) | `~/Library/Application Support/claude-voice/models` | Pinned revisions + SHA256 | `HF_HUB_OFFLINE=1` at runtime; egress test |
| Logs | App | `~/Library/Logs/claude-voice/` | Metrics only (latencies, states, errors); **no transcripts or payloads** | Rotation and retention configurable |

**New risk from D2 (continuous listening):** colleagues' speech and private conversations are transcribed locally into the draft.

| Mitigation | Detail |
|---|---|
| Local only | Nothing leaves the Mac without the commit phrase |
| Draft lifetime | Shown only briefly, never persisted |
| Visible state | LISTENING is shown at all times; mute is one key |
| Recommended habit | Mute during meetings and calls |

**Residual risk:** a nearby person saying "...send it" while an unrelated draft is pending.

| Mitigation | Detail |
|---|---|
| Draft timeout | Short |
| Low-confidence confirm | Ask before sending when STT is unsure |
| Optional strict mode | Every commit needs Enter |
| Permission gates | Claude's own permission gates still apply to any sensitive action |

Other threats are as in rev 1: prompt injection via agent output (sanitiser, no execution from output), audible disclosure (summaries only, headphones), supply chain (pins, hashes, licence audit), cloud fallback (none implemented).

---

## 7. Dependency inventory (proposed; GPL-free; subject to G1/G2)

| Component | Package / artefact | Licence | Notes |
|---|---|---|---|
| Runtime | Python 3.12 via `uv` (or existing approved Python) | PSF / MIT-Apache | 3.12 for misaki compatibility |
| Agent | **Installed `claude` CLI (existing)** | — | No new package |
| MCP permission server | `mcp` Python SDK | MIT | stdio only |
| STT | `parakeet-mlx`, `mlx` | Apache-2.0 / MIT | weights CC-BY-4.0 (attribution) |
| STT alt | `mlx-whisper`, Whisper large-v3-turbo MLX | MIT | PCM in, no ffmpeg **[?]** verify |
| VAD | Silero VAD ONNX, `onnxruntime` | MIT | |
| TTS candidates | `mlx-audio` (Qwen3-TTS, Marvis, Kokoro); `pocket-tts`; `kokoro` (no-deps) + `misaki` (no extras) + `spacy`, `num2words` | MIT / Apache-2.0 / CC-BY voices | PyTorch needed for Pocket TTS and official Kokoro |
| Audio | `sounddevice` (bundles PortAudio), `numpy` | MIT / BSD | |
| UI | `textual` | MIT | |
| Licence audit | `pip-licenses` (dev only) | MIT | CI gate: fail on GPL/AGPL; LGPL flagged for review |

---

## 8. Architecture Decision Records

**ADR-001: Drive a headless, voice-owned Claude Code session; do not attach to a live terminal.** Unchanged. Attaching to a foreground TUI is not supported, and concurrent use corrupts transcripts. Channels and Remote Control are gated or relayed through the cloud.

**ADR-002 (rev 2): Use the installed `claude` CLI in stream-json mode; no Agent SDK.**
*Context:* D1. Auth is a `setup-token` OAuth token tied to the corporate subscription. The Agent SDK bundles its own CLI, and its terms restrict claude.ai-login use without approval.
*Decision:* spawn the discovered `claude` binary as a long-lived child process. Use stream-json in and out. Permissions go through `--permission-prompt-tool` with a stdio MCP server; cancellation is SIGINT; continuity uses `--session-id` / `--resume`. The environment is passed through unchanged.
*Consequences:* no new auth surface, and the corporate CLI version and policy apply. The stream-json event shapes are an evolving interface, so contract tests run against recorded fixtures and the app checks a supported CLI version range at start-up. The SDK stays an option if the company approves it.

**ADR-003 (rev 2): Continuous local listening with a spoken commit phrase ("send it"); app starts muted.**
*Context:* D2/D3. The user rejected a push-to-talk hotkey, which would also have needed Input Monitoring permission.
*Decision:* VAD segmentation, a visible draft, commit on the phrase, a local-control fast path, one-key mute.
*Consequences:* no special macOS permissions beyond the microphone. The privacy trade-off is in §6. Phase 1 must measure commit-phrase false accepts and false rejects.

**ADR-004: STT and TTS chosen by on-device bake-off.** Unchanged, except the TTS field is GPL-free (§5.7).

**ADR-005: Engines in worker processes; bounded queues.** Unchanged.

**ADR-006: Permission approval by keyboard only; voice only notifies.** Unchanged (D7).

**ADR-007: Curated narration with a spoken-summary convention.** Unchanged. Summaries must not contain the commit phrase.

**ADR-008: Local-only engines; the only fallback is macOS `say`.** Unchanged.

**ADR-009: Terminal UI (Textual) first.** Without push-to-talk, keyboard focus is only needed for mute, approvals and draft editing.

**ADR-010 (new): No GPL code in the dependency tree.** D6. Enforced with a `pip-licenses` audit in Phase 1 and in every dependency change. Kokoro is allowed only in its GPL-free configuration.

**ADR-011 (new): Headphones-first audio profile with built-in mic.** D5. Full duplex and barge-in are allowed on headphones. Speaker and speakerphone profiles fall back to "controls only during playback" until they pass the echo test.

---

## 9. Open items

| # | Item | Resolution path |
|---|---|---|
| O1 | Run discovery script: macOS version, RAM, Python, CLI version, managed-settings keys, audio devices | User runs `voice/discovery/mac-discovery.sh` |
| O2 | Beats model / connection (Bluetooth assumed) | User confirms |
| O3 | `--permission-prompt-tool` input schema; SIGINT behaviour on long-lived stream-json process | Phase 2 spike (day 1) |
| O4 | Commit-phrase false accept/reject rates with the chosen STT | Phase 1 bench |
| O5 | Kokoro out-of-vocabulary handling without espeak is good enough with lexicon | Phase 1 TTS bake-off |
| O6 | Speakerphone hardware-mute visibility (HID telephony) | Deferred until a device is in use |
