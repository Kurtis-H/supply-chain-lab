#!/usr/bin/env bash
# Every manifest in deploy/unsafe/ must be refused by Conftest, for the reason on
# its "# expect:" line. A refusal for some other reason proves nothing.
set -euo pipefail
conftest=${CONFTEST:-conftest}
status=0
for f in deploy/unsafe/*.yaml; do
  want=$(sed -n '1s/^# expect: //p' "$f")
  if out=$("$conftest" test --policy deploy/policy --no-color "$f" 2>&1); then
    echo "::error file=$f::accepted, but it should be refused ($want)"; status=1
  elif grep -qF "$want" <<<"$out"; then
    echo "refused as expected: $f ($want)"
  else
    echo "::error file=$f::refused, but not for: $want"; echo "$out"; status=1
  fi
done
exit $status
