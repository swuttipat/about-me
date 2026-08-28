#!/usr/bin/env bash
#
# Checks every https:// URL referenced in index.html.
#
# Buckets:
#   healthy   HTTP 200-399
#   broken    HTTP 404 / 410, or a DNS / connection failure
#   attention HTTP 403 / 429 (usually bot-blocking, not a dead link) and any
#             other unexpected status — reported, but never fails the run
#
# Exits 1 only when the broken bucket is non-empty.

set -uo pipefail

TARGET="${1:-index.html}"
UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36"
SUMMARY="${LINK_CHECK_SUMMARY:-link-check-summary.md}"

if [[ ! -f "$TARGET" ]]; then
  echo "link-check: $TARGET not found" >&2
  exit 2
fi

mapfile -t urls < <(grep -oE 'https://[^"'"'"' )<>]+' "$TARGET" | sed 's/[.,]$//' | sort -u)

if [[ ${#urls[@]} -eq 0 ]]; then
  echo "link-check: no https:// URLs found in $TARGET" >&2
  exit 2
fi

echo "Checking ${#urls[@]} unique URLs from $TARGET"
echo

healthy=()
broken=()
attention=()

probe() {
  # Follows redirects. Prints the final status code, or 000 on a
  # DNS / connection / TLS failure.
  curl -s -o /dev/null -L \
    --max-time 30 \
    --connect-timeout 15 \
    -A "$UA" \
    -w '%{http_code}' \
    "$1" 2>/dev/null
}

for url in "${urls[@]}"; do
  code="$(probe "$url")"

  # A 000 is often a transient network hiccup on a shared runner rather than a
  # genuinely unreachable host, so give it one more chance before condemning it.
  if [[ "$code" == "000" ]]; then
    sleep 3
    code="$(probe "$url")"
  fi

  case "$code" in
    2??|3??)      healthy+=("$code $url");   status="ok" ;;
    404|410|000)  broken+=("$code $url");    status="BROKEN" ;;
    *)            attention+=("$code $url"); status="attention" ;;
  esac

  printf '%-9s %-4s %s\n' "$status" "$code" "$url"
done

{
  echo "# Link check — $(date -u '+%Y-%m-%d')"
  echo
  echo "Checked **${#urls[@]}** unique URLs in \`$TARGET\`."
  echo
  echo "| bucket | count |"
  echo "| --- | --- |"
  echo "| healthy | ${#healthy[@]} |"
  echo "| broken | ${#broken[@]} |"
  echo "| needs a look | ${#attention[@]} |"
  echo

  if [[ ${#broken[@]} -gt 0 ]]; then
    echo "## Broken"
    echo
    echo "404, 410, or unreachable. These are worth fixing."
    echo
    for entry in "${broken[@]}"; do
      echo "- \`${entry%% *}\` — ${entry#* }"
    done
    echo
  fi

  if [[ ${#attention[@]} -gt 0 ]]; then
    echo "## Needs a look"
    echo
    echo "A 403 or 429 usually means the site blocks automated requests"
    echo "(Kaggle does this routinely) rather than that the link is dead."
    echo "Worth opening in a browser to confirm."
    echo
    for entry in "${attention[@]}"; do
      echo "- \`${entry%% *}\` — ${entry#* }"
    done
    echo
  fi

  if [[ ${#broken[@]} -eq 0 && ${#attention[@]} -eq 0 ]]; then
    echo "Everything resolved cleanly."
    echo
  fi
} > "$SUMMARY"

echo
echo "--- summary written to $SUMMARY ---"
echo
cat "$SUMMARY"

if [[ ${#broken[@]} -gt 0 ]]; then
  echo
  echo "link-check: ${#broken[@]} broken link(s)" >&2
  exit 1
fi
