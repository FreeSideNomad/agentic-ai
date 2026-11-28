# 02 — Proposed Architecture and Decision Records

Status: **Proposed — awaiting review** · Depends on: `01-discovery-and-research.md`

Items tagged **[A]** are assumptions pending Mac discovery or user decisions (see §9).

---

## 1. Summary

A single-user, local, **Python asyncio** application ("voice driver") that:

1. **Owns a headless Claude Code session** through the **Claude Agent SDK (Python)**, configured with `cli_path` pointing at the **corporate-installed `claude` binary** so authentication, model routing, managed settings and permission rules are exactly those of the existing CLI.
2. Captures audio **only while push-to-talk is held/toggled**, transcribes it locally (Parakeet TDT v2 or Whisper turbo, decided by bake-off), and submits it as a user turn.
3. Converts agent events into **curated speech** (acknowledgement, throttled milestones, final spoken summary) synthesised locally (Kokoro or challenger), while the full detail goes to a **terminal UI** (Textual).
4. Surfaces every permission request in the UI via SDK `canUseTool`, **approved only by keyboard**, never by voice in the MVP.
5. Treats local controls (stop talking, cancel, status, mute) as **local intents** that never reach the agent.

No inbound network listeners, no admin rights, no new credential storage, no cloud speech fallback.

---

## 2. Component diagram

```mermaid
flowchart LR
  subgraph UI[Terminal UI - Textual]
    TX[Transcript and detail pane]
    ST[Status bar: mic / agent / speech]
    IN[Text input and edit-before-send]
    AP[Approval dialog]
  end

  subgraph Core[Orchestrator - asyncio]
    EB[(Event bus - bounded queues)]
    IR[Intent router: local controls vs agent prompt]
    AS[Agent state machine]
    SS[Speech state machine]
    NP[Narration policy: ack, milestones, summary]
  end

  subgraph Audio[Audio subsystem]
    CAP[Capture - sounddevice] --> VAD[Silero VAD trim]
    VAD --> STT[STT engine - worker process]
    TTS[TTS engine - worker process] --> PLY[Playback - sounddevice]
    LEX[Pronunciation lexicon + text sanitiser] --> TTS
  end

  subgraph Claude[Claude adapter]
    SDK[Agent SDK ClaudeSDKClient] --> CLI[(installed claude CLI)]
    PERM[canUseTool bridge]
  end

  PTT[Push-to-talk key] --> CAP
  STT --> EB
  EB --> IR --> AS
  AS <--> SDK
  SDK --> EB
  PERM <--> AP
  EB --> NP --> LEX
  SS <--> PLY
  EB <--> UI
  CLI -->|existing approved path| ANTH[(Org-approved Claude backend)]
```

Only the CLI talks to the network, via its existing approved path. Audio, STT, TTS and the UI are offline.

---

## 3. Interfaces (replaceable components)

```python
# Sketch only — finalised in Phase 1/2.

class AudioInput(Protocol):
    async def start(self, device: DeviceId | None) -> None: ...       # opens mic stream
    async def stop(self) -> AudioClip: ...                             # closes stream, releases mic
    def list_devices(self) -> list[Device]: ...

class AudioOutput(Protocol):
    async def play(self, pcm: AsyncIterator[np.ndarray], sr: int, utterance_id: str) -> PlaybackResult: ...
    def stop(self, scope: Literal["current", "all"]) -> None: ...      # immediate, non-blocking
    def set_volume(self, v: float) -> None: ...

class SpeechToText(Protocol):
    name: str; model_revision: str
    async def warm_up(self) -> None: ...
    async def transcribe(self, clip: AudioClip, hints: VocabHints) -> Transcript: ...  # text, confidence, timings

class TextToSpeech(Protocol):
    name: str; voices: list[Voice]
    async def warm_up(self) -> None: ...
    def synthesize(self, text: str, voice: str, speed: float) -> AsyncIterator[np.ndarray]: ...  # sentence chunks

class AgentAdapter(Protocol):
    async def open(self, project_dir: Path, session: SessionRef | None) -> SessionInfo: ...
    async def send(self, prompt: str) -> TurnId: ...
    async def interrupt(self) -> InterruptReceipt: ...                  # accurate outcome
    def events(self) -> AsyncIterator[AgentEvent]: ...
    async def close(self) -> None: ...

class ApprovalChannel(Protocol):
    async def request(self, req: PermissionRequest) -> PermissionDecision: ...  # UI keyboard only (MVP)
```

Engines run in **separate worker processes** (multiprocessing / subprocess with a small IPC) so a model load, MLX kernel or crash cannot block the event loop or the UI. Implementations planned:

| Interface | Primary | Alternates / fallback |
|---|---|---|
| SpeechToText | `parakeet-mlx` (TDT 0.6B v2) | `mlx-whisper` (large-v3-turbo, `initial_prompt`); Apple SpeechTranscriber via tiny Swift CLI (if macOS 26) |
| TextToSpeech | `kokoro-onnx` (Kokoro-82M) | Kyutai Pocket TTS; Qwen3-TTS (mlx-audio); macOS `say`/AVSpeech (**fallback, local**) |
| AudioInput/Output | `sounddevice` | Swift VPIO helper (Phase 4) |
| AgentAdapter | `claude-agent-sdk` (Python), `cli_path` = installed CLI | Raw `claude -p` stream-json subprocess adapter (if SDK blocked by policy) |
| ApprovalChannel | Textual dialog, keyboard | — |

The raw-CLI adapter is a deliberate **contingency**: if the SDK cannot be approved, the same contract is implementable over `claude -p --input-format stream-json --output-format stream-json` with `--permission-prompt-tool` (a local stdio MCP server spawned by the CLI — no network listener) and SIGINT / `interrupt` control requests.

---

## 4. State and event model

Independent, concurrently running state machines; the orchestrator composes them. No single global state.

### 4.1 Microphone / input

```mermaid
stateDiagram-v2
  [*] --> Muted
  Muted --> Idle: unmute
  Idle --> Recording: PTT down (mic opened)
  Recording --> Transcribing: PTT up (mic closed)
  Recording --> Idle: cancel recording (Esc)
  Transcribing --> Review: transcript ready
  Review --> Idle: sent / discarded
  Idle --> Muted: mute
  Recording --> Muted: mute (mic closed immediately)
```

- **Review** step: optional (configurable) "confirm before send" — transcript appears in the editable input box; Enter sends, Esc discards. Default: auto-send for agent prompts, *always* confirm when STT confidence is low.
- Speech playback is **paused (ducked to silence)** when PTT goes down → half-duplex: mic is never open while TTS is audible (F09).

### 4.2 Agent

```mermaid
stateDiagram-v2
  [*] --> NoSession
  NoSession --> Ready: open/resume session (explicit)
  Ready --> Running: prompt submitted
  Running --> AwaitingApproval: canUseTool called
  AwaitingApproval --> Running: allow / deny (keyboard)
  Running --> Cancelling: cancel requested
  Cancelling --> Ready: interrupt receipt + result
  Running --> Ready: result success
  Running --> Error: result error / process exit
  Error --> Ready: recovered (resume same session id)
  Error --> NoSession: unrecoverable (auth expired etc.)
```

### 4.3 Speech output

`Silent → Speaking(utterance) → Silent`, with a **priority queue** of utterances:

| Priority | Kind | Supersession rule |
|---|---|---|
| P0 | Errors, approval-needed alert, cancellation outcome | Pre-empts everything |
| P1 | Final turn summary | Drops all queued P2 for the same turn |
| P2 | Progress milestones | Coalesced; max one queued; dropped if stale (> N s) or superseded |
| P3 | Acknowledgements ("On it — reviewing the payment service") | Dropped if a P1 for the same turn is ready |

Bounded queue (default 4). "Stop talking" clears current + queued speech **only**; agent unaffected (F07).

### 4.4 Event types (internal bus)

`PTTPressed, PTTReleased, TranscriptReady, LocalIntent(kind), PromptSubmitted, AgentInit(session_id, cwd, model), AgentTextDelta, AgentToolStart(name, summary), AgentToolEnd, AgentSubagent*, PermissionRequested, PermissionResolved, AgentResult(status, cost, duration), InterruptReceipt, SpeechQueued/Started/Finished/Cancelled, DeviceChanged, EngineError, StatusQuery`.

---

## 5. Key behaviours

### 5.1 Intent routing (local controls never reach the agent)

A **strict local grammar** matched against the *whole* transcript (after normalisation), plus keyboard equivalents:

| Utterance (examples) | Key | Action |
|---|---|---|
| "stop talking", "quiet", "shut up" | `s` | Stop playback (agent continues) |
| "cancel task", "abort task" | `Ctrl-C` ×2 / `x` + confirm | `interrupt()`; speak *actual* receipt outcome |
| "what are you working on", "status" | `?` | Answered **locally** from agent state (last tool, elapsed, last milestone) — never invents progress |
| "mute" / "unmute" | `m` | Close mic / allow PTT |
| "repeat that" | `r` | Replay last summary |

Anything not matching exactly is an agent prompt. Ambiguous near-matches ("cancel the… hmm") go to **Review** rather than being executed. Cancellation always shows a confirmation prompt in the UI by default (configurable) to avoid destructive misrecognition.

### 5.2 Narration policy (F06, F14)

- **Acknowledgement** — generated locally from a template on `PromptSubmitted` ("Okay, working on it."), spoken in < 1 s without waiting for Claude.
- **Milestones** — derived from tool events, *rate-limited* (≥ 20 s apart, configurable) and *categorised* ("Reading files in payment-service", "Running tests", "Delegating to a sub-agent"). Never reads tool inputs/outputs verbatim. Silence is preferred to noise.
- **Final summary** — the session is started with an appended system prompt asking Claude to end each turn with a short `<spoken_summary>…</spoken_summary>` (≤ 2 sentences, no code, no secrets). If absent, a local **sanitiser** produces one: strip Markdown, code blocks, paths longer than N chars, URLs, tokens matching secret patterns; take the first 2 sentences. Full output stays in the UI.
- **Text sanitiser + lexicon** — always run before TTS: expands acronyms, pronounces identifiers ("snake_case" → "snake case"), never voices strings matching secret/credential patterns.

### 5.3 Permissions (F08)

- `canUseTool` → `PermissionRequested` → UI modal showing **tool name, full input (scrollable), cwd, session**. Spoken alert: "Approval needed: Bash command. Check the screen." — **the command itself is not read aloud** (shared-office disclosure risk).
- Decision **only by keyboard** in the focused TUI: `y` allow once, `n` deny (optional message), no "always allow" in MVP (configurable later only via Claude's own settings files, not by this tool).
- Voice input while awaiting approval is **never** interpreted as approval.
- Timeout → deny with message (configurable, default: wait indefinitely, reminder every 2 min).
- The tool never sets `bypassPermissions`, `acceptEdits` or `dontAsk`; it starts sessions in the user's configured default mode. Managed policy always wins (verified).

### 5.4 Sessions and working directory (F13)

- Session = (project_dir, Claude session_id). Explicit `open <dir>` / picker over recent voice sessions. The driver **never changes cwd silently**; the UI always shows project dir + session id/name.
- "Continue where we left off" → resume the **last session for the current project** if unambiguous; otherwise list candidates and ask.
- Resuming a session previously used in the interactive TUI is allowed **only after a warning** that the TUI must not be running on it concurrently (verified risk of transcript corruption); offer `--fork-session` instead.
- Persistence: a small JSON file mapping project → recent session ids/names (no transcript content). Transcripts are Claude Code's own (`~/.claude/projects`, governed by existing `cleanupPeriodDays`).

### 5.5 Cancellation (F07)

- *Stop speech*: local, immediate (< 100 ms), agent untouched.
- *Cancel task*: `interrupt()` → await `InterruptReceipt` and the turn's `result` → speak and display what actually happened ("Cancelled. The test run was stopped; 2 files had already been edited."). Derived from receipt + last tool events, not assumed.
- *Cancel recording*: Esc while recording; nothing sent.

### 5.6 Echo strategy (F09, F11)

| Mode | Phase | Mechanism |
|---|---|---|
| Half-duplex PTT (default) | 1–3 | Mic opened only on PTT; playback paused while PTT held. Echo cannot become input. |
| Headphones barge-in | 4 | VAD on mic during playback; stop playback on speech onset |
| Speakers barge-in | 4 (optional) | Swift VPIO helper (built-in mic+speakers) or WebRTC APM; validated by the 20-response echo test |
| USB speakerphone | 3–4 | Device-provided AEC; software AEC disabled |

---

## 6. Data flow and security analysis

| Data | Origin | Destination | Persistence | Controls |
|---|---|---|---|---|
| Raw audio | Mic (only while PTT) | STT worker (memory) | **None** by default; optional debug capture to a user-chosen dir, off by default, never auto-enabled | Mic closed on PTT release, mute, shutdown, crash (OS releases on process exit) |
| Transcript | STT | UI, Claude CLI (approved path) | In-memory UI buffer; Claude's own session JSONL (existing policy) | Never interpolated into shell; passed as SDK message data |
| Agent output | Claude CLI | UI; sanitised summary → TTS | In-memory; Claude's own JSONL | Treated as untrusted; sanitiser + secret-pattern filter before speech |
| Permission request | CLI | UI | In-memory | Keyboard approval only |
| Models | HF / PyPI (approved, one-time) | `~/Library/Application Support/claude-voice/models` | Pinned revisions + SHA256 | `HF_HUB_OFFLINE=1` at runtime; egress test |
| Config | User | `~/.config/claude-voice/config.toml` | Yes | No secrets stored |
| Logs | App | `~/Library/Logs/claude-voice/` | Rotated, metrics only (latencies, states, errors); **no transcripts, no tool payloads** by default | Configurable retention |

Threats considered: ambient speech triggering actions (mitigated by PTT, local-intent strictness, no voice approvals); prompt injection via agent output into TTS (sanitiser, no command execution from output); misrecognised destructive command (Claude's own permission gates + optional confirm-before-send); audible disclosure in office (summaries only, no secrets/commands read aloud, headphone recommendation); supply chain (pinned versions, hashes, licence inventory); cloud fallback (no cloud engines implemented at all — fallback is `say`).

The tool opens **no listening sockets**. IPC with worker processes uses pipes. (If the raw-CLI contingency is used, the permission MCP server is a stdio child of the CLI.)

---

## 7. Dependency inventory (proposed; all subject to approval)

| Component | Package / artefact | Licence | Size | Notes |
|---|---|---|---|---|
| Runtime | Python 3.11/3.12 via `uv` (or existing approved Python) | PSF | — | `uv` optional |
| Agent | `claude-agent-sdk` (Python) | MIT **[?]** confirm | small (+ bundled CLI, unused via `cli_path`) | Policy check (Q1) |
| STT | `parakeet-mlx`, `mlx` | Apache-2.0 / MIT | ~0.6B params, ~1.2 GB | Weights CC-BY-4.0 (attribution) |
| STT alt | `mlx-whisper` + `whisper-large-v3-turbo` MLX weights | MIT | ~1.6 GB | needs `ffmpeg` (Homebrew, LGPL/GPL build) — or decode in-process from PCM to avoid ffmpeg |
| VAD | Silero VAD ONNX + `onnxruntime` | MIT | ~2 MB + ~30 MB | |
| TTS | `kokoro-onnx`, Kokoro-82M ONNX, voices | MIT / Apache-2.0 | ~300 MB (80 MB quantised) | `espeakng-loader` bundles **espeak-ng GPL-3.0** (Q3) |
| TTS alt | Pocket TTS / Qwen3-TTS via `mlx-audio` | MIT / Apache-2.0 | 0.1–1 GB | Bake-off only |
| Audio | `sounddevice` (+ bundled PortAudio), `numpy` | MIT / BSD | small | |
| UI | `textual` | MIT | small | |
| Native (Phase 4, optional) | Swift helper using AVFoundation/Speech | system | — | Needs Xcode CLT + signing policy (Q-later) |

Total disk ≈ 2–4 GB with both STT candidates; RAM resident ≈ 2–3 GB **[A]** (to be measured).

---

## 8. Architecture Decision Records

**ADR-001 — Drive a headless, voice-owned Claude Code session; do not attach to a live terminal.**
*Context:* attaching to a running foreground TUI is unsupported; concurrent use corrupts transcripts; Channels/Remote Control are research-preview, cloud-relayed or enterprise-gated. *Decision:* the voice app owns its session via the Agent SDK; sequential hand-off by session id with warnings. *Consequences:* clean event stream, real cancel and permission hooks; the user cannot simultaneously type in a separate TUI on the same session (they use the voice app's text box instead).

**ADR-002 — Agent SDK (Python) with `cli_path` → installed CLI; raw stream-json adapter as contingency.**
*Context:* SDK bundles its own CLI by default; corporate requirement to preserve installed CLI, auth and policy. *Decision:* always set `cli_path` to the discovered `claude` binary; load user/project/managed settings normally. *Consequences:* version coupling between SDK and CLI must be tested; if the SDK is disallowed (e.g. subscription-auth policy), switch to the raw adapter behind the same interface.

**ADR-003 — Half-duplex push-to-talk for Phases 1–3.**
*Decision:* mic opens only during PTT; playback is silenced while PTT is held. *Consequences:* F09 satisfied structurally, no AEC dependency; barge-in deferred to Phase 4.

**ADR-004 — STT and TTS selected by on-device bake-off, not by brief or leaderboard.**
*Decision:* Phase 1 benchmarks Parakeet TDT v2 vs Whisper turbo (and Apple SpeechTranscriber if available), and Kokoro vs Pocket TTS vs Qwen3-TTS vs `say`, on the user's voice and technical corpus. *Consequences:* one extra week up front; decisions backed by measured WER/latency/subjective MOS.

**ADR-005 — Python asyncio orchestrator with engines in worker processes.**
*Context:* MLX/ONNX inference is CPU/GPU-bound and can stall the loop. *Decision:* each engine in its own process; bounded queues; cancellable streams. *Consequences:* slight IPC overhead (~ms); robustness and independent cancellation.

**ADR-006 — Permission approval by keyboard only; voice may only notify.**
*Decision:* no voice approvals in MVP. *Consequences:* satisfies F08's "appropriately authenticated" bar (physical presence at the unlocked, focused terminal). Revisit only with a stronger second factor.

**ADR-007 — Curated narration with a spoken-summary convention.**
*Decision:* local acks + rate-limited milestones + `<spoken_summary>` from Claude, sanitised. *Consequences:* small appended system prompt; tolerant fallback if absent.

**ADR-008 — Local-only engines; the only fallback is macOS `say`.**
*Decision:* no cloud STT/TTS code paths exist. `HF_HUB_OFFLINE=1` at runtime. *Consequences:* if a model is missing the app tells the user how to install it; never silently degrades to cloud.

**ADR-009 — Terminal UI (Textual) first; menu-bar app deferred.**
*Decision:* TUI provides transcript, status, approvals, text fallback, in-focus PTT key without extra macOS permissions. *Consequences:* PTT requires terminal focus unless a global hotkey (Input Monitoring permission) is approved (Q2).

---

## 9. Known blockers and open questions

| # | Question / blocker | Impact | Resolution path |
|---|---|---|---|
| Q1 | Claude Code auth mode & SDK policy (subscription vs API/Bedrock/Vertex) | Agent SDK vs raw adapter | Discovery script + user/corporate confirmation |
| Q2 | Activation: in-terminal key vs global hotkey (needs Input Monitoring; MDM?) | UX | User decision |
| Q3 | Approval of PyPI packages, HF model downloads, GPL espeak-ng | Feasibility of B; TTS choice | User / corporate policy |
| Q4 | Audio setting: headphones vs open office speakers vs speakerphone | Echo strategy, privacy | User decision |
| Q5 | macOS version, RAM | Apple STT option, concurrency budget | Discovery script |
| Q6 | Approval UX: keyboard-only acceptable? | F08 | User decision (proposed: yes) |
| B1 | No Mac attached to this research session — nothing on the target machine verified | All | Run discovery script |
| B2 | mlx-audio Kokoro NaN bug on M3 Max | TTS runtime | Use kokoro-onnx; re-test |
