#!/bin/bash
# Focus-verified paste-back helper for QuickPrompt.
# Reads text from stdin, copies it to the Wayland clipboard, waits until the
# recorded Hyprland window regains focus (up to ~300 ms), then dispatches
# Omarchy's universal paste. Falls back to copy-only + notification on timeout.

set -euo pipefail

mode="paste"
target_addr=""
notify_title="QuickPrompt"
notify_body="Copied to clipboard"

while (( $# > 0 )); do
  case "$1" in
    --copy-only)
      mode="copy"
      shift
      ;;
    --address)
      target_addr="${2:-}"
      shift 2
      ;;
    --notify-title)
      notify_title="${2:-$notify_title}"
      shift 2
      ;;
    --notify-body)
      notify_body="${2:-$notify_body}"
      shift 2
      ;;
    *)
      shift
      ;;
  esac
done

text="$(cat)"
printf '%s' "$text" | wl-copy

if [[ "$mode" == "copy" ]]; then
  exit 0
fi

if [[ -n "$target_addr" ]]; then
  hyprctl dispatch focuswindow "address:$target_addr" >/dev/null 2>&1 || true
  focused=0
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
    current="$(hyprctl activewindow -j 2>/dev/null | jq -r '.address // ""' 2>/dev/null || true)"
    if [[ "$current" == "$target_addr" ]]; then
      focused=1
      break
    fi
    sleep 0.025
  done
  if (( ! focused )); then
    omarchy-notification-send -g "󰆏" "$notify_title" "$notify_body" >/dev/null 2>&1 || true
    exit 0
  fi
else
  sleep 0.08
fi

hyprctl dispatch 'o.universal_paste' >/dev/null 2>&1 || true
