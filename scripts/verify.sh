#!/usr/bin/env bash
# scripts/verify.sh [--full] — nanyaru (yarn Berry, Next 16, no tests).
# Quick: typegen -> typecheck -> eslint --max-warnings=0. --full: + next build. English-only output.
# A branch that only touches prose (*.md, docs/evidence/) or harness files is not verified as code (verify_scope below); VERIFY_SCOPE=all forces everything.
set -uo pipefail
# local runs go through the harness wrapper (declared Node, one verify at a time, timing log); CI has no wrapper and runs this file directly
W="$HOME/Desktop/liberty/docs/agent-harness/scripts/verify-run.sh"; [ -n "${VERIFY_WRAPPED:-}" ] || [ ! -f "$W" ] || exec bash "$W" "$0" "$@"
cd "$(dirname "$0")/.." || exit 1
FULL=0; [ "${1:-}" = "--full" ] && FULL=1
if [ -f .wt.env ]; then set -a; . ./.wt.env; set +a; fi

redact() { printf '%s ' "$@" | sed -E 's#([A-Za-z_]*URL=)[^[:space:]]*#\1<redacted>#g; s#((postgres(ql)?|mysql)://)[^[:space:]@]*@#\1***@#g'; }
step() { local name=$1; shift; echo; echo "==> $name: $(redact "$@")"; "$@" || { echo "FAILED: $name"; exit 1; }; }
# --- scope (identical in every repo; source: 02-tdd §14.2) ---
# verify_scope <package dir>... prints what this branch touches: "all", "none" (prose and PR evidence only), or the touched package dirs and/or "harness".
# Input: the diff against the integration branch plus uncommitted files; a rename counts on both sides. A file inside a package belongs to it
# whatever its type. Outside the packages only *.md and docs/evidence/ need no verify (a test may read any other file); the rest means "all".
# CI always verifies everything: the release check and the canary must not depend on how the runner checked the code out.
verify_scope() {
  if [ "${VERIFY_SCOPE:-auto}" = all ] || [ -n "${GITHUB_ACTIONS:-}" ]; then echo all; return; fi
  local base mb files f p hit="" seen=""
  base=origin/develop; git rev-parse -q --verify "$base" >/dev/null 2>&1 || base=origin/main
  mb=$(git merge-base "$base" HEAD 2>/dev/null) || { echo all; return; }
  files=$( { git diff --name-only --no-renames "$mb" HEAD; git status --porcelain --untracked-files=all | cut -c4- | awk '{ n = split($0, a, " -> "); for (i = 1; i <= n; i++) print a[i] }'; } 2>/dev/null | sort -u )
  [ -n "$files" ] || { echo all; return; }
  while IFS= read -r f; do
    seen=1
    for p in "$@"; do
      case "$f" in "$p"/*) case " $hit " in *" $p "*) ;; *) hit="$hit $p" ;; esac; continue 2 ;; esac
    done
    case "$f" in
      *.md|docs/evidence/*) continue ;;
      scripts/wt-setup.sh|scripts/git-hooks/*|.githooks/*|.github/*|.claude/*|.worktreeinclude)
        case " $hit " in *" harness "*) ;; *) hit="$hit harness" ;; esac; continue ;;
    esac
    echo all; return
  done <<EOF
$files
EOF
  # bash 3.2 feeds the loop from a temp file: where none can be written the loop does not run, and no file was looked at
  [ -n "$seen" ] || { echo all; return; }
  hit=${hit# }; echo "${hit:-none}"
}
want() { [ "$SCOPE" = all ] && return 0; case " $SCOPE " in *" $1 "*) return 0 ;; esac; return 1; }
harness_check() { local f rc=0; for f in scripts/wt-setup.sh scripts/git-hooks/* .githooks/*; do [ -f "$f" ] || continue; bash -n "$f" || rc=1; if command -v shellcheck >/dev/null 2>&1; then shellcheck -S error "$f" || rc=1; fi; done; return $rc; }
# --- end scope ---
SCOPE=$(verify_scope); echo "verify scope: $SCOPE"   # one package: all | harness | none
if want harness; then step "[harness] shell syntax" harness_check; fi
[ "$SCOPE" = all ] || { echo "OK: verify$([ "$FULL" -eq 1 ] && printf ' --full') passed"; exit 0; }

step "typegen"   yarn next typegen
step "typecheck" yarn tsc --noEmit
step "lint"      yarn eslint . --max-warnings=0
echo; echo "==> test: no test runner in this repo (skipped)"
if [ "$FULL" -eq 1 ]; then
  step "build" yarn build
fi
echo
if [ "$FULL" -eq 1 ]; then echo "OK: verify --full passed"; else echo "OK: verify passed"; fi
