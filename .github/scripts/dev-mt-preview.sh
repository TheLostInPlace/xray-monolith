#!/usr/bin/env bash
# Merges dev and the open dev-mt pull requests over upstream dev-mt for a preview build
#   plan   picks the pull requests and says whether anything changed since the last preview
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
	local add=" ${ADD:-} " skip=" ${SKIP:-} " verb n sha draft title
	if [[ -f "${LIST_FILE:-}" ]]; then
		while read -r verb n _; do
			case "$verb" in
				add) add+="$n " ;;
				skip) skip+="$n " ;;
			esac
		done < <(sed 's/#.*//; s/\r$//' "$LIST_FILE")
	fi

	gh pr list --repo "$UPSTREAM" --base dev-mt --state open --limit 200 \
		--json number,headRefOid,isDraft,title \
		--jq '.[] | [.number, .headRefOid, .isDraft, .title] | @tsv' > "$OUT/open.tsv"

	: > "$OUT/candidates.tsv"
	: > "$OUT/listed-out.tsv"
	while IFS=$'\t' read -r n sha draft title; do
		if [[ "$skip" == *" $n "* ]]; then
			printf '%s\t%s\t%s\n' "$n" "$sha" "$title" >> "$OUT/listed-out.tsv"
		elif [[ "$draft" != true || "${DRAFTS:-false}" == true || "$add" == *" $n "* ]]; then
			printf '%s\t%s\t%s\n' "$n" "$sha" "$title" >> "$OUT/candidates.tsv"
		fi
	done < "$OUT/open.tsv"

	# added pull requests may target any branch, dev ones get tried on MT this way
	for n in $add; do
		[[ "$skip" == *" $n "* ]] && continue
		grep -q "^$n"$'\t' "$OUT/candidates.tsv" && continue
		gh pr view "$n" --repo "$UPSTREAM" --json number,headRefOid,state,title \
			--jq 'select(.state == "OPEN") | [.number, .headRefOid, .title] | @tsv' >> "$OUT/candidates.tsv"
	done
	sort -n -o "$OUT/candidates.tsv" "$OUT/candidates.tsv"

	local base dev hash
	base=$(gh api "repos/$UPSTREAM/git/ref/heads/dev-mt" --jq .object.sha)
	dev=$(gh api "repos/$UPSTREAM/git/ref/heads/dev" --jq .object.sha)
	{
		echo "dev-mt $base"
		echo "dev $dev"
		cut -f1,2 "$OUT/candidates.tsv"
	} > "$OUT/manifest"
	hash=$(sha256sum "$OUT/manifest" | cut -c1-16)
	out base "$base"
	out dev "$dev"
	out manifest "$hash"

	local last body=""
	last=$(gh release list --repo "$REPO" --limit 100 --json tagName,createdAt \
		--jq '[.[] | select(.tagName | startswith("dev-mt-preview-"))] | sort_by(.createdAt) | last | .tagName // empty')
	[[ -n "$last" ]] && body=$(gh release view "$last" --repo "$REPO" --json body --jq .body)
	if [[ "${FORCE:-false}" != true && "$body" == *"manifest: $hash"* ]]; then
		summary "Nothing changed since $last"
		out build false
		return
	fi
	summary "Building dev-mt ${base:0:9}, dev ${dev:0:9} and $(wc -l < "$OUT/candidates.tsv") pull requests"
	out build true
}

cell() {
	local s=${1//|/\\|}
	printf '%s' "$s"
}

conflicts() {
	git diff --name-only --diff-filter=U | head -3 | paste -sd, - | sed 's/,/, /g'
}

merge() {
	: "${BASE:?}" "${DEV:?}" "${MANIFEST:?}" "${BRANCH:?}"
	export GIT_AUTHOR_NAME="dev-mt preview" GIT_AUTHOR_EMAIL="actions@users.noreply.github.com"
	export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"

	git checkout -q --detach "$BASE"
	git fetch -q origin dev

	local dev_state rows="" n sha title head files
	if git merge -q --no-ff --no-edit -m "preview: merge dev" "$DEV" > /dev/null; then
		dev_state="merged"
	else
		files=$(conflicts)
		git merge --abort
		dev_state="conflict in $files, left out"
	fi

	while IFS=$'\t' read -r n sha title; do
		git fetch -q origin "refs/pull/$n/head"
		head=$(git rev-parse FETCH_HEAD)
		if git merge -q --no-ff --no-edit -m "preview: merge #$n $title" FETCH_HEAD > /dev/null; then
			rows+="| #$n $(cell "$title") | ${head:0:9} | merged |"$'\n'
		else
			files=$(conflicts)
			git merge --abort
			rows+="| #$n $(cell "$title") | ${head:0:9} | conflict in $(cell "$files"), left out |"$'\n'
		fi
	done < "$OUT/candidates.tsv"

	while IFS=$'\t' read -r n sha title; do
		rows+="| #$n $(cell "$title") | ${sha:0:9} | left out by list |"$'\n'
	done < "$OUT/listed-out.tsv"

	local result tag
	result=$(git rev-parse HEAD)
	tag="dev-mt-preview-$(date -u +%Y%m%d-%H%M)-${result:0:9}"
	out sha "$result"
	out tag "$tag"

	{
		echo "Unreviewed preview of upstream \`dev-mt\` with \`dev\` and the open \`dev-mt\` pull requests merged in. Not an upstream release."
		echo
		echo "| Part | Commit | State |"
		echo "|---|---|---|"
		echo "| dev-mt | ${BASE:0:9} | base |"
		echo "| dev | ${DEV:0:9} | $dev_state |"
		printf '%s' "$rows"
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
