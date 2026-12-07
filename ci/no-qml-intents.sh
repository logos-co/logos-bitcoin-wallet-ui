#!/usr/bin/env bash
# The view neither asks for an intent nor answers one: the backend asks other apps through
# intents_module (src/bitcoin_wallet_ui_backend.cpp). Fails on any logos.request(, logos.respond(
# or onIntentRequested in the view's QML and JS under DIR (default qml/); ci/ and tests/ are not
# the view. Prints NO_QML_INTENTS when there is none.
set -euo pipefail
dir=${1:-qml}
pat='logos\.request\(|logos\.respond\(|onIntentRequested'

# Positive control first: a grep over a moved file passes by finding nothing.
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
printf '%s\n' 'logos.request("tor.manage", ({}), function (res) {})' \
              'logos.respond(id, true, ({}), "")' \
              'function onIntentRequested(requestId, intent, params) {}' > "$tmp"
[ "$(grep -cE "$pat" "$tmp")" = 3 ] || { echo "::error::the tripwire no longer finds an intent call"; exit 1; }

files=()
while IFS= read -r -d '' f; do files+=("$f"); done < <(find "$dir" \( -name '*.qml' -o -name '*.js' \) -print0)
[ "${#files[@]}" -gt 0 ] || { echo "::error::no QML or JS under $dir; is this the view?"; exit 1; }
if grep -nE "$pat" "${files[@]}"; then
  echo "::error::the view asks for or answers an intent above. Its backend asks, through intents_module."
  exit 1
fi
echo "NO_QML_INTENTS"
