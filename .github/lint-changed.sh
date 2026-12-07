#!/usr/bin/env bash
set -euo pipefail

GLUALINT="${GLUALINT:-./glualint}"
BASE_SHA="${BASE_SHA:-}"
HEAD_SHA="${HEAD_SHA:-}"

if [[ -n "$BASE_SHA" && -n "$HEAD_SHA" ]]; then
	range="$BASE_SHA...$HEAD_SHA"
	line_filter=1
else
	range="HEAD^...HEAD"
	line_filter=0
fi

mapfile -t files < <(git diff --name-only --diff-filter=d "$range" -- '*.lua')

if [[ ${#files[@]} -eq 0 ]]; then
	echo "No changed Lua files to lint."
	exit 0
fi

findings=0

for f in "${files[@]}"; do
	[[ -f "$f" ]] || continue

	changed_lines=""
	if [[ "$line_filter" -eq 1 ]]; then
		changed_lines="$(git diff --unified=0 "$range" -- "$f" | awk '
			/^@@ / {
				plus = $3
				sub(/^\+/, "", plus)
				n = split(plus, p, ",")
				start = p[1] + 0
				count = (n > 1) ? p[2] + 0 : 1
				for (i = 0; i < count; i++) print start + i
			}')"
	fi

	lint_out="$("$GLUALINT" --output-format standard lint "$f" || true)"
	[[ -z "$lint_out" ]] && continue

	kept="$(printf '%s\n' "$lint_out" | awk -v changed="$changed_lines" -v filter="$line_filter" '
		BEGIN {
			if (filter) {
				n = split(changed, arr, "\n")
				for (i = 1; i <= n; i++) if (arr[i] != "") cl[arr[i] + 0] = 1
			}
		}
		match($0, /^(.+): \[(Warning|Error)\] line ([0-9]+), column ([0-9]+) - line ([0-9]+), column ([0-9]+): (.*)$/, m) {
			file = m[1]; level = m[2]; l1 = m[3] + 0; c1 = m[4] + 0; l2 = m[5] + 0; msg = m[7]
			keep = 1
			if (filter) {
				keep = 0
				for (l = l1; l <= l2; l++) if (l in cl) { keep = 1; break }
			}
			if (!keep) next
			ghlevel = (level == "Error") ? "error" : "warning"
			printf "::%s file=%s,line=%d,col=%d,endLine=%d::%s\n", ghlevel, file, l1, c1, l2, msg
		}')"

	if [[ -n "$kept" ]]; then
		printf '%s\n' "$kept"
		findings=$((findings + $(printf '%s\n' "$kept" | grep -c '^::')))
	fi
done

if [[ "$findings" -gt 0 ]]; then
	echo "glualint reported $findings issue(s) on changed lines." >&2
	exit 1
fi

echo "No glualint issues on changed lines."
