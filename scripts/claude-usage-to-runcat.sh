#!/bin/bash
# claude-usage-to-runcat.sh
# Fetches Claude.ai personal usage (5h / 7d / 7d-Opus) via the unofficial
# claude.ai/api/organizations/{org_id}/usage endpoint and writes a RunCat Neo
# Custom Metrics JSON file. Designed to run hourly via launchd.
set -euo pipefail

BASE_DIR="$HOME/runcat-neo-extension"
CONFIG_FILE="$HOME/.claude-usage-session"
OUT_DIR="$BASE_DIR/data"
OUT_FILE="$OUT_DIR/claude-usage.json"
TMP_FILE="$OUT_DIR/.claude-usage.json.tmp"
LOG_FILE="$OUT_DIR/claude-usage.log"

mkdir -p "$OUT_DIR"

log() { printf '[%s] %s\n' "$(date -u +%FT%TZ)" "$*" >> "$LOG_FILE"; }

# --- dependency check -------------------------------------------------
if ! command -v jq >/dev/null 2>&1; then
  log "ERROR: jq not found. Install with: brew install jq"
  exit 1
fi

if ! command -v swift >/dev/null 2>&1; then
  log "ERROR: swift not found. Install Xcode Command Line Tools: xcode-select --install"
  exit 1
fi

# --- config check -------------------------------------------------------
if [[ ! -f "$CONFIG_FILE" ]]; then
  log "ERROR: config file not found at $CONFIG_FILE"
  exit 1
fi

# shellcheck disable=SC1090
source "$CONFIG_FILE"

if [[ -z "${SESSION_KEY:-}" || -z "${ORG_ID:-}" ]]; then
  log "ERROR: SESSION_KEY or ORG_ID missing in $CONFIG_FILE"
  exit 1
fi

# --- fetch (via URLSession, not curl) --------------------------------------
# curl's TLS fingerprint gets Cloudflare-challenged even with a full cookie
# jar copied from the browser. URLSession uses Apple's native TLS stack,
# same as any legitimate macOS/iOS app, which is not broadly blocked.
FETCH_SCRIPT="$BASE_DIR/scripts/fetch-usage.swift"
if [[ ! -f "$FETCH_SCRIPT" ]]; then
  log "ERROR: $FETCH_SCRIPT not found"
  exit 1
fi

if ! RESPONSE=$(SESSION_KEY="$SESSION_KEY" ORG_ID="$ORG_ID" swift "$FETCH_SCRIPT" 2>>"$LOG_FILE"); then
  log "ERROR: fetch-usage.swift failed (see message above in log; session key may be expired or Cloudflare still blocking)"
  exit 1
fi

if ! jq -e . >/dev/null 2>&1 <<< "$RESPONSE"; then
  log "ERROR: response was not valid JSON: ${RESPONSE:0:200}"
  exit 1
fi

# NOTE on schema: the real API uses "utilization" (0-100, used%) and
# "resets_at" — not "utilization_pct"/"reset_at" as third-party docs claimed.
# seven_day_opus can be null (no separate Opus tracking on this plan/usage
# pattern); handled gracefully below via fmt()/bar().
FIVE_H_UTIL=$(jq -r '.five_hour.utilization // empty' <<< "$RESPONSE")
if [[ -z "$FIVE_H_UTIL" ]]; then
  log "ERROR: five_hour.utilization missing from response: ${RESPONSE:0:200}"
  exit 1
fi

NOW=$(date -u +"%Y-%m-%dT%H:%M:%SZ")

# --- write atomically (remaining %, normalized bar computed in jq) ---------
jq \
  --arg now "$NOW" \
  '
  def fmt(u): if u == null then "데이터 없음"
              else (((100-u)*10 | round) / 10 | tostring) + "% 남음"
              end;
  {
    title: "Claude Usage",
    symbol: "gauge.with.dots.needle.67percent",
    metricsBarValue: (
      .five_hour.utilization as $u
      | if $u == null then "N/A" else (((100-$u)*10 | round) / 10 | tostring) + "%" end
    ),
    metrics: (
      [
        {title: "5h 세션",  u: .five_hour.utilization},
        {title: "7일 전체", u: .seven_day.utilization},
        {title: "7일 Opus", u: (.seven_day_opus.utilization // null)}
      ] | map(
        if .u == null then
          {title, formattedValue: "데이터 없음"}
        else
          {title, formattedValue: fmt(.u), normalizedValue: ((100-.u)/100)}
        end
      )
    ),
    lastUpdatedDate: $now
  }
  ' <<< "$RESPONSE" > "$TMP_FILE"

mv "$TMP_FILE" "$OUT_FILE"
SEVEN_D_UTIL=$(jq -r '.seven_day.utilization // "n/a"' <<< "$RESPONSE")
log "OK: wrote $OUT_FILE (5h used=${FIVE_H_UTIL}% 7d used=${SEVEN_D_UTIL}%)"
