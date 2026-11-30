#!/usr/bin/env bash
# Read-only environment discovery for the Claude Code voice interface (Phase 0).
# - Installs nothing, downloads nothing, changes no settings.
# - Never prints credentials: it reports only whether config files EXIST and
#   which top-level keys they contain, never their values.
# Usage:  bash mac-discovery.sh            -> writes ./discovery-report.txt
#         bash mac-discovery.sh -         -> prints to the terminal
# Review the output before sharing it.
# Compatible with the macOS system bash (3.2) and BSD userland. Does not call
# python3 (on Macs without Command Line Tools that triggers an install dialog).
set -u
if [ "${1:-}" != "-" ]; then
  out="${1:-discovery-report.txt}"
  echo "Writing report to: $out"
  exec 3>&1 > "$out" 2>&1
fi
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
if xcode-select -p >/dev/null 2>&1 || [ "$(command -v python3)" != "/usr/bin/python3" ]; then
  have python3 && python3 --version 2>&1
else
  echo "python3: only the /usr/bin stub (Command Line Tools not installed) - not invoked"
fi
have uv && uv --version
node --version 2>/dev/null
if xcode-select -p >/dev/null 2>&1; then
  xcode-select -p; swift --version 2>/dev/null | head -1
else
  echo "Xcode Command Line Tools: not installed (swift/git stubs not invoked)"
fi
have brew && { brew --version | head -1; brew config 2>/dev/null | grep -E 'HOMEBREW_PREFIX|CPU|macOS'; brew list --formula 2>/dev/null | grep -Ei 'portaudio|ffmpeg|espeak|whisper|sox|python@' ; }
have docker && docker --version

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
    # top-level keys only, never values (JavaScript for Automation ships with macOS)
    osascript -l JavaScript - "$f" <<'JXA' 2>&1 | sed 's/^/  /'
function run(argv) {
  ObjC.import('Foundation');
  var s = $.NSString.stringWithContentsOfFileEncodingError(argv[0], 4, null);
  if (!s) return "unreadable";
  var d; try { d = JSON.parse(s.js); } catch (e) { return "not valid JSON"; }
  var p = (d && typeof d.permissions === "object") ? d.permissions : {};
  return "keys: " + Object.keys(d).sort().join(", ") +
         "\npermissions keys: " + Object.keys(p).sort().join(", ") +
         "\ndefaultMode: " + (p.defaultMode === undefined ? "(unset)" : p.defaultMode);
}
JXA
  fi
done
# Auth mode indicators: names only
env | grep -Eo '^(CLAUDE_CODE_USE_BEDROCK|CLAUDE_CODE_USE_VERTEX|ANTHROPIC_BASE_URL|ANTHROPIC_API_KEY|ANTHROPIC_AUTH_TOKEN|ANTHROPIC_MODEL|AWS_PROFILE|CLAUDE_CODE_[A-Z_]*)=' | sort -u || true
echo "session project dirs: $(find ~/.claude/projects -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l | tr -d ' ')"

section "Audio devices"
system_profiler SPAudioDataType 2>/dev/null | grep -E '^[[:space:]]{8}[^ ].*:$|Input Channels|Output Channels|Default (Input|Output|System Output) Device|Transport' || true

section "Speech assets (Apple)"
ls /System/Library/Speech/Voices 2>/dev/null | head -20
ls ~/Library/Assistant 2>/dev/null | head
say -v '?' 2>/dev/null | grep -Ei 'en_|en-' | head -40
defaults read com.apple.speech.recognition.AppleSpeakableItems 2>/dev/null >/dev/null && echo "speakable items prefs present"

section "Privacy permission state for Terminal (TCC - may be unreadable, that's fine)"
sqlite3 ~/Library/Application\ Support/com.apple.TCC/TCC.db "select client,service,auth_value from access where service in ('kTCCServiceMicrophone','kTCCServiceSpeechRecognition')" 2>/dev/null || echo "TCC db not readable (expected on managed Macs)"

section "Network reachability (HEAD only, no data sent)"
for u in https://huggingface.co https://pypi.org https://github.com https://formulae.brew.sh; do
  code=$(curl -s -o /dev/null -I -m 8 -w '%{http_code}' "$u" 2>/dev/null); echo "$u -> ${code:-fail}"
done
echo; echo "Done. Review before sharing."
if [ -n "${out:-}" ]; then echo "Done. Report written to $out - review it before sharing." >&3; fi
