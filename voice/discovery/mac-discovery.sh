#!/usr/bin/env bash
# Read-only environment discovery for the Claude Code voice interface (Phase 0).
# - Installs nothing, downloads nothing, changes no settings.
# - Never prints credentials: it reports only whether config files EXIST and
#   which top-level keys they contain, never their values.
# Usage:  bash mac-discovery.sh > discovery-report.txt 2>&1
# Review the output before sharing it.
set -u
section() { printf '\n=== %s ===\n' "$1"; }
have() { command -v "$1" >/dev/null 2>&1; }

section "OS / hardware"
sw_vers 2>/dev/null
uname -m
sysctl -n machdep.cpu.brand_string 2>/dev/null
echo "RAM GB: $(( $(sysctl -n hw.memsize 2>/dev/null || echo 0) / 1073741824 ))"
system_profiler SPHardwareDataType 2>/dev/null | grep -E 'Model Name|Model Identifier|Chip|Total Number of Cores|Memory' || true
df -h / | tail -1

section "Management / security posture (read-only)"
profiles status -type enrollment 2>/dev/null || echo "profiles: n/a"
csrutil status 2>/dev/null || true
spctl --status 2>/dev/null || true
fdesetup status 2>/dev/null || true
# Names only of installed configuration profiles (no payload contents)
profiles list 2>/dev/null | grep -Eo 'profileIdentifier: .*' | head -50 || true
ls /Library/Managed\ Preferences 2>/dev/null | head -50 || true

section "Toolchains"
for t in brew python3 python3.11 python3.12 python3.13 uv pipx pyenv conda node npm bun swift xcodebuild docker ffmpeg sox portaudio git; do
  if have "$t"; then printf '%-10s %s\n' "$t" "$(command -v "$t")"; fi
done
python3 --version 2>&1; have uv && uv --version
node --version 2>/dev/null
swift --version 2>/dev/null | head -1
xcode-select -p 2>/dev/null
have brew && { brew --version | head -1; brew config 2>/dev/null | grep -E 'HOMEBREW_PREFIX|CPU|macOS'; brew list --formula 2>/dev/null | grep -Ei 'portaudio|ffmpeg|espeak|whisper|sox|python@' ; }
have docker && docker version --format 'docker client {{.Client.Version}}' 2>/dev/null

section "Python packaging policy hints (no values)"
for f in ~/.pip/pip.conf ~/.config/pip/pip.conf /Library/Application\ Support/pip/pip.conf ~/.config/uv/uv.toml; do
  [ -f "$f" ] && { echo "exists: $f"; grep -Eo '^[[:space:]]*(index-url|extra-index-url|trusted-host|index)[^=]*' "$f"; }
done
env | grep -Eo '^(PIP_INDEX_URL|UV_INDEX_URL|HF_ENDPOINT|HF_HUB_OFFLINE|HTTPS_PROXY|HTTP_PROXY|NO_PROXY)=' || true

section "Claude Code"
if have claude; then
  command -v claude; claude --version 2>&1
  claude --help 2>&1 | grep -Ei 'output-format|input-format|resume|continue|session-id|permission|print|include-partial|mcp' | head -40
else echo "claude CLI not on PATH"; fi
for f in ~/.claude/settings.json ~/.claude/settings.local.json \
         "/Library/Application Support/ClaudeCode/managed-settings.json" \
         "/Library/Application Support/ClaudeCode/managed-mcp.json"; do
  if [ -f "$f" ]; then
    echo "exists: $f"
    # top-level keys only, never values
    python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("  keys:", sorted(d.keys())); p=d.get("permissions",{}); print("  permissions keys:", sorted(p.keys()) if isinstance(p,dict) else "?"); print("  defaultMode:", p.get("defaultMode") if isinstance(p,dict) else None)' "$f" 2>/dev/null
  fi
done
# Auth mode indicators: names only
env | grep -Eo '^(CLAUDE_CODE_USE_BEDROCK|CLAUDE_CODE_USE_VERTEX|ANTHROPIC_BASE_URL|ANTHROPIC_API_KEY|ANTHROPIC_AUTH_TOKEN|ANTHROPIC_MODEL|AWS_PROFILE|CLAUDE_CODE_[A-Z_]*)=' | sort -u || true
ls ~/.claude/projects 2>/dev/null | wc -l | xargs echo "session project dirs:"

section "Audio devices"
system_profiler SPAudioDataType 2>/dev/null | grep -E '^\s{8}[^ ].*:$|Input Channels|Output Channels|Default (Input|Output|System Output) Device|Transport' || true

section "Speech assets (Apple)"
ls /System/Library/Speech/Voices 2>/dev/null | head -20
ls ~/Library/Assistant 2>/dev/null | head; 
say -v '?' 2>/dev/null | grep -Ei 'en_|en-' | head -40
defaults read com.apple.speech.recognition.AppleSpeakableItems 2>/dev/null >/dev/null && echo "speakable items prefs present"

section "Privacy permission state for Terminal (TCC - may be unreadable, that's fine)"
sqlite3 ~/Library/Application\ Support/com.apple.TCC/TCC.db "select client,service,auth_value from access where service in ('kTCCServiceMicrophone','kTCCServiceSpeechRecognition')" 2>/dev/null || echo "TCC db not readable (expected on managed Macs)"

section "Network reachability (HEAD only, no data sent)"
for u in https://huggingface.co https://pypi.org https://github.com https://formulae.brew.sh; do
  code=$(curl -s -o /dev/null -I -m 8 -w '%{http_code}' "$u" 2>/dev/null); echo "$u -> ${code:-fail}"
done
echo; echo "Done. Review before sharing."
