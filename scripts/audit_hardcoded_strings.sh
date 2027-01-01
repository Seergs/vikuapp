#!/usr/bin/env bash
#
# Audits every local package and the Viku app target for user-facing string
# literals that aren't going through a String Catalog yet (see
# docs/LOCALIZATION_PLAN.md), and prints a count per module.
#
# check_package_literals.py decides what counts: it documents the calls it
# looks at (SwiftUI titles, `String(localized:)`, toasts) and when each one is
# considered localized. Packages need `bundle: .module`; the app target
# doesn't, since `Bundle.main` is already correct there. `Text(verbatim:)` is
# never reported (deliberately unlocalized text, see ARCHITECTURE.md §8).
#
# Usage:
#   scripts/audit_hardcoded_strings.sh            # print counts per module
#   scripts/audit_hardcoded_strings.sh --verbose   # also list each match
#   scripts/audit_hardcoded_strings.sh --ci        # exit non-zero if any remain
#
# Wired into CI as the "Localization audit" step of the `lint` job
# (.github/workflows/ci.yaml) via --ci, so a PR introducing a new raw
# literal in an audited module fails
# instead of silently shipping unlocalized copy (VIKU-104).

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

verbose=false
ci_mode=false
for arg in "$@"; do
    case "$arg" in
        --verbose) verbose=true ;;
        --ci) ci_mode=true ;;
        *)
            echo "Unknown argument: $arg" >&2
            echo "Usage: $0 [--verbose] [--ci]" >&2
            exit 2
            ;;
    esac
done

modules=(
    "Packages/Features/Onboarding"
    "Packages/Features/Home"
    "Packages/Features/Kanban"
    "Packages/Features/Projects"
    "Packages/Features/Tasks"
    "Packages/Features/Settings"
    "Packages/Features/Calendar"
    "Packages/Features/Search"
    "Packages/Features/WhatsNew"
    "Packages/VikuDesignSystem"
    "Packages/VikuUI"
    "Packages/VikuRichTextEditor"
    "Packages/VikuWidgetKit"
    "Packages/VikunjaCore"
    "Packages/VikunjaPersistence"
    "Packages/VikunjaNetworking"
    "Packages/VikuAuth"
    "Packages/VikuNavigation"
    "Viku"
)

total=0
printf '%-28s %s\n' "Module" "Raw literals"
printf '%-28s %s\n' "------" "------------"

for module in "${modules[@]}"; do
    # Swift packages keep their code under Sources/; the app target (Viku)
    # has no such subdirectory and is scanned at its own root instead.
    src_dir="$repo_root/$module/Sources"
    if [[ ! -d "$src_dir" ]]; then
        src_dir="$repo_root/$module"
    fi
    if [[ ! -d "$src_dir" ]]; then
        printf '%-28s %s\n' "$module" "(no Sources/ dir)"
        continue
    fi

    # No `|| true`: a crash in the checker must fail the audit, not read as
    # "no matches". Offending literals don't affect its exit status.
    if [[ "$module" == "Viku" ]]; then
        matches="$(python3 "$repo_root/scripts/check_package_literals.py" --main-bundle \
            "$src_dir" "$src_dir/Localizable.xcstrings")"
    else
        catalog="$(find "$src_dir" -name Localizable.xcstrings -print -quit)"
        matches="$(python3 "$repo_root/scripts/check_package_literals.py" "$src_dir" "$catalog")"
    fi

    count=0
    if [[ -n "$matches" ]]; then
        count="$(printf '%s\n' "$matches" | wc -l | tr -d ' ')"
    fi
    total=$((total + count))

    module_name="$(basename "$module")"
    printf '%-28s %s\n' "$module_name" "$count"

    if [[ "$verbose" == true && -n "$matches" ]]; then
        printf '%s\n' "$matches" | sed "s|^$repo_root/||; s|^|    |"
    fi
done

printf '%-28s %s\n' "------" "------------"
printf '%-28s %s\n' "TOTAL" "$total"

if [[ "$ci_mode" == true && "$total" -gt 0 ]]; then
    echo
    echo "error: $total hardcoded string literal(s) found outside the String Catalog mechanism." >&2
    echo "Run with --verbose to list them." >&2
    exit 1
fi
