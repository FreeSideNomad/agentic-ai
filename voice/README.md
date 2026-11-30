# Claude Code Voice Interface

Local, hands-free (spoken commit phrase) voice front-end for Claude Code on Apple Silicon. **Phase 0: discovery and design — not yet implemented.**

- [00 — Decisions log](docs/00-decisions-log.md)
- [01 — Discovery and research](docs/01-discovery-and-research.md)
- [02 — Architecture and ADRs](docs/02-architecture.md)
- [03 — Implementation plan](docs/03-implementation-plan.md)
- [Read-only Mac discovery script](discovery/mac-discovery.sh)

## Run the discovery script (read-only)

```bash
mkdir -p ~/claude-voice-discovery && cd ~/claude-voice-discovery
curl -fsSL -o mac-discovery.sh \
  https://raw.githubusercontent.com/FreeSideNomad/agentic-ai/claude/voice-spec-architecture-jo2b3r/voice/discovery/mac-discovery.sh
less mac-discovery.sh          # read it first
bash mac-discovery.sh          # writes discovery-report.txt
open -e discovery-report.txt   # review before sharing
```
