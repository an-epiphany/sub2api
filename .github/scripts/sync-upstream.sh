#!/usr/bin/env bash

set -euo pipefail

VERSION_FILE=backend/cmd/server/VERSION
GO_MOD_FILE=backend/go.mod
GO_SUM_FILE=backend/go.sum
MAIN_BRANCH=main
CUSTOM_BRANCH=custom-main
CUSTOM_SUFFIX=custom1
CANDIDATE_PREFIX=automation/upstream-sync-
PREPARED_MAIN_BRANCH=automation-prepared-main
PREPARED_CUSTOM_BRANCH=automation-prepared-custom

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

validate_version() {
  [[ ${1:-} =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "invalid version: ${1:-<empty>}"
}

validate_bool() {
  [[ ${1:-} == true || ${1:-} == false ]] || die "invalid boolean: ${1:-<empty>}"
}

# An upstream version is defined by its published release tag (vX.Y.Z), not by
# upstream main: main may already carry unreleased commits such as migrations.
release_version() {
  [[ ${1:-} =~ ^v([0-9]+\.[0-9]+\.[0-9]+)$ ]] || die "invalid upstream release tag: ${1:-<empty>}"
  printf '%s\n' "${BASH_REMATCH[1]}"
}

upstream_release_ref() {
  printf 'refs/tags/v%s\n' "$1"
}

compare_versions() {
  local left=$1
  local right=$2
  local IFS=.
  local left_parts=()
  local right_parts=()
  local index

  validate_version "$left"
  validate_version "$right"
  read -r -a left_parts <<<"$left"
  read -r -a right_parts <<<"$right"

  for index in 0 1 2; do
    if (( 10#${left_parts[$index]} < 10#${right_parts[$index]} )); then
      printf '%s\n' -1
      return
    fi
    if (( 10#${left_parts[$index]} > 10#${right_parts[$index]} )); then
      printf '%s\n' 1
      return
    fi
  done

  printf '%s\n' 0
}

latest_release() {
  local tag
  local version
  local latest=''

  while IFS= read -r tag; do
    if [[ $tag =~ ^v([0-9]+\.[0-9]+\.[0-9]+)-custom1$ ]]; then
      version=${BASH_REMATCH[1]}
      if [[ -z $latest ]] || [[ $(compare_versions "$version" "$latest") == 1 ]]; then
        latest=$version
      fi
    fi
  done

  printf '%s\n' "$latest"
}

classify() {
  local upstream=${1:-}
  local latest=${2:-}
  local tag_exists=${3:-}
  local release_exists=${4:-}
  local comparison=1

  validate_version "$upstream"
  validate_bool "$tag_exists"
  validate_bool "$release_exists"

  if [[ -n $latest ]]; then
    validate_version "$latest"
    comparison=$(compare_versions "$upstream" "$latest")
    (( comparison >= 0 )) || die "upstream version $upstream is older than released version $latest"
  fi

  if [[ $release_exists == true ]] || [[ -n $latest && $comparison == 0 ]]; then
    printf 'noop\n'
  elif [[ $tag_exists == true ]]; then
    printf 'retry-release\n'
  else
    printf 'prepare\n'
  fi
}

render_custom_notes() {
  local upstream_repository=$1
  local upstream_version=$2
  local notes_file=$3

  validate_version "$upstream_version"
  [[ $upstream_repository =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] \
    || die "invalid upstream repository: $upstream_repository"
  [[ -f $notes_file ]] || die "custom release notes file does not exist: $notes_file"
  grep -q '[^[:space:]]' "$notes_file" \
    || die "custom release notes file is empty: $notes_file"

  printf '基于上游 [v%s](https://github.com/%s/releases/tag/v%s) 同步，包含以下自定义功能。\n\n' \
    "$upstream_version" "$upstream_repository" "$upstream_version"
  cat "$notes_file"
}

validate_release_notes() {
  local target_tag=$1
  local upstream_repository=$2
  local upstream_version=$3
  local body
  local expected_intro

  validate_version "$upstream_version"
  [[ $upstream_repository =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] \
    || die "invalid upstream repository: $upstream_repository"
  [[ $target_tag == "v${upstream_version}-${CUSTOM_SUFFIX}" ]] \
    || die "release tag does not match upstream version: $target_tag"
  git cat-file -e "refs/tags/${target_tag}^{tag}" 2>/dev/null \
    || die "annotated release tag does not exist: $target_tag"

  body=$(git tag -l --format='%(contents:body)' "$target_tag")
  expected_intro=$(printf \
    '基于上游 [v%s](https://github.com/%s/releases/tag/v%s) 同步，包含以下自定义功能。' \
    "$upstream_version" "$upstream_repository" "$upstream_version")
  [[ $body == "$expected_intro"$'\n'* ]] \
    || die 'release notes do not start with the expected upstream version'
  grep -Fqx '## 自定义功能' <<<"$body" \
    || die 'release notes do not contain the custom features section'
  grep -Fqx '## 上游更新' <<<"$body" \
    || die 'release notes do not contain the upstream changes section'
}

only_version_conflicted() {
  local conflicts

  conflicts=$(git diff --name-only --diff-filter=U)
  [[ $conflicts == "$VERSION_FILE" ]]
}

resolve_go_mod_conflict() {
  local tmp_dir
  local merge_status=0
  local status=0

  git cat-file -e ":1:${GO_MOD_FILE}" 2>/dev/null || return 1
  git cat-file -e ":2:${GO_MOD_FILE}" 2>/dev/null || return 1
  git cat-file -e ":3:${GO_MOD_FILE}" 2>/dev/null || return 1

  tmp_dir=$(mktemp -d)
  if ! git show ":1:${GO_MOD_FILE}" >"$tmp_dir/base" \
      || ! git show ":2:${GO_MOD_FILE}" >"$tmp_dir/ours" \
      || ! git show ":3:${GO_MOD_FILE}" >"$tmp_dir/theirs"; then
    rm -rf "$tmp_dir"
    return 1
  fi

  cp "$tmp_dir/ours" "$tmp_dir/merged"
  set +e
  git merge-file --diff3 "$tmp_dir/merged" "$tmp_dir/base" "$tmp_dir/theirs" >&2
  merge_status=$?
  set -e
  if (( merge_status < 0 || merge_status > 127 )); then
    rm -rf "$tmp_dir"
    return 1
  fi

  python3 - "$tmp_dir/merged" "$GO_MOD_FILE" <<'PY' || status=$?
import re
import sys

merged_path, out_path = sys.argv[1], sys.argv[2]

MOD_PATH_RE = r'[A-Za-z0-9._~/-]+'
SEMVER_RE = r'v\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?'
REQUIRE_ENTRY_RE = re.compile(
    rf'^\t({MOD_PATH_RE})\s+({SEMVER_RE})(?:\s+(//\s*indirect))?$'
)
OPEN_REQUIRE_RE = re.compile(r'^require\s*\($')
OPEN_OTHER_RE = re.compile(r'^[A-Za-z_][A-Za-z0-9_]*\s*\($')
EMPTY_BLOCK_RE = re.compile(r'^[A-Za-z_][A-Za-z0-9_]*\s*\(\s*\)$')


def strip_comment(line):
    idx = line.find('//')
    return line[:idx].strip() if idx != -1 else line.strip()


def update_block_state(block_kind, line):
    code = strip_comment(line)
    if not code:
        return block_kind
    if block_kind is None:
        if EMPTY_BLOCK_RE.match(code):
            return None
        if OPEN_REQUIRE_RE.match(code):
            return 'require'
        if OPEN_OTHER_RE.match(code):
            return 'other'
        if code == ')':
            raise SystemExit('error: unexpected closing parenthesis in go.mod')
        return None
    if code == ')':
        return None
    if OPEN_REQUIRE_RE.match(code) or OPEN_OTHER_RE.match(code):
        raise SystemExit(f'error: unexpected nested block in go.mod: {line!r}')
    return block_kind


def parse_require_entry(line):
    match = REQUIRE_ENTRY_RE.match(line)
    if not match:
        raise SystemExit(f'error: unsupported go.mod conflict line: {line!r}')
    mod, ver, indirect = match.group(1), match.group(2), match.group(3)
    if mod.startswith('/') or '//' in mod:
        raise SystemExit(f'error: invalid go.mod module path: {mod!r}')
    return mod, (ver, bool(indirect))


def parse_side(side_lines, side_name):
    entries = {}
    for ln in side_lines:
        mod, val = parse_require_entry(ln)
        if mod in entries:
            raise SystemExit(
                f'error: duplicate go.mod module {mod} in {side_name} hunk'
            )
        entries[mod] = val
    return entries


with open(merged_path, 'r', encoding='utf-8') as f:
    lines = f.read().splitlines()

out = []
block_kind = None
i = 0
n = len(lines)
while i < n:
    line = lines[i]
    if line.startswith('<<<<<<<'):
        if block_kind != 'require':
            raise SystemExit('error: go.mod conflict outside require block')
        i += 1
        ours, base, theirs = [], [], []
        while i < n and not lines[i].startswith('|||||||'):
            ours.append(lines[i])
            i += 1
        if i >= n:
            raise SystemExit('error: malformed diff3 block (missing base marker)')
        i += 1
        while i < n and not lines[i].startswith('======='):
            base.append(lines[i])
            i += 1
        if i >= n:
            raise SystemExit('error: malformed diff3 block (missing separator marker)')
        i += 1
        while i < n and not lines[i].startswith('>>>>>>>'):
            theirs.append(lines[i])
            i += 1
        if i >= n:
            raise SystemExit('error: malformed diff3 block (missing end marker)')
        i += 1

        base_map = parse_side(base, 'base')
        ours_map = parse_side(ours, 'ours')
        theirs_map = parse_side(theirs, 'theirs')

        for mod in sorted(base_map.keys() | ours_map.keys() | theirs_map.keys()):
            b = base_map.get(mod)
            o = ours_map.get(mod)
            t = theirs_map.get(mod)
            if o == t:
                chosen = o
            elif o == b:
                chosen = t
            elif t == b:
                chosen = o
            else:
                raise SystemExit(
                    f'error: conflicting go.mod changes for {mod}: '
                    f'base={b} ours={o} theirs={t}'
                )
            if chosen is not None:
                ver, is_indirect = chosen
                suffix = ' // indirect' if is_indirect else ''
                out.append(f'\t{mod} {ver}{suffix}')
    elif line.startswith(('|||||||', '=======', '>>>>>>>')):
        raise SystemExit(f'error: unexpected conflict marker in go.mod: {line!r}')
    else:
        block_kind = update_block_state(block_kind, line)
        out.append(line)
        i += 1

if block_kind is not None:
    raise SystemExit('error: unclosed block in merged go.mod')

# Verify no module is required more than once across the entire go.mod.
seen_mods = set()
verify_block = None
for ln in out:
    prev_block = verify_block
    verify_block = update_block_state(verify_block, ln)
    if prev_block == 'require' and verify_block == 'require':
        code = strip_comment(ln)
        if not code:
            continue
        parts = code.split()
        if len(parts) < 2:
            raise SystemExit(f'error: malformed require line in merged go.mod: {ln!r}')
        mod = parts[0].strip('"')
        if mod in seen_mods:
            raise SystemExit(f'error: duplicate require entry in merged go.mod: {mod}')
        seen_mods.add(mod)
    elif prev_block is None and verify_block is None:
        code = strip_comment(ln)
        parts = code.split()
        if len(parts) >= 3 and parts[0] == 'require' and parts[1] != '(':
            mod = parts[1].strip('"')
            if mod in seen_mods:
                raise SystemExit(f'error: duplicate require entry in merged go.mod: {mod}')
            seen_mods.add(mod)

with open(out_path, 'w', encoding='utf-8') as f:
    if out:
        f.write('\n'.join(out) + '\n')
PY

  rm -rf "$tmp_dir"
  return "$status"
}

resolve_go_sum_conflict() {
  local tmp_dir
  local merge_status=0
  local status=0

  git cat-file -e ":1:${GO_SUM_FILE}" 2>/dev/null || return 1
  git cat-file -e ":2:${GO_SUM_FILE}" 2>/dev/null || return 1
  git cat-file -e ":3:${GO_SUM_FILE}" 2>/dev/null || return 1

  tmp_dir=$(mktemp -d)
  if ! git show ":1:${GO_SUM_FILE}" >"$tmp_dir/base" \
      || ! git show ":2:${GO_SUM_FILE}" >"$tmp_dir/ours" \
      || ! git show ":3:${GO_SUM_FILE}" >"$tmp_dir/theirs"; then
    rm -rf "$tmp_dir"
    return 1
  fi

  cp "$tmp_dir/ours" "$tmp_dir/merged"
  set +e
  git merge-file --diff3 "$tmp_dir/merged" "$tmp_dir/base" "$tmp_dir/theirs" >&2
  merge_status=$?
  set -e
  if (( merge_status < 0 || merge_status > 127 )); then
    rm -rf "$tmp_dir"
    return 1
  fi

  python3 - "$tmp_dir/merged" "$GO_SUM_FILE" <<'PY' || status=$?
import re
import sys

merged_path, out_path = sys.argv[1], sys.argv[2]
SEMVER_RE = re.compile(
    r'^v(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+([0-9A-Za-z.-]+))?$'
)


def parse_line(line):
    parts = line.split()
    if len(parts) != 3 or ':' not in parts[2]:
        raise SystemExit(f'error: malformed go.sum line: {line!r}')
    return parts[0], parts[1], parts[2]


def semver_key(ver_field):
    is_gomod = 1 if ver_field.endswith('/go.mod') else 0
    ver = ver_field[:-7] if is_gomod else ver_field
    match = SEMVER_RE.match(ver)
    if not match:
        return (1, ver, is_gomod)
    major, minor, patch = int(match.group(1)), int(match.group(2)), int(match.group(3))
    pre = match.group(4)
    if pre is None:
        pre_key = (1, ())
    else:
        segs = []
        for seg in pre.split('.'):
            if seg.isdigit():
                segs.append((0, int(seg), ''))
            else:
                segs.append((1, 0, seg))
        pre_key = (0, tuple(segs))
    return (0, major, minor, patch, pre_key, is_gomod, ver)


def sort_key(line):
    mod, ver, digest = parse_line(line)
    return (mod, semver_key(ver), digest)


with open(merged_path, 'r', encoding='utf-8') as f:
    lines = f.read().splitlines()

out = []
i = 0
n = len(lines)
while i < n:
    line = lines[i]
    if line.startswith('<<<<<<<'):
        i += 1
        ours, base, theirs = [], [], []
        while i < n and not lines[i].startswith('|||||||'):
            ours.append(lines[i])
            i += 1
        if i >= n:
            raise SystemExit('error: malformed diff3 block (missing base marker)')
        i += 1
        while i < n and not lines[i].startswith('======='):
            base.append(lines[i])
            i += 1
        if i >= n:
            raise SystemExit('error: malformed diff3 block (missing separator marker)')
        i += 1
        while i < n and not lines[i].startswith('>>>>>>>'):
            theirs.append(lines[i])
            i += 1
        if i >= n:
            raise SystemExit('error: malformed diff3 block (missing end marker)')
        i += 1

        # Reject hash mismatches for the same (module, version) across any side.
        hunk_hashes = {}
        for side_line in base + ours + theirs:
            if not side_line:
                continue
            mod, ver, digest = parse_line(side_line)
            prev = hunk_hashes.get((mod, ver))
            if prev is not None and prev != digest:
                raise SystemExit(f'error: conflicting go.sum hashes for {mod} {ver}')
            hunk_hashes[(mod, ver)] = digest

        base_set = {ln for ln in base if ln}
        ours_set = {ln for ln in ours if ln}
        theirs_set = {ln for ln in theirs if ln}
        combined = (
            (base_set & ours_set & theirs_set)
            | (ours_set - base_set)
            | (theirs_set - base_set)
        )
        out.extend(sorted(combined, key=sort_key))
    elif line.startswith(('|||||||', '=======', '>>>>>>>')):
        raise SystemExit(f'error: unexpected conflict marker in go.sum: {line!r}')
    else:
        out.append(line)
        i += 1

seen_hashes = {}
deduped = []
for ln in out:
    if not ln:
        continue
    mod, ver, digest = parse_line(ln)
    key = (mod, ver)
    prev = seen_hashes.get(key)
    if prev is not None:
        if prev != digest:
            raise SystemExit(f'error: conflicting go.sum hashes for {mod} {ver}')
        continue
    seen_hashes[key] = digest
    deduped.append(ln)

with open(out_path, 'w', encoding='utf-8') as f:
    if deduped:
        f.write('\n'.join(deduped) + '\n')
PY

  rm -rf "$tmp_dir"
  return "$status"
}

merge_upstream() {
  local upstream_ref=$1
  local merge_status

  set +e
  GIT_MERGE_AUTOEDIT=no git merge --no-edit "$upstream_ref" >&2
  merge_status=$?
  set -e

  if (( merge_status == 0 )); then
    return
  fi

  if ! only_version_conflicted; then
    git merge --abort >/dev/null 2>&1 || true
    die 'upstream merge has conflicts outside the VERSION file'
  fi

  git show "$upstream_ref:$VERSION_FILE" >"$VERSION_FILE"
  git add "$VERSION_FILE"
  GIT_EDITOR=true git commit --no-edit >&2
}

continue_rebase() {
  local rebase_status
  local conflicted_file
  local conflicts=()

  set +e
  GIT_EDITOR=true git rebase "$PREPARED_MAIN_BRANCH" >&2
  rebase_status=$?
  set -e

  while (( rebase_status != 0 )); do
    if ! git rev-parse --verify --quiet REBASE_HEAD >/dev/null; then
      git rebase --abort >/dev/null 2>&1 || true
      die 'custom branch rebase failed without a resolvable conflict'
    fi

    conflicts=()
    while IFS= read -r conflicted_file; do
      [[ -n $conflicted_file ]] || continue
      conflicts+=("$conflicted_file")
    done < <(git diff --name-only --diff-filter=U)

    if (( ${#conflicts[@]} == 0 )); then
      git rebase --abort >/dev/null 2>&1 || true
      die 'custom branch rebase failed with no conflicted files'
    fi

    for conflicted_file in "${conflicts[@]}"; do
      case "$conflicted_file" in
        "$VERSION_FILE" | "$GO_MOD_FILE" | "$GO_SUM_FILE")
          ;;
        *)
          git rebase --abort >/dev/null 2>&1 || true
          die "custom branch rebase has conflicts outside allowed files: $conflicted_file"
          ;;
      esac
    done

    for conflicted_file in "${conflicts[@]}"; do
      case "$conflicted_file" in
        "$VERSION_FILE")
          git show "$PREPARED_MAIN_BRANCH:$VERSION_FILE" >"$VERSION_FILE"
          git add "$VERSION_FILE"
          ;;
        "$GO_MOD_FILE")
          if ! resolve_go_mod_conflict; then
            git rebase --abort >/dev/null 2>&1 || true
            die "failed to resolve $GO_MOD_FILE conflict automatically"
          fi
          git add "$GO_MOD_FILE"
          ;;
        "$GO_SUM_FILE")
          if ! resolve_go_sum_conflict; then
            git rebase --abort >/dev/null 2>&1 || true
            die "failed to resolve $GO_SUM_FILE conflict automatically"
          fi
          git add "$GO_SUM_FILE"
          ;;
      esac
    done

    set +e
    if git diff --cached --quiet; then
      GIT_EDITOR=true git rebase --skip >&2
    else
      GIT_EDITOR=true git rebase --continue >&2
    fi
    rebase_status=$?
    set -e
  done
}

prepare() {
  local upstream_version=$1
  local candidate_branch=$2
  local origin_main_sha
  local origin_custom_sha
  local prepared_main_sha
  local prepared_custom_sha
  local target_version
  local upstream_ref

  validate_version "$upstream_version"
  [[ $candidate_branch == "$CANDIDATE_PREFIX"* ]] || die "invalid candidate branch: $candidate_branch"
  git check-ref-format --branch "$candidate_branch" >/dev/null || die "invalid candidate branch: $candidate_branch"

  origin_main_sha=$(git rev-parse --verify "origin/$MAIN_BRANCH")
  origin_custom_sha=$(git rev-parse --verify "origin/$CUSTOM_BRANCH")
  upstream_ref=$(upstream_release_ref "$upstream_version")
  git rev-parse --verify --quiet "${upstream_ref}^{commit}" >/dev/null \
    || die "upstream release tag not found: v$upstream_version"

  git switch -C "$PREPARED_MAIN_BRANCH" "$origin_main_sha" >&2
  merge_upstream "$upstream_ref"
  prepared_main_sha=$(git rev-parse HEAD)

  git switch -C "$PREPARED_CUSTOM_BRANCH" "$origin_custom_sha" >&2
  continue_rebase

  target_version="${upstream_version}-${CUSTOM_SUFFIX}"
  printf '%s\n' "$target_version" >"$VERSION_FILE"
  git add "$VERSION_FILE"
  if ! git diff --cached --quiet; then
    git commit -m "chore: sync VERSION to $target_version" >&2
  fi
  prepared_custom_sha=$(git rev-parse HEAD)

  printf 'origin_main_sha=%s\n' "$origin_main_sha"
  printf 'origin_custom_sha=%s\n' "$origin_custom_sha"
  printf 'prepared_main_sha=%s\n' "$prepared_main_sha"
  printf 'prepared_custom_sha=%s\n' "$prepared_custom_sha"
  printf 'candidate_branch=%s\n' "$candidate_branch"
  printf 'target_version=%s\n' "$target_version"
  printf 'target_tag=v%s\n' "$target_version"
}

validate_sha() {
  [[ ${1:-} =~ ^[0-9a-f]{40,64}$ ]] || die "invalid Git SHA: ${1:-<empty>}"
}

remote_head_sha() {
  local branch=$1

  git ls-remote --heads origin "refs/heads/$branch" | awk 'NR == 1 { print $1 }'
}

remote_tag_exists() {
  local tag=$1

  [[ -n $(git ls-remote --tags origin "refs/tags/$tag") ]]
}

publish() {
  local expected_main=$1
  local expected_custom=$2
  local prepared_main=$3
  local prepared_custom=$4
  local candidate_branch=$5
  local target_tag=$6
  local tag_message_file=$7
  local actual_main
  local actual_custom
  local actual_candidate

  validate_sha "$expected_main"
  validate_sha "$expected_custom"
  validate_sha "$prepared_main"
  validate_sha "$prepared_custom"
  [[ $candidate_branch == "$CANDIDATE_PREFIX"* ]] || die "invalid candidate branch: $candidate_branch"
  git check-ref-format --branch "$candidate_branch" >/dev/null || die "invalid candidate branch: $candidate_branch"
  [[ $target_tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+-custom1$ ]] || die "invalid target tag: $target_tag"
  [[ -f $tag_message_file ]] || die "tag message file does not exist: $tag_message_file"
  git cat-file -e "$prepared_main^{commit}"
  git cat-file -e "$prepared_custom^{commit}"
  git merge-base --is-ancestor "$expected_main" "$prepared_main" \
    || die 'prepared main is not a fast-forward of the recorded main'

  actual_main=$(remote_head_sha "$MAIN_BRANCH")
  actual_custom=$(remote_head_sha "$CUSTOM_BRANCH")
  actual_candidate=$(remote_head_sha "$candidate_branch")

  [[ $actual_main == "$expected_main" ]] || die 'origin main changed after candidate preparation'
  [[ $actual_custom == "$expected_custom" ]] || die 'origin custom branch changed after candidate preparation'
  [[ $actual_candidate == "$prepared_custom" ]] || die 'candidate ref does not match the tested custom SHA'
  ! remote_tag_exists "$target_tag" || die "target tag already exists: $target_tag"
  ! git show-ref --verify --quiet "refs/tags/$target_tag" || die "local target tag already exists: $target_tag"

  git tag --cleanup=verbatim -a "$target_tag" "$prepared_custom" -F "$tag_message_file"
  git push --atomic \
    --force-with-lease="refs/heads/${MAIN_BRANCH}:${expected_main}" \
    --force-with-lease="refs/heads/${CUSTOM_BRANCH}:${expected_custom}" \
    origin \
    "${prepared_main}:refs/heads/${MAIN_BRANCH}" \
    "${prepared_custom}:refs/heads/${CUSTOM_BRANCH}" \
    "refs/tags/${target_tag}:refs/tags/${target_tag}" >&2
}

cleanup_candidates() {
  local ref
  local branch
  local status=0

  while read -r _ ref; do
    [[ -n ${ref:-} ]] || continue
    branch=${ref#refs/heads/}
    git push origin --delete "$branch" >&2 || status=1
  done < <(git ls-remote --heads origin "refs/heads/${CANDIDATE_PREFIX}*")

  return "$status"
}

# Succeeds (printing comma-separated job names) only when every non-passing job
# in a completed workflow attempt was cancelled before acquiring a runner (e.g.
# GitHub hosted macOS arm64 capacity timeout) and at least one other job passed.
retryable_ci_failure() {
  python3 -c '
import json
import sys

try:
    payload = json.load(sys.stdin)
except json.JSONDecodeError as exc:
    raise SystemExit(f"error: invalid jobs JSON: {exc}")

if isinstance(payload, dict) and "jobs" in payload:
    jobs = payload["jobs"]
elif isinstance(payload, list):
    jobs = payload
else:
    raise SystemExit("error: expected jobs JSON array or object with jobs key")

if not isinstance(jobs, list) or not jobs:
    raise SystemExit(1)

succeeded = 0
unacquired = []
for job in jobs:
    if not isinstance(job, dict):
        raise SystemExit(1)
    if job.get("status") != "completed":
        raise SystemExit(1)
    conclusion = job.get("conclusion")
    if conclusion == "success":
        succeeded += 1
        continue
    if conclusion == "skipped":
        continue
    runner_name = (job.get("runner_name") or "").strip()
    steps = job.get("steps")
    steps_empty = steps is None or (isinstance(steps, list) and len(steps) == 0)
    if conclusion == "cancelled" and runner_name == "" and steps_empty:
        name = (job.get("name") or "<unnamed>").strip() or "<unnamed>"
        unacquired.append(name)
        continue
    raise SystemExit(1)

if succeeded == 0 or not unacquired:
    raise SystemExit(1)

print(",".join(unacquired))
'
}

command=${1:-}
shift || true

case "$command" in
  latest-release)
    [[ $# == 0 ]] || die 'latest-release takes no arguments'
    latest_release
    ;;
  release-version)
    [[ $# == 1 ]] || die 'usage: release-version UPSTREAM_RELEASE_TAG'
    release_version "$@"
    ;;
  classify)
    [[ $# == 4 ]] || die 'usage: classify UPSTREAM LATEST TAG_EXISTS RELEASE_EXISTS'
    classify "$@"
    ;;
  render-custom-notes)
    [[ $# == 3 ]] || die 'usage: render-custom-notes UPSTREAM_REPOSITORY UPSTREAM_VERSION NOTES_FILE'
    render_custom_notes "$@"
    ;;
  validate-release-notes)
    [[ $# == 3 ]] || die 'usage: validate-release-notes TARGET_TAG UPSTREAM_REPOSITORY UPSTREAM_VERSION'
    validate_release_notes "$@"
    ;;
  prepare)
    [[ $# == 2 ]] || die 'usage: prepare UPSTREAM_VERSION CANDIDATE_BRANCH'
    prepare "$@"
    ;;
  publish)
    [[ $# == 7 ]] || die 'usage: publish EXPECTED_MAIN EXPECTED_CUSTOM PREPARED_MAIN PREPARED_CUSTOM CANDIDATE_BRANCH TARGET_TAG TAG_MESSAGE_FILE'
    publish "$@"
    ;;
  cleanup-candidates)
    [[ $# == 0 ]] || die 'cleanup-candidates takes no arguments'
    cleanup_candidates
    ;;
  retryable-ci-failure)
    [[ $# == 0 ]] || die 'retryable-ci-failure takes no arguments'
    retryable_ci_failure
    ;;
  *)
    die "unknown command: ${command:-<empty>}"
    ;;
esac
