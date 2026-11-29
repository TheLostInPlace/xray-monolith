#!/usr/bin/env bash
# Merges upstream dev into upstream dev-mt for a preview build
#   plan   says whether either branch moved since the last preview
#   merge  runs inside an upstream clone and pushes the result to the fork
set -euo pipefail

: "${UPSTREAM:?}" "${REPO:?}" "${OUT:?}"
mkdir -p "$OUT"

out() {
	if [[ -n "${GITHUB_OUTPUT:-}" ]]; then echo "$1=$2" >> "$GITHUB_OUTPUT"; else echo "$1=$2"; fi
}

summary() {
	if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then echo "$1" >> "$GITHUB_STEP_SUMMARY"; else echo "$1"; fi
}

plan() {
	local base dev hash last body=""
	base=$(gh api "repos/$UPSTREAM/git/ref/heads/dev-mt" --jq .object.sha)
	dev=$(gh api "repos/$UPSTREAM/git/ref/heads/dev" --jq .object.sha)
	hash=$(printf 'dev-mt %s\ndev %s\n' "$base" "$dev" | sha256sum | cut -c1-16)
	out base "$base"
	out dev "$dev"
	out manifest "$hash"

	last=$(gh release list --repo "$REPO" --limit 100 --json tagName,createdAt \
		--jq '[.[] | select(.tagName | startswith("dev-mt-preview-"))] | sort_by(.createdAt) | last | .tagName // empty')
	[[ -n "$last" ]] && body=$(gh release view "$last" --repo "$REPO" --json body --jq .body)
	if [[ "${FORCE:-false}" != true && "$body" == *"manifest: $hash"* ]]; then
		summary "Nothing changed since $last"
		out build false
		return
	fi
	summary "Building dev-mt ${base:0:9} with dev ${dev:0:9}"
	out build true
}

cell() {
	local s=${1//|/\\|}
	printf '%s' "$s"
}

conflicts() {
	git diff --name-only --diff-filter=U | sed -n 1,3p | paste -sd, - | sed 's/,/, /g'
}

# a pull request merge goes in as its diff against dev, a plain commit as itself
pick() {
	local -a mainline=()
	if (( $(git rev-list --parents -n 1 "$1" | wc -w) > 2 )); then mainline=(-m 1); fi
	git cherry-pick -x --keep-redundant-commits "${mainline[@]}" "$1"
}

merge() {
	: "${BASE:?}" "${DEV:?}" "${MANIFEST:?}" "${BRANCH:?}"
	export GIT_AUTHOR_NAME="dev-mt preview" GIT_AUTHOR_EMAIL="actions@users.noreply.github.com"
	export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"

	git checkout -q --detach "$BASE"
	git fetch -q origin dev

	# dev commits not yet in dev-mt, one per first parent commit, oldest first
	local -a shas=() subjects=() states=()
	local sha subject i
	while IFS=$'\t' read -r sha subject; do
		shas+=("$sha")
		subjects+=("$subject")
	done < <(git log --first-parent --reverse --format='%H%x09%s' "$BASE..$DEV")

	local state
	if (( ${#shas[@]} == 0 )); then
		state="already in dev-mt"
	elif git merge -q --no-ff --no-edit -m "preview: merge dev" "$DEV" > /dev/null; then
		state="merged"
		for i in "${!shas[@]}"; do states[i]="merged"; done
	else
		state="conflict in $(conflicts), applied one change at a time"
		git merge --abort
		# later dev commits contain the earlier ones, so each change goes in as its own diff
		for i in "${!shas[@]}"; do
			if pick "${shas[i]}" > /dev/null 2>&1; then
				states[i]="merged"
			else
				states[i]="conflict in $(conflicts), left out"
				git cherry-pick --abort
			fi
		done
	fi

	local rows="" n title
	for i in "${!shas[@]}"; do
		sha=${shas[i]}
		subject=${subjects[i]}
		if [[ "$subject" =~ ^Merge\ pull\ request\ \#([0-9]+) ]]; then
			n=${BASH_REMATCH[1]}
			title=$(git log -1 --format=%b "$sha" | sed -n 1p)
			rows+="| #$n $(cell "${title:-$subject}") | ${sha:0:9} | $(cell "${states[i]}") |"$'\n'
		else
			rows+="| $(cell "$subject") | ${sha:0:9} | $(cell "${states[i]}") |"$'\n'
		fi
	done

	local result tag
	result=$(git rev-parse HEAD)
	tag="dev-mt-preview-$(date -u +%Y%m%d-%H%M)-${result:0:9}"
	out sha "$result"
	out tag "$tag"

	{
		echo "Preview of upstream \`dev-mt\` with upstream \`dev\` merged in. Only merged pull requests, nothing open. Not an upstream release."
		echo
		echo "| Branch | Commit | State |"
		echo "|---|---|---|"
		echo "| dev-mt | ${BASE:0:9} | base |"
		echo "| dev | ${DEV:0:9} | $state |"
		if [[ -n "$rows" ]]; then
			echo
			echo "From \`dev\`, not yet in \`dev-mt\`, oldest first"
			echo
			echo "| Change | Commit | State |"
			echo "|---|---|---|"
			printf '%s' "$rows"
		fi
		echo
		echo "Source: https://github.com/$REPO/tree/$tag"
		echo
		echo "<!-- manifest: $MANIFEST -->"
	} > "$OUT/notes.md"
	cat "$OUT/notes.md" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"

	if [[ "${DRY_RUN:-}" == 1 ]]; then
		echo "dry run, $tag at $result not pushed"
	else
		git push -q --force "https://x-access-token:${GH_TOKEN:?}@github.com/$REPO.git" "HEAD:refs/heads/$BRANCH"
	fi
}

case "${1:-}" in
	plan) plan ;;
	merge) merge ;;
	*) echo "usage: $0 plan|merge" >&2; exit 2 ;;
esac
