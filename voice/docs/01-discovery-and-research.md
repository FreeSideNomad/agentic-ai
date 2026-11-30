# 01 — Discovery and Research Report

Status: **Draft for review (rev 2)** · Phase 0 · Research date: 2026-11-28

> **Rev 2 note:** after review round 1 (see `00-decisions-log.md`) the recommendation changed in three places: the installed CLI is driven directly instead of via the Agent SDK (§2), TTS must be GPL-free (§4a), and activation is continuous listening with a spoken commit phrase. Sections below are the original research; §4a is new.

Legend: **[V]** verified from a primary source (URL given) · **[R]** reported by a third party or vendor self-benchmark · **[A]** assumption / inference · **[?]** unverified, must be checked on the target Mac.

---

## 1. Environment discovery

### 1.1 What could and could not be inspected

This discovery ran in a cloud Linux container, **not on the target Mac**. No Mac was attached to the session. Therefore *nothing* about the target machine is verified yet. The following are unknown and block final decisions:

| Unknown | Why it matters |
|---|---|
| macOS version | macOS 26+ unlocks Apple `SpeechAnalyzer`/`SpeechTranscriber`; macOS 14+ needed for VPIO ducking config and WhisperKit |
| RAM (16/18/24/36 GB…) | Running STT (~1–2 GB) + TTS (~0.3–1 GB) + IDE + Docker + Claude Code concurrently |
| Python availability and allowed package indexes | Python/MLX pipeline depends on PyPI + Hugging Face access or an internal mirror |
| Claude Code version and **authentication mode** (subscription SSO, API key, `apiKeyHelper`, Bedrock, Vertex, Foundry) | Determines whether the Agent SDK is usable and whether features like `/voice`, Channels, Remote Control exist at all |
| Managed settings (`managed-settings.json`) keys | Managed policy overrides everything the voice tool does; e.g. `allowManagedPermissionRulesOnly`, `disableBypassPermissionsMode` |
| MDM restrictions on microphone (TCC), Accessibility/Input Monitoring, unsigned binaries, Xcode | Determines activation method (global hotkey needs Input Monitoring) and feasibility of a native Swift helper |
| Network reachability to huggingface.co / pypi.org / github.com | Model acquisition path |

### 1.2 Action: run the read-only discovery script

`voice/discovery/mac-discovery.sh` performs **read-only** checks (OS, hardware, toolchains, Claude CLI version/flags, existence and *top-level key names* of Claude settings files, auth-mode environment variable *names only*, audio devices, installed voices, HEAD reachability of model/package hosts). It installs nothing, downloads nothing, prints no secret values. Review output before sharing.

Paste into Terminal on the Mac. No repository checkout, sudo, Python or developer tools are needed; it uses only the stock macOS bash and tools.

```bash
# 1. Download the script into a new folder (it is not executed yet)
mkdir -p ~/claude-voice-discovery && cd ~/claude-voice-discovery
curl -fsSL -o mac-discovery.sh \
  https://raw.githubusercontent.com/FreeSideNomad/agentic-ai/claude/voice-spec-architecture-jo2b3r/voice/discovery/mac-discovery.sh

# 2. Read it before running (press q to quit)
less mac-discovery.sh

# 3. Run it: writes discovery-report.txt in this folder
bash mac-discovery.sh

# 4. Review the report before sharing it
open -e discovery-report.txt
```

If you already have the repository checked out: `bash voice/discovery/mac-discovery.sh` (or `bash voice/discovery/mac-discovery.sh -` to print to the terminal instead of a file).

To remove afterwards: `rm -rf ~/claude-voice-discovery`

---

## 2. Claude Code integration — verified semantics

Sources: CLI reference <https://code.claude.com/docs/en/cli-reference>, headless <https://code.claude.com/docs/en/headless>, sessions <https://code.claude.com/docs/en/sessions>, Agent SDK TS/Python <https://code.claude.com/docs/en/agent-sdk/typescript>, <https://code.claude.com/docs/en/agent-sdk/python>, permissions <https://code.claude.com/docs/en/agent-sdk/permissions>, hooks <https://code.claude.com/docs/en/hooks>, CHANGELOG <https://github.com/anthropics/claude-code>. Latest CLI at research time: 2.1.332.

| Capability | Finding |
|---|---|
| Long-lived headless process | **[V]** `claude -p --input-format stream-json --output-format stream-json --verbose [--include-partial-messages]` stays alive and accepts multiple NDJSON user turns on stdin. Events: `system/init`, `assistant`, `user` (tool results), `stream_event` (token deltas), `result` (success / error subtypes), plus `system` subtypes (`api_retry`, `status`, `permission_denied`, hook events, task events…). |
| Mid-turn messages | **[V]** user messages may carry `priority: now|next|later` (≥2.1.286). Results must be matched by type; background-task notifications can start another turn after a `result`. |
| Session continuity | **[V]** `--resume <id|name|path>`, `--continue`, `--session-id <uuid>`, `--fork-session`. Transcripts at `~/.claude/projects/<encoded-cwd>/<id>.jsonl`, retained 30 days by default (`cleanupPeriodDays`). Sessions are tied to cwd but resumable by ID. TUI ↔ headless resume works by ID. MCP/settings flags must be re-passed on resume. |
| Attach to a running interactive TUI | **[V] Not supported** for a foreground TUI. Two processes on one session ID corrupt the transcript. Exceptions: background sessions (`claude --bg` + `claude attach`) — interactive only, not pipe-friendly; **Channels** (research preview) can inject into a live TUI but require `--dangerously-load-development-channels` for custom servers, claude.ai login or Console key (not Bedrock/Vertex), and are **blocked on Team/Enterprise until an admin enables `channelsEnabled`**. → Not viable for a corporate MVP. |
| Cancellation | **[V]** SIGINT ends the current turn; `interrupt` control request (SDK `interrupt()`) ends turn, returns a receipt `{still_queued, cancelled}` before the turn's `result`; truncated messages carry `aborted:true`. SIGTERM exits the process (143), kills Bash trees, leaves turn unfinished. |
| Permission handling | **[V]** In `-p` mode since 2.1.302 default/manual mode denies approval-requiring calls unless approved by a hook, `--permission-prompt-tool`, or SDK `canUseTool`. Evaluation order: hooks → deny rules → ask rules → mode → allow rules → `canUseTool`. `canUseTool(tool_name, input, ctx)` → `{behavior:"allow", updated_input?}` or `{behavior:"deny", message, interrupt}`. |
| Managed policy | **[V]** Managed settings cannot be overridden by CLI args or SDK callers; `settingSources: []` still loads managed policy. The voice tool therefore *cannot* weaken corporate controls even by mistake. |
| SDK packaging | **[V]** Both SDKs **bundle their own CLI binary** by default. Override with `cli_path` (Python) / `pathToClaudeCodeExecutable` (TS) to use the corporate-installed CLI. Same credential chain as CLI: Bedrock/Vertex/Foundry → `ANTHROPIC_AUTH_TOKEN` → `ANTHROPIC_API_KEY` → `apiKeyHelper` → OAuth token → `/login` Keychain. **[A]** reuse of an existing `/login` subscription session by the SDK is inferred, not documented. |
| SDK subscription policy | **[V]** "Unless previously approved, Anthropic does not allow third party developers to offer claude.ai login or rate limits for their products, including agents built on the Claude Agent SDK." Applicability to a personal internal tool is not explicitly addressed → **corporate/legal check if auth is subscription-based**. Bedrock/Vertex/API-key auth is unaffected. |
| Built-in `/voice` | **[V]** Exists (≥2.1.69): push-to-talk **dictation only**, **audio streams to Anthropic servers**, requires claude.ai login, interactive TUI only, **no TTS**. → Violates the local-STT requirement; excluded. <https://code.claude.com/docs/en/voice-dictation> |
| Hooks for progress | **[V]** `Notification` (`permission_prompt`, `idle_prompt`, …), `Stop`, `StopFailure`, `SubagentStop`, `PreToolUse`, `PostToolUse(Failure)`, `PermissionRequest`, `MessageDisplay`. In stream-json, `--include-hook-events` surfaces them. Not needed when the driver owns the event stream. |

**Implication:** the voice interface should **own a headless Claude Code session** (via the Agent SDK pointed at the installed CLI, or a raw stream-json subprocess) rather than attempt to attach to an existing terminal. Hand-off between a terminal session and the voice tool is possible *sequentially* by session ID, never concurrently.

---

## 3. Speech-to-text (STT)

| Option | Licence (code / weights) | Accuracy evidence | Speed evidence | Biasing / vocab | Notes |
|---|---|---|---|---|---|
| **Parakeet TDT 0.6B v2** via `parakeet-mlx` 0.8.0 | Apache-2.0 / CC-BY-4.0 | **[V]** Open ASR mean WER 6.05; LS clean/other 1.69/3.19 | **[R]** very fast on M-series (FluidAudio claims ~190× RT on M4 Pro) | **[V]** word/phrase boosting (needs beam decode) | English only, punctuation + casing, no PyTorch, Python ≥3.10. <https://github.com/senstella/parakeet-mlx> |
| Parakeet TDT 0.6B v3 | same | **[V]** Open ASR 6.32 | similar | same | 25 EU languages → multilingual extension path |
| Parakeet via **FluidAudio** (Swift/ANE) | Apache-2.0 | as above | **[R]** ~190× RT M4 Pro | **[?]** | Most native route; includes Silero VAD and EOU model. <https://github.com/FluidInference/FluidAudio> |
| **Whisper large-v3-turbo** via `mlx-whisper` 0.4.3 | MIT / MIT | **[V]** Open ASR 7.83 | **[R]** typically <1 s for short clips on M-series [?] | **[V]** `initial_prompt` biasing for identifiers | Hallucinates on silence → requires VAD gating and `no_speech_threshold`. 99 languages. |
| Whisper turbo via **WhisperKit** (Swift/ANE) | MIT | as above | **[R]** fast | `prompt`; custom vocab is paid Pro | `brew install whisperkit-cli`; local OpenAI-compatible server |
| whisper.cpp (Metal/Core ML) | MIT | as Whisper | **[?]** run `whisper-bench` | `--prompt` | Mature; built-in Silero VAD; Core ML build needs Python toolchain |
| **Apple SpeechTranscriber** (macOS 26+) | system | **[R]** earnings22 WER 14.0 (vs Parakeet 11.7, Argmax data — competitor) | **[R]** ~70× RT | `AnalysisContext.contextualStrings` exists; effectiveness **[?]** | Zero model management; assets downloaded by OS (pre-install needed on managed Macs) |
| Kyutai STT 1B / Moonshine / Voxtral Realtime | various permissive | **[R]** | streaming | — | Watch-list; streaming-native but less proven on jargon |

**Challenge to the brief:** the brief lists *MLX Whisper large-v3-turbo* first. Evidence favours **Parakeet TDT v2** for English accuracy *and* speed, with real vocabulary boosting; Whisper turbo remains the best **prompt-biased** and **multilingual** option. Decide by bake-off on the user's voice (Phase 1), not by leaderboard.

**VAD:** Silero VAD (MIT, ~2 MB, ONNX, <1 ms/30 ms chunk) **[V]**. Use the ONNX build to avoid PyTorch. Even in push-to-talk mode it is valuable for trimming leading/trailing silence (reduces Whisper hallucination and latency).

**Offline:** none of the projects document telemetry. Python tools contact the HF Hub at load unless `HF_HUB_OFFLINE=1` / local paths. Verify zero egress with `nettop`/Little Snitch during acceptance.

---

## 4. Text-to-speech (TTS)

| Option | Licence | Quality | Latency evidence | Streaming / speed | Caveats |
|---|---|---|---|---|---|
| **Kokoro-82M** (weights) | Apache-2.0 | High, widely regarded best-in-class for size **[R]** | no M3 numbers published | sentence-chunk generator; `speed=` | **G2P falls back to espeak-ng (GPL-3.0)** for out-of-dictionary words — precisely the technical jargon case **[V]** (kokoro#247) |
| ↳ `kokoro-onnx` | MIT code | same | **[R]** "near real-time on M1" | yes | ~300 MB (80 MB quantised); pulls `espeakng-loader` |
| ↳ official `kokoro` (PyTorch) | Apache-2.0 | same | — | yes | PyTorch + MPS fallback; heavier |
| ↳ `mlx-audio` | MIT | same | **[R]** slower than Core ML port | yes | **Open bug: NaN/silent output on M3 Max** (0.4.4) → experimental only |
| ↳ Kokoro Core ML + MisakiSwift | Apache-2.0 | same | **[R]** 309 ms warm for 30 s clip on M1 | — | Swift route; espeak avoidance **[?]** |
| **Kyutai Pocket TTS** | MIT code, per-voice licences | good **[R]** | **[R]** ~200 ms first chunk, ~6× RT on M4 Air CPU | streaming; speed control **[?]** | No GPL dependency found **[?]**; 26 voices |
| **Qwen3-TTS 0.6B** via mlx-audio | Apache-2.0 | high **[R]** | **[R]** "as low as 97 ms" (vendor) | streaming | Default TTS in HF speech-to-speech on Apple Silicon; heavier (~0.9B) |
| Marvis / NeuTTS-Air / Kitten / Supertonic | mixed (custom or OpenRAIL licences on some) | — | — | — | Watch-list; licence review needed |
| Piper (`piper1-gpl`) | **GPL-3.0** | medium | fast | — | GPL; lower naturalness |
| F5-TTS, Spark-TTS | **non-commercial** | — | — | — | **Excluded** |
| Chatterbox | MIT, **unmaintained** | — | — | — | Excluded |
| macOS `say` / `AVSpeechSynthesizer` | system | medium (Premium voices better) | near-instant **[?]** | `write(_:toBufferCallback:)` returns PCM | Zero-dependency baseline and **fallback**; Siri voices not available to apps **[R]** |

**Recommendation:** Kokoro (via `kokoro-onnx`) as primary candidate, **Pocket TTS** and **Qwen3-TTS** as challengers, `say`/AVSpeech as baseline + fallback. Pronunciation of technical terms needs a **custom lexicon** layer regardless of engine (e.g. "kubectl", "JSON", "OAuth", "nginx").

**Licensing gate:** espeak-ng (GPL-3.0) is dynamically used by Kokoro's English G2P. For a personal, non-distributed internal tool this is usually acceptable, but it is a corporate policy decision → **Question Q3**.

---

## 4a. GPL-free TTS verification (added rev 2)

Dependency declarations checked on GitHub/PyPI (2026-11-28):

| Engine | Text frontend | GPL in dependency tree | Weights / voices | Speed control |
|---|---|---|---|---|
| Kyutai Pocket TTS | SentencePiece, no G2P | **None** (torch, sentencepiece, tokenizers, scipy…) | CC-BY-4.0 (gated click-through); voices vary: CC0 / CC-BY **usable**, *expresso/ears* (incl. built-ins "cosette", "jean") **CC-BY-NC — excluded** | none found |
| mlx-audio (base + `tts` extra) | — | **None** in base; only Kokoro (misaki/espeak, lazy) and KittenTTS models pull GPL | per model | per model |
| Qwen3-TTS 0.6B | BPE tokenizer | **None** | Apache-2.0 | mlx-audio: speed ≠ 1.0 leaves fast path |
| Marvis 250M | CSM tokenizer | **None** | Apache-2.0 | none found |
| Kokoro-82M | misaki | **Yes by default** (`misaki[en]` → phonemizer-fork, espeakng-loader); **avoidable**: `kokoro --no-deps` + `misaki` without extras + spacy/num2words, `G2P(fallback=None)` → OOV words dropped (needs lexicon) | Apache-2.0 | yes |
| KittenTTS | phonemizer + espeak | **Yes (hard dependency)** | mixed / custom | — |
| Supertonic | characters | None, but **repo archived**; OpenRAIL-M | — | — |

Sources: <https://raw.githubusercontent.com/kyutai-labs/pocket-tts/main/pyproject.toml>, <https://huggingface.co/kyutai/tts-voices>, <https://raw.githubusercontent.com/Blaizzy/mlx-audio/main/pyproject.toml>, <https://raw.githubusercontent.com/QwenLM/Qwen3-TTS/main/pyproject.toml>, <https://raw.githubusercontent.com/hexgrad/misaki/main/pyproject.toml>, <https://github.com/hexgrad/misaki/blob/main/misaki/en.py>.

USB speakerphone hardware mute on macOS: **unresolved** — HID Telephony mute usage may be readable via IOHIDManager [A]; a community report says Jabra Speak 410 mute does not sync with Zoom on macOS [R]. Test on the actual device when used.

## 5. Audio I/O, echo and barge-in

| Approach | Evidence | Fit |
|---|---|---|
| **Half-duplex push-to-talk** (mic stream closed while TTS plays) | structural guarantee | **Eliminates echo-as-command (F09) without any DSP.** Recommended for Phases 1–3. |
| Headphones + VAD-gated barge-in | HF speech-to-speech guidance **[V]** | Simple Phase 3/4 path |
| Apple Voice-Processing I/O (`AVAudioEngine.inputNode.setVoiceProcessingEnabled`) | API **[V]**; behaviour on built-in vs USB devices undocumented; forum-reported issues: aggressive ducking of other audio, failures with mismatched in/out devices (aggregate device errors), double processing on USB speakerphones **[R]** | Best-quality AEC on built-in mic+speakers **[A]**; requires a small Swift helper; Phase 4 |
| WebRTC APM in Python (`livekit-rtc` `AudioProcessingModule`) | API **[V]** | Python AEC option; requires feeding TTS output as reverse stream with accurate delay |
| Conference speakerphones (USB) | usually have hardware AEC **[A]** | Treat as "AEC provided by device" mode; disable software AEC to avoid double processing |

Python audio I/O: `sounddevice` (PortAudio, MIT) — supports device selection; no AEC. Adequate for half-duplex.

---

## 6. Wake word (Phase 4, opt-in)

| Option | Finding |
|---|---|
| openWakeWord | Code Apache-2.0, **pre-trained models CC BY-NC-SA 4.0 → not usable at work** **[V]**; last release Feb 2024; macOS via ONNX **[?]**. Custom-trained model possible. |
| Porcupine (Picovoice) | macOS arm64 supported; requires AccessKey + commercial agreement (B2B only) **[V]** → procurement |
| microWakeWord | Apache-2.0 code and ESPHome models **[V]**; designed for microcontrollers; Mac runtime **[?]** |
| Apple | No third-party "Hey Siri"; keyword spotting via SpeechTranscriber possible but heavier **[A]** |

→ Wake word is **deferred**; requires a licence-clean model and false-trigger testing.

---

## 7. Existing open-source implementations (reuse vs build)

| Project | Licence / health | Integration model | Verdict |
|---|---|---|---|
| **VoiceMode** (mbailey/voicemode) | MIT, ~1.5k★, active (single maintainer) | MCP tool the *agent* calls (`converse`); manages local whisper.cpp + Kokoro servers | **Do not adopt as core**: agent controls the mic; no surfacing of Claude Code permission prompts; no separate stop-speech/cancel; **silent cloud fallback to OpenAI by default** if a key is set. Borrow: local service management. |
| **Pipecat** | BSD-2, ~17.5k★, very active | Frame pipeline; MLX Whisper, Kokoro, Silero, smart-turn, interruptions; SmallWebRTC gives browser AEC | Best framework *if* continuous full-duplex conversation is needed later. Heavy and built for continuous chat, not push-to-talk + agent tasks. Candidate for Phase 4, not MVP. |
| pipecat-mcp-server | BSD-2, slowing | MCP; ngrok/phone exposure; requires broad Bash/Edit allow-list | Excluded (security). |
| HF speech-to-speech | Apache-2.0, ~13.8k★ | Monolithic VAD→STT→LLM→TTS; `--mac-optimal-settings` (Parakeet/MLX Whisper, Qwen3-TTS/Kokoro), echo cancellation, barge-in | No agent/tool concept. Excellent **reference** for MLX model choices and echo handling. |
| RealtimeSTT / RealtimeTTS | Apache-2.0, active | Libraries | Lightweight building blocks but weak MLX/Metal acceleration. Borrow patterns. |
| **jvosloo/claude-voice** | MIT, tiny community | macOS daemon, push-to-talk, Parakeet/MLX Whisper, Kokoro via mlx-audio, Claude Code hooks over Unix socket | Closest feature match; injects keystrokes into focused app; no echo handling; not maintainable dependency. **Borrow ideas.** |
| aayushdebugging/claude-voice | MIT, small | External driver on `claude -p` stream-json → sentence-chunked interruptible TTS | Cloud defaults (Groq/ElevenLabs); no permission handling. **Borrow the stream-json→sentence TTS pattern.** |
| claude-code-tools voice plugin | — | Hooks + agent emits spoken-summary marker | **Borrow the "spoken summary" convention.** |
| Handy (cjpais/Handy) | MIT, ~40k★, active | Offline dictation (Whisper/Parakeet) typed into focused app | Strong stopgap for *input only*; requires Accessibility permission; no TTS, permissions, progress. |
| VoiceInk | GPL-3.0 | Dictation | GPL; input only. |
| Claude Code `/voice` | first-party | Cloud dictation | Excluded (cloud audio). |
| LiveKit Agents, Wyoming | Apache / MIT | Cloud-first / unauthenticated TCP | Poor fit. |

**Conclusion:** no existing project satisfies the combination of *local-only + agent-owned session + permission surfacing + two-level cancel + curated progress*. The material effort savings come from **reusing model runtimes** (parakeet-mlx, mlx-whisper, kokoro-onnx, Silero ONNX, sounddevice) and the **Claude Agent SDK**, not from adopting an application. Custom code is limited to the orchestrator, adapters and UI (~2–4k LOC estimated).

---

## 8. Alternatives considered (brief §6.3)

| Alt | Description | Quality | Latency | Security/corp fit | Effort | Maintenance |
|---|---|---|---|---|---|---|
| **A. Minimal native baseline** | Shell/Swift wrapper: Apple SpeechTranscriber (or Handy) → `claude -p --resume` per turn → `say` | Medium (Apple STT weaker on jargon; `say` less natural) | Good; but per-turn process start (~1–3 s) | Best: almost no third-party deps | Low (days) | Low |
| **B. Python MLX pipeline + Agent SDK driver** *(recommended)* | Python asyncio orchestrator; parakeet-mlx / mlx-whisper; kokoro-onnx; sounddevice; Claude Agent SDK (`cli_path` → installed CLI); Textual TUI | High (best local models) | Good, warm models resident | Medium: PyPI + HF models need approval; all local, no listeners | Medium | Medium (pinned deps) |
| **C. Native Swift app** | AVAudioEngine + VPIO AEC; FluidAudio Parakeet; Kokoro Core ML; drive CLI via stream-json subprocess (no Swift SDK) | High; best AEC/barge-in | Best | Requires Xcode, code signing; MDM may block unsigned apps **[?]** | High | Medium-high |
| **D. Adopt VoiceMode / Pipecat** | Use existing app/framework | High | Good | VoiceMode: agent-controlled mic, cloud fallback; Pipecat: heavy | Low-medium | Depends on upstream |

Recommendation: **B**, with **A's components as fallbacks** (Apple STT/`say`) and **C's VPIO helper as an optional Phase 4 module**. See `02-architecture.md`.
