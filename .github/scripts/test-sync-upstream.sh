#!/usr/bin/env bash

set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
SCRIPT="$ROOT/.github/scripts/sync-upstream.sh"
VERSION_FILE=backend/cmd/server/VERSION
TMP_ROOT=$(mktemp -d)
trap 'rm -rf "$TMP_ROOT"' EXIT

assert_eq() {
  local expected=$1
  local actual=$2

  if [[ "$expected" != "$actual" ]]; then
    printf 'expected <%s>, got <%s>\n' "$expected" "$actual" >&2
    return 1
  fi
}

assert_fails() {
  if "$@" >/dev/null 2>&1; then
    printf 'expected command to fail:' >&2
    printf ' %q' "$@" >&2
    printf '\n' >&2
    return 1
  fi
}

configure_git() {
  local repo=$1

  git -C "$repo" config user.name 'Sync Test'
  git -C "$repo" config user.email 'sync-test@example.com'
}

write_version() {
  local repo=$1
  local version=$2

  mkdir -p "$repo/backend/cmd/server"
  printf '%s\n' "$version" >"$repo/backend/cmd/server/VERSION"
}

commit_all() {
  local repo=$1
  local message=$2

  git -C "$repo" add .
  git -C "$repo" commit -q -m "$message"
}

create_fixture() {
  local name=$1
  local mode=$2
  local fixture="$TMP_ROOT/$name"
  local seed="$fixture/seed"
  local base_sha

  rm -rf "$fixture"
  mkdir -p "$fixture"
  git init -q --bare "$fixture/origin.git"
  git init -q --bare "$fixture/upstream.git"
  git init -q -b main "$seed"
  configure_git "$seed"

  write_version "$seed" 0.1.160
  mkdir -p "$seed/backend"
  printf 'base\n' >"$seed/backend/source.txt"
  commit_all "$seed" 'base release'
  base_sha=$(git -C "$seed" rev-parse HEAD)

  git -C "$seed" remote add origin "$fixture/origin.git"
  git -C "$seed" remote add upstream "$fixture/upstream.git"
  git -C "$seed" push -q origin main
  git -C "$seed" push -q upstream main

  case "$mode" in
    normal | rebase-version)
      git -C "$seed" switch -q -c custom-main "$base_sha"
      printf 'custom patch\n' >"$seed/backend/custom.txt"
      commit_all "$seed" 'custom patch'
      if [[ $mode == rebase-version ]]; then
        write_version "$seed" 0.1.160-custom1
        commit_all "$seed" 'old custom version'
      fi
      git -C "$seed" push -q origin custom-main

      git -C "$seed" switch -q -C upstream-main "$base_sha"
      write_version "$seed" 0.1.163
      printf 'upstream change\n' >"$seed/backend/upstream.txt"
      commit_all "$seed" 'upstream 0.1.163'
      git -C "$seed" push -q upstream HEAD:main
      ;;
    merge-version)
      git -C "$seed" switch -q -C origin-main "$base_sha"
      write_version "$seed" 0.1.160-custom1
      commit_all "$seed" 'origin custom version'
      git -C "$seed" push -q origin HEAD:main

      git -C "$seed" switch -q -c custom-main
      printf 'custom patch\n' >"$seed/backend/custom.txt"
      commit_all "$seed" 'custom patch'
      git -C "$seed" push -q origin custom-main

      git -C "$seed" switch -q -C upstream-main "$base_sha"
      write_version "$seed" 0.1.163
      printf 'upstream change\n' >"$seed/backend/upstream.txt"
      commit_all "$seed" 'upstream 0.1.163'
      git -C "$seed" push -q upstream HEAD:main
      ;;
    source-conflict)
      git -C "$seed" switch -q -C origin-main "$base_sha"
      printf 'origin change\n' >"$seed/backend/source.txt"
      commit_all "$seed" 'origin source change'
      git -C "$seed" push -q origin HEAD:main

      git -C "$seed" switch -q -c custom-main
      printf 'custom patch\n' >"$seed/backend/custom.txt"
      commit_all "$seed" 'custom patch'
      git -C "$seed" push -q origin custom-main

      git -C "$seed" switch -q -C upstream-main "$base_sha"
      printf 'upstream change\n' >"$seed/backend/source.txt"
      write_version "$seed" 0.1.163
      commit_all "$seed" 'upstream source change'
      git -C "$seed" push -q upstream HEAD:main
      ;;
    rebase-go-sum)
      cat >"$seed/backend/go.sum" <<'EOF'
github.com/example/pkg v1.1.7/go.mod h1:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa=
github.com/example/pkg v1.1.11/go.mod h1:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb=
github.com/gorilla/websocket v1.5.3 h1:saDtZ6Pbx/0u+bgYQ3q96pZgCzfhKXGPqt7kZ72aNNg=
github.com/gorilla/websocket v1.5.3/go.mod h1:YR8l580nyteQvAITg2hZ9XVh4b55+EU/adAjf1fMHhE=
github.com/grpc-ecosystem/grpc-gateway/v2 v2.27.3 h1:NmZ1PKzSTQbuGHw9DGPFomqkkLWMC+vZCkfs+FHv1Vg=
github.com/grpc-ecosystem/grpc-gateway/v2 v2.27.3/go.mod h1:zQrxl1YP88HQlA6i9c63DSVPFklWpGX4OWAc9bFuaH4=
github.com/hashicorp/go-hclog v1.6.3 h1:Qr2kF+eVWjTiYmU7Y31tYlP1h0q/X3Nl3tPGdaB11/k=
EOF
      commit_all "$seed" 'base go.sum'
      base_sha=$(git -C "$seed" rev-parse HEAD)
      git -C "$seed" push -q origin main
      git -C "$seed" push -q upstream main

      git -C "$seed" switch -q -c custom-main "$base_sha"
      cat >"$seed/backend/go.sum" <<'EOF'
github.com/example/pkg v1.1.7/go.mod h1:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa=
github.com/example/pkg v1.1.11/go.mod h1:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb=
github.com/gorilla/websocket v1.5.3 h1:saDtZ6Pbx/0u+bgYQ3q96pZgCzfhKXGPqt7kZ72aNNg=
github.com/gorilla/websocket v1.5.3/go.mod h1:YR8l580nyteQvAITg2hZ9XVh4b55+EU/adAjf1fMHhE=
github.com/grpc-ecosystem/grpc-gateway/v2 v2.29.0 h1:5VipnvEpbqr2gA2VbM+nYVbkIF28c5ZQfqCBQ5g2xfk=
github.com/grpc-ecosystem/grpc-gateway/v2 v2.29.0/go.mod h1:Hyl3n6Twe1hvtd9XUXDec4pTvgMSEixRuQKPTMH2bNs=
github.com/hashicorp/go-hclog v1.6.3 h1:Qr2kF+eVWjTiYmU7Y31tYlP1h0q/X3Nl3tPGdaB11/k=
EOF
      commit_all "$seed" 'custom otlp deps'
      cat >"$seed/backend/go.sum" <<'EOF'
github.com/example/pkg v1.1.7/go.mod h1:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa=
github.com/example/pkg v1.1.11/go.mod h1:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb=
github.com/gorilla/websocket v1.5.3 h1:saDtZ6Pbx/0u+bgYQ3q96pZgCzfhKXGPqt7kZ72aNNg=
github.com/gorilla/websocket v1.5.3/go.mod h1:YR8l580nyteQvAITg2hZ9XVh4b55+EU/adAjf1fMHhE=
github.com/grpc-ecosystem/grpc-gateway/v2 v2.30.0 h1:ccccccccccccccccccccccccccccccccccccccccccc=
github.com/grpc-ecosystem/grpc-gateway/v2 v2.30.0/go.mod h1:ddddddddddddddddddddddddddddddddddddddddddd=
github.com/hashicorp/go-hclog v1.6.3 h1:Qr2kF+eVWjTiYmU7Y31tYlP1h0q/X3Nl3tPGdaB11/k=
EOF
      commit_all "$seed" 'custom bump otlp deps'
      git -C "$seed" push -q origin custom-main

      git -C "$seed" switch -q -C upstream-main "$base_sha"
      write_version "$seed" 0.1.163
      cat >"$seed/backend/go.sum" <<'EOF'
github.com/example/pkg v1.1.7/go.mod h1:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa=
github.com/example/pkg v1.1.11/go.mod h1:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb=
github.com/gorilla/websocket v1.5.3 h1:saDtZ6Pbx/0u+bgYQ3q96pZgCzfhKXGPqt7kZ72aNNg=
github.com/gorilla/websocket v1.5.3/go.mod h1:YR8l580nyteQvAITg2hZ9XVh4b55+EU/adAjf1fMHhE=
github.com/gorilla/websocket v1.5.4-0.20240701034025-d67f41855da4 h1:PYKzliEgITjLJoJqbV90S0YRaG8LNAsICH6fp6MApC0=
github.com/gorilla/websocket v1.5.4-0.20240701034025-d67f41855da4/go.mod h1:r4w70xmWCQKmi1ONH4KIaBptdivuRPyosB9RmPlGEwA=
github.com/grpc-ecosystem/grpc-gateway/v2 v2.27.3 h1:NmZ1PKzSTQbuGHw9DGPFomqkkLWMC+vZCkfs+FHv1Vg=
github.com/grpc-ecosystem/grpc-gateway/v2 v2.27.3/go.mod h1:zQrxl1YP88HQlA6i9c63DSVPFklWpGX4OWAc9bFuaH4=
github.com/hashicorp/go-hclog v1.6.3 h1:Qr2kF+eVWjTiYmU7Y31tYlP1h0q/X3Nl3tPGdaB11/k=
EOF
      commit_all "$seed" 'upstream 0.1.163'
      git -C "$seed" push -q upstream HEAD:main
      ;;
    rebase-go-sum-hash-mismatch)
      cat >"$seed/backend/go.sum" <<'EOF'
github.com/gorilla/websocket v1.5.3 h1:saDtZ6Pbx/0u+bgYQ3q96pZgCzfhKXGPqt7kZ72aNNg=
EOF
      commit_all "$seed" 'base go.sum'
      base_sha=$(git -C "$seed" rev-parse HEAD)
      git -C "$seed" push -q origin main
      git -C "$seed" push -q upstream main

      git -C "$seed" switch -q -c custom-main "$base_sha"
      cat >"$seed/backend/go.sum" <<'EOF'
github.com/gorilla/websocket v1.5.3 h1:saDtZ6Pbx/0u+bgYQ3q96pZgCzfhKXGPqt7kZ72aNNg=
github.com/gorilla/websocket v1.5.4 h1:customhash111111111111111111111111111111111=
EOF
      commit_all "$seed" 'custom websocket hash'
      git -C "$seed" push -q origin custom-main

      git -C "$seed" switch -q -C upstream-main "$base_sha"
      write_version "$seed" 0.1.163
      cat >"$seed/backend/go.sum" <<'EOF'
github.com/gorilla/websocket v1.5.3 h1:saDtZ6Pbx/0u+bgYQ3q96pZgCzfhKXGPqt7kZ72aNNg=
github.com/gorilla/websocket v1.5.4 h1:upstreamhash2222222222222222222222222222222=
EOF
      commit_all "$seed" 'upstream websocket hash'
      git -C "$seed" push -q upstream HEAD:main
      ;;
    rebase-go-mod)
      cat >"$seed/backend/go.mod" <<'EOF'
module github.com/Wei-Shaw/sub2api

go 1.27.4

require (
	github.com/zeromicro/go-zero v1.9.4
	go.uber.org/zap v1.24.0
	golang.org/x/crypto v0.58.0
	google.golang.org/grpc v1.83.2
	google.golang.org/protobuf v1.36.11
)

require (
	github.com/cpuguy83/dockercfg v0.3.2 // indirect
	github.com/davecgh/go-spew v1.1.2-0.20180830191138-d8f796af33cc // indirect
	go.opentelemetry.io/otel v1.44.0 // indirect
	golang.org/x/tools v0.51.0 // indirect
	google.golang.org/genproto/googleapis/rpc v0.0.0-20260526163538-3dc84a4a5aaa // indirect
)
EOF
      commit_all "$seed" 'base go.mod'
      base_sha=$(git -C "$seed" rev-parse HEAD)
      git -C "$seed" push -q origin main
      git -C "$seed" push -q upstream main

      git -C "$seed" switch -q -c custom-main "$base_sha"
      cat >"$seed/backend/go.mod" <<'EOF'
module github.com/Wei-Shaw/sub2api

go 1.27.4

require (
	github.com/zeromicro/go-zero v1.9.4
	go.opentelemetry.io/otel v1.44.0
	go.uber.org/zap v1.28.0
	golang.org/x/crypto v0.58.0
	google.golang.org/grpc v1.83.2
	google.golang.org/protobuf v1.36.11
)

require (
	github.com/cpuguy83/dockercfg v0.3.2 // indirect
	github.com/davecgh/go-spew v1.1.2-0.20180830191138-d8f796af33cc // indirect
	golang.org/x/tools v0.51.0 // indirect
	google.golang.org/genproto/googleapis/api v0.0.0-20260526163538-3dc84a4a5aaa // indirect
	google.golang.org/genproto/googleapis/rpc v0.0.0-20260526163538-3dc84a4a5aaa // indirect
)
EOF
      commit_all "$seed" 'custom otlp go.mod'
      cat >"$seed/backend/go.mod" <<'EOF'
module github.com/Wei-Shaw/sub2api

go 1.27.4

require (
	github.com/zeromicro/go-zero v1.9.4
	go.opentelemetry.io/otel v1.47.0
	go.uber.org/zap v1.28.0
	golang.org/x/crypto v0.58.0
	google.golang.org/grpc v1.83.2
	google.golang.org/protobuf v1.36.12
)

require (
	github.com/cpuguy83/dockercfg v0.3.2 // indirect
	golang.org/x/tools v0.51.0 // indirect
	google.golang.org/genproto/googleapis/api v0.0.0-20260928230214-8a89bd6388cc // indirect
	google.golang.org/genproto/googleapis/rpc v0.0.0-20260928230214-8a89bd6388cc // indirect
)
EOF
      commit_all "$seed" 'custom bump otlp go.mod'
      git -C "$seed" push -q origin custom-main

      git -C "$seed" switch -q -C upstream-main "$base_sha"
      write_version "$seed" 0.1.163
      cat >"$seed/backend/go.mod" <<'EOF'
module github.com/Wei-Shaw/sub2api

go 1.27.5

require (
	github.com/zeromicro/go-zero v1.9.4
	go.uber.org/zap v1.24.0
	golang.org/x/crypto v0.60.0
	google.golang.org/grpc v1.84.0
	google.golang.org/protobuf v1.36.12
)

require (
	github.com/cpuguy83/dockercfg v0.4.0 // indirect
	github.com/davecgh/go-spew v1.1.2-0.20180830191138-d8f796af33cc // indirect
	go.opentelemetry.io/otel v1.44.0 // indirect
	golang.org/x/tools v0.52.0 // indirect
	google.golang.org/genproto/googleapis/rpc v0.0.0-20260526163538-3dc84a4a5aaa // indirect
)
EOF
      commit_all "$seed" 'upstream 0.1.163 go.mod'
      git -C "$seed" push -q upstream HEAD:main
      ;;
    rebase-go-mod-version-conflict)
      cat >"$seed/backend/go.mod" <<'EOF'
module github.com/Wei-Shaw/sub2api

go 1.27.4

require (
	go.uber.org/zap v1.24.0
	golang.org/x/crypto v0.58.0
)
EOF
      commit_all "$seed" 'base go.mod'
      base_sha=$(git -C "$seed" rev-parse HEAD)
      git -C "$seed" push -q origin main
      git -C "$seed" push -q upstream main

      git -C "$seed" switch -q -c custom-main "$base_sha"
      cat >"$seed/backend/go.mod" <<'EOF'
module github.com/Wei-Shaw/sub2api

go 1.27.4

require (
	go.uber.org/zap v1.28.0
	golang.org/x/crypto v0.58.0
)
EOF
      commit_all "$seed" 'custom zap bump'
      git -C "$seed" push -q origin custom-main

      git -C "$seed" switch -q -C upstream-main "$base_sha"
      write_version "$seed" 0.1.163
      cat >"$seed/backend/go.mod" <<'EOF'
module github.com/Wei-Shaw/sub2api

go 1.27.4

require (
	go.uber.org/zap v1.27.0
	golang.org/x/crypto v0.60.0
)
EOF
      commit_all "$seed" 'upstream zap bump'
      git -C "$seed" push -q upstream HEAD:main
      ;;
    rebase-go-mod-modify-delete)
      cat >"$seed/backend/go.mod" <<'EOF'
module github.com/Wei-Shaw/sub2api

go 1.27.4

require (
	go.uber.org/zap v1.24.0
)

require (
	go.opentelemetry.io/otel v1.44.0 // indirect
)
EOF
      commit_all "$seed" 'base go.mod'
      base_sha=$(git -C "$seed" rev-parse HEAD)
      git -C "$seed" push -q origin main
      git -C "$seed" push -q upstream main

      git -C "$seed" switch -q -c custom-main "$base_sha"
      cat >"$seed/backend/go.mod" <<'EOF'
module github.com/Wei-Shaw/sub2api

go 1.27.4

require (
	go.opentelemetry.io/otel v1.44.0
	go.uber.org/zap v1.24.0
)

require (
)
EOF
      commit_all "$seed" 'custom promote otel'
      git -C "$seed" push -q origin custom-main

      git -C "$seed" switch -q -C upstream-main "$base_sha"
      write_version "$seed" 0.1.163
      cat >"$seed/backend/go.mod" <<'EOF'
module github.com/Wei-Shaw/sub2api

go 1.27.4

require (
	go.uber.org/zap v1.24.0
)

require (
	go.opentelemetry.io/otel v1.46.0 // indirect
)
EOF
      commit_all "$seed" 'upstream bump indirect otel'
      git -C "$seed" push -q upstream HEAD:main
      ;;
    rebase-go-mod-outside-require)
      cat >"$seed/backend/go.mod" <<'EOF'
module github.com/Wei-Shaw/sub2api

go 1.27.4

require (
	go.uber.org/zap v1.24.0
)
EOF
      commit_all "$seed" 'base go.mod'
      base_sha=$(git -C "$seed" rev-parse HEAD)
      git -C "$seed" push -q origin main
      git -C "$seed" push -q upstream main

      git -C "$seed" switch -q -c custom-main "$base_sha"
      cat >"$seed/backend/go.mod" <<'EOF'
module github.com/Wei-Shaw/sub2api

go 1.27.6

require (
	go.uber.org/zap v1.24.0
)
EOF
      commit_all "$seed" 'custom go version'
      git -C "$seed" push -q origin custom-main

      git -C "$seed" switch -q -C upstream-main "$base_sha"
      write_version "$seed" 0.1.163
      cat >"$seed/backend/go.mod" <<'EOF'
module github.com/Wei-Shaw/sub2api

go 1.27.5

require (
	go.uber.org/zap v1.24.0
)
EOF
      commit_all "$seed" 'upstream go version'
      git -C "$seed" push -q upstream HEAD:main
      ;;
    rebase-go-mod-duplicate-module)
      cat >"$seed/backend/go.mod" <<'EOF'
module github.com/Wei-Shaw/sub2api

go 1.27.4

require (
	go.uber.org/zap v1.24.0
)

require (
	golang.org/x/tools v0.51.0 // indirect
)
EOF
      commit_all "$seed" 'base go.mod'
      base_sha=$(git -C "$seed" rev-parse HEAD)
      git -C "$seed" push -q origin main
      git -C "$seed" push -q upstream main

      git -C "$seed" switch -q -c custom-main "$base_sha"
      cat >"$seed/backend/go.mod" <<'EOF'
module github.com/Wei-Shaw/sub2api

go 1.27.4

require (
	go.uber.org/zap v1.24.0
)

require (
	golang.org/x/tools v0.51.0 // indirect
	google.golang.org/genproto/googleapis/api v0.0.0-20260526163538-3dc84a4a5aaa // indirect
)
EOF
      commit_all "$seed" 'custom add indirect genproto api'
      git -C "$seed" push -q origin custom-main

      git -C "$seed" switch -q -C upstream-main "$base_sha"
      write_version "$seed" 0.1.163
      cat >"$seed/backend/go.mod" <<'EOF'
module github.com/Wei-Shaw/sub2api

go 1.27.4

require (
	go.uber.org/zap v1.24.0
	google.golang.org/genproto/googleapis/api v0.0.0-20260526163538-3dc84a4a5aaa
)

require (
	golang.org/x/tools v0.52.0 // indirect
)
EOF
      commit_all "$seed" 'upstream add direct genproto api and bump tools'
      git -C "$seed" push -q upstream HEAD:main
      ;;
    *)
      printf 'unknown fixture mode: %s\n' "$mode" >&2
      return 1
      ;;
  esac

  # Upstream publishes 0.1.163 as an annotated release tag, then keeps
  # committing to main. The sync must take the tag, never the newer main.
  git -C "$seed" tag -a v0.1.163 -m 'upstream release 0.1.163'
  git -C "$seed" push -q upstream refs/tags/v0.1.163
  printf 'unreleased change\n' >"$seed/backend/unreleased.txt"
  commit_all "$seed" 'upstream unreleased'
  git -C "$seed" push -q upstream HEAD:main

  git --git-dir="$fixture/origin.git" symbolic-ref HEAD refs/heads/main
  git --git-dir="$fixture/upstream.git" symbolic-ref HEAD refs/heads/main
  git clone -q "$fixture/origin.git" "$fixture/runner"
  configure_git "$fixture/runner"
  git -C "$fixture/runner" remote add upstream "$fixture/upstream.git"
  git -C "$fixture/runner" fetch -q origin \
    '+refs/heads/main:refs/remotes/origin/main' \
    '+refs/heads/custom-main:refs/remotes/origin/custom-main'
  # Fetch upstream main as well, so tests prove prepare ignores it even when present.
  git -C "$fixture/runner" fetch -q upstream \
    '+refs/heads/main:refs/remotes/upstream/main' \
    '+refs/tags/*:refs/tags/*'

  FIXTURE_RUNNER="$fixture/runner"
}

value_for() {
  local key=$1
  local file=$2

  sed -n "s/^${key}=//p" "$file" | tail -1
}

run_prepare() {
  local repo=$1
  shift

  (cd "$repo" && "$SCRIPT" prepare "$@")
}

run_publish() {
  local repo=$1
  shift

  (cd "$repo" && "$SCRIPT" publish "$@")
}

setup_publication_fixture() {
  local name=$1
  local mode=${2:-normal}
  local output="$TMP_ROOT/$name-prepare-output"

  create_fixture "$name" "$mode"
  run_prepare "$FIXTURE_RUNNER" 0.1.163 automation/upstream-sync-test >"$output"

  PUBLICATION_FIXTURE=$(dirname "$FIXTURE_RUNNER")
  PUBLICATION_ORIGIN_MAIN=$(value_for origin_main_sha "$output")
  PUBLICATION_ORIGIN_CUSTOM=$(value_for origin_custom_sha "$output")
  PUBLICATION_PREPARED_MAIN=$(value_for prepared_main_sha "$output")
  PUBLICATION_PREPARED_CUSTOM=$(value_for prepared_custom_sha "$output")
  PUBLICATION_CANDIDATE=$(value_for candidate_branch "$output")
  PUBLICATION_TAG=$(value_for target_tag "$output")
  PUBLICATION_MESSAGE="$PUBLICATION_FIXTURE/tag-message.md"
  printf 'Automated test release\n' >"$PUBLICATION_MESSAGE"

  git -C "$FIXTURE_RUNNER" push -q origin \
    "$PUBLICATION_PREPARED_CUSTOM:refs/heads/$PUBLICATION_CANDIDATE"
}

publish_fixture() {
  run_publish "$FIXTURE_RUNNER" \
    "$PUBLICATION_ORIGIN_MAIN" \
    "$PUBLICATION_ORIGIN_CUSTOM" \
    "$PUBLICATION_PREPARED_MAIN" \
    "$PUBLICATION_PREPARED_CUSTOM" \
    "$PUBLICATION_CANDIDATE" \
    "$PUBLICATION_TAG" \
    "$PUBLICATION_MESSAGE"
}

bare_ref() {
  local fixture=$1
  local ref=$2

  git --git-dir="$fixture/origin.git" rev-parse --verify "$ref"
}

assert_missing_bare_ref() {
  local fixture=$1
  local ref=$2

  if git --git-dir="$fixture/origin.git" rev-parse --verify --quiet "$ref" >/dev/null; then
    printf 'expected remote ref to be absent: %s\n' "$ref" >&2
    return 1
  fi
}

test_retryable_ci_failure() {
  local retryable

  # Unacquired hosted runner cancellation alongside passing jobs is retryable.
  retryable=$("$SCRIPT" retryable-ci-failure <<'JSON'
[
  {"name": "test", "status": "completed", "conclusion": "success", "runner_name": "GitHub Actions 1", "steps": [{"name": "Run"}]},
  {"name": "golangci-lint", "status": "completed", "conclusion": "success", "runner_name": "GitHub Actions 2", "steps": [{"name": "Run"}]},
  {"name": "shell", "status": "completed", "conclusion": "cancelled", "runner_name": "", "steps": []}
]
JSON
  )
  assert_eq "shell" "$retryable"

  # Object wrapper with {"jobs": [...]} and skipped jobs are accepted too.
  retryable=$("$SCRIPT" retryable-ci-failure <<'JSON'
{
  "jobs": [
    {"name": "test", "status": "completed", "conclusion": "success", "runner_name": "GitHub Actions 1", "steps": [{"name": "Run"}]},
    {"name": "optional", "status": "completed", "conclusion": "skipped", "runner_name": "", "steps": []},
    {"name": "shell", "status": "completed", "conclusion": "cancelled", "runner_name": null, "steps": []}
  ]
}
JSON
  )
  assert_eq "shell" "$retryable"

  # Any real failure must NOT be retried even if another job was unacquired.
  assert_fails bash -c '"$1" retryable-ci-failure <<'\''JSON'\''
[
  {"name": "test", "status": "completed", "conclusion": "failure", "runner_name": "GitHub Actions 1", "steps": [{"name": "Run"}]},
  {"name": "shell", "status": "completed", "conclusion": "cancelled", "runner_name": "", "steps": []}
]
JSON' _ "$SCRIPT"

  # Cancelled job that already acquired a runner or ran steps must NOT be retried.
  assert_fails bash -c '"$1" retryable-ci-failure <<'\''JSON'\''
[
  {"name": "test", "status": "completed", "conclusion": "success", "runner_name": "GitHub Actions 1", "steps": [{"name": "Run"}]},
  {"name": "shell", "status": "completed", "conclusion": "cancelled", "runner_name": "GitHub Actions 2", "steps": [{"name": "Set up job"}]}
]
JSON' _ "$SCRIPT"

  # Whole run cancelled before any job passed must NOT be retried.
  assert_fails bash -c '"$1" retryable-ci-failure <<'\''JSON'\''
[
  {"name": "test", "status": "completed", "conclusion": "cancelled", "runner_name": "", "steps": []},
  {"name": "shell", "status": "completed", "conclusion": "cancelled", "runner_name": "", "steps": []}
]
JSON' _ "$SCRIPT"

  # In-progress jobs or all-passing runs are not retryable failures.
  assert_fails bash -c '"$1" retryable-ci-failure <<'\''JSON'\''
[
  {"name": "test", "status": "completed", "conclusion": "success", "runner_name": "GitHub Actions 1", "steps": [{"name": "Run"}]},
  {"name": "shell", "status": "in_progress", "conclusion": null, "runner_name": "", "steps": []}
]
JSON' _ "$SCRIPT"

  assert_fails bash -c '"$1" retryable-ci-failure <<'\''JSON'\''
[
  {"name": "test", "status": "completed", "conclusion": "success", "runner_name": "GitHub Actions 1", "steps": [{"name": "Run"}]}
]
JSON' _ "$SCRIPT"
}

test_version_state() {
  local latest

  latest=$(printf '%s\n' \
    v0.1.160-custom1 \
    unrelated \
    v0.1.9-custom1 \
    v0.1.163-custom1 | "$SCRIPT" latest-release)

  assert_eq 0.1.163 "$latest"
  assert_eq noop "$("$SCRIPT" classify 0.1.163 0.1.163 true true)"
  assert_eq retry-release "$("$SCRIPT" classify 0.1.163 0.1.160 true false)"
  assert_eq prepare "$("$SCRIPT" classify 0.1.163 0.1.160 false false)"
  assert_eq prepare "$("$SCRIPT" classify 0.1.163 '' false false)"
  assert_fails "$SCRIPT" classify 0.1.159 0.1.160 false false
  assert_fails "$SCRIPT" classify invalid 0.1.160 false false
  assert_fails "$SCRIPT" classify 0.1.163 invalid false false
  assert_fails "$SCRIPT" classify 0.1.163 0.1.160 maybe false

  assert_eq 0.1.163 "$("$SCRIPT" release-version v0.1.163)"
  assert_fails "$SCRIPT" release-version 0.1.163
  assert_fails "$SCRIPT" release-version v0.1.163-beta.1
  assert_fails "$SCRIPT" release-version ''
}

test_normal_preparation() {
  local output
  local main_sha
  local custom_sha

  create_fixture normal normal
  output="$TMP_ROOT/normal-output"
  run_prepare "$FIXTURE_RUNNER" 0.1.163 automation/upstream-sync-test >"$output"

  main_sha=$(value_for prepared_main_sha "$output")
  custom_sha=$(value_for prepared_custom_sha "$output")
  assert_eq 0.1.163 "$(git -C "$FIXTURE_RUNNER" show "$main_sha:$VERSION_FILE")"
  assert_eq 0.1.163-custom1 "$(git -C "$FIXTURE_RUNNER" show "$custom_sha:$VERSION_FILE")"
  assert_eq 'custom patch' "$(git -C "$FIXTURE_RUNNER" show "$custom_sha:backend/custom.txt")"
  assert_eq 'upstream change' "$(git -C "$FIXTURE_RUNNER" show "$custom_sha:backend/upstream.txt")"
  assert_eq v0.1.163-custom1 "$(value_for target_tag "$output")"
  # Commits on upstream main after the release tag must not be shipped.
  assert_fails git -C "$FIXTURE_RUNNER" cat-file -e "$main_sha:backend/unreleased.txt"
  assert_fails git -C "$FIXTURE_RUNNER" cat-file -e "$custom_sha:backend/unreleased.txt"
}

test_missing_release_tag_fails() {
  create_fixture missing-tag normal
  assert_fails run_prepare "$FIXTURE_RUNNER" 0.1.164 automation/upstream-sync-test
  # Nothing was merged when the tag is missing.
  assert_eq "$(git -C "$FIXTURE_RUNNER" rev-parse origin/main)" \
    "$(git -C "$FIXTURE_RUNNER" rev-parse HEAD)"
}

test_merge_version_conflict() {
  local output
  local main_sha

  create_fixture merge-version merge-version
  output="$TMP_ROOT/merge-version-output"
  run_prepare "$FIXTURE_RUNNER" 0.1.163 automation/upstream-sync-test >"$output"

  main_sha=$(value_for prepared_main_sha "$output")
  assert_eq 0.1.163 "$(git -C "$FIXTURE_RUNNER" show "$main_sha:$VERSION_FILE")"
}

test_rebase_version_conflict() {
  local output
  local main_sha
  local custom_sha
  local rebased_subjects

  create_fixture rebase-version rebase-version
  output="$TMP_ROOT/rebase-version-output"
  run_prepare "$FIXTURE_RUNNER" 0.1.163 automation/upstream-sync-test >"$output"

  main_sha=$(value_for prepared_main_sha "$output")
  custom_sha=$(value_for prepared_custom_sha "$output")
  rebased_subjects=$(git -C "$FIXTURE_RUNNER" log --format=%s "$main_sha..$custom_sha")
  assert_eq 0.1.163-custom1 "$(git -C "$FIXTURE_RUNNER" show "$custom_sha:$VERSION_FILE")"
  if [[ $rebased_subjects == *'old custom version'* ]]; then
    printf 'empty VERSION-only commit was not skipped\n' >&2
    return 1
  fi
}

test_source_conflict_fails() {
  create_fixture source-conflict source-conflict
  assert_fails run_prepare "$FIXTURE_RUNNER" 0.1.163 automation/upstream-sync-test
}

test_rebase_go_sum_conflict() {
  local output
  local custom_sha
  local actual_sum
  local expected_sum

  create_fixture rebase-go-sum rebase-go-sum
  output="$TMP_ROOT/rebase-go-sum-output"
  run_prepare "$FIXTURE_RUNNER" 0.1.163 automation/upstream-sync-test >"$output"

  custom_sha=$(value_for prepared_custom_sha "$output")
  actual_sum=$(git -C "$FIXTURE_RUNNER" show "$custom_sha:backend/go.sum")
  expected_sum=$(cat <<'EOF'
github.com/example/pkg v1.1.7/go.mod h1:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa=
github.com/example/pkg v1.1.11/go.mod h1:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb=
github.com/gorilla/websocket v1.5.3 h1:saDtZ6Pbx/0u+bgYQ3q96pZgCzfhKXGPqt7kZ72aNNg=
github.com/gorilla/websocket v1.5.3/go.mod h1:YR8l580nyteQvAITg2hZ9XVh4b55+EU/adAjf1fMHhE=
github.com/gorilla/websocket v1.5.4-0.20240701034025-d67f41855da4 h1:PYKzliEgITjLJoJqbV90S0YRaG8LNAsICH6fp6MApC0=
github.com/gorilla/websocket v1.5.4-0.20240701034025-d67f41855da4/go.mod h1:r4w70xmWCQKmi1ONH4KIaBptdivuRPyosB9RmPlGEwA=
github.com/grpc-ecosystem/grpc-gateway/v2 v2.30.0 h1:ccccccccccccccccccccccccccccccccccccccccccc=
github.com/grpc-ecosystem/grpc-gateway/v2 v2.30.0/go.mod h1:ddddddddddddddddddddddddddddddddddddddddddd=
github.com/hashicorp/go-hclog v1.6.3 h1:Qr2kF+eVWjTiYmU7Y31tYlP1h0q/X3Nl3tPGdaB11/k=
EOF
)
  assert_eq "$expected_sum" "$actual_sum"
}

test_rebase_go_sum_hash_mismatch_fails() {
  create_fixture rebase-go-sum-hash-mismatch rebase-go-sum-hash-mismatch
  assert_fails run_prepare "$FIXTURE_RUNNER" 0.1.163 automation/upstream-sync-test
}

test_rebase_go_mod_conflict() {
  local output
  local custom_sha
  local actual_mod
  local expected_mod

  create_fixture rebase-go-mod rebase-go-mod
  output="$TMP_ROOT/rebase-go-mod-output"
  run_prepare "$FIXTURE_RUNNER" 0.1.163 automation/upstream-sync-test >"$output"

  custom_sha=$(value_for prepared_custom_sha "$output")
  actual_mod=$(git -C "$FIXTURE_RUNNER" show "$custom_sha:backend/go.mod")
  expected_mod=$(cat <<'EOF'
module github.com/Wei-Shaw/sub2api

go 1.27.5

require (
	github.com/zeromicro/go-zero v1.9.4
	go.opentelemetry.io/otel v1.47.0
	go.uber.org/zap v1.28.0
	golang.org/x/crypto v0.60.0
	google.golang.org/grpc v1.84.0
	google.golang.org/protobuf v1.36.12
)

require (
	github.com/cpuguy83/dockercfg v0.4.0 // indirect
	golang.org/x/tools v0.52.0 // indirect
	google.golang.org/genproto/googleapis/api v0.0.0-20260928230214-8a89bd6388cc // indirect
	google.golang.org/genproto/googleapis/rpc v0.0.0-20260928230214-8a89bd6388cc // indirect
)
EOF
)
  assert_eq "$expected_mod" "$actual_mod"
}

test_rebase_go_mod_version_conflict_fails() {
  create_fixture rebase-go-mod-version-conflict rebase-go-mod-version-conflict
  assert_fails run_prepare "$FIXTURE_RUNNER" 0.1.163 automation/upstream-sync-test
}

test_rebase_go_mod_modify_delete_fails() {
  create_fixture rebase-go-mod-modify-delete rebase-go-mod-modify-delete
  assert_fails run_prepare "$FIXTURE_RUNNER" 0.1.163 automation/upstream-sync-test
}

test_rebase_go_mod_outside_require_fails() {
  create_fixture rebase-go-mod-outside-require rebase-go-mod-outside-require
  assert_fails run_prepare "$FIXTURE_RUNNER" 0.1.163 automation/upstream-sync-test
}

test_rebase_go_mod_duplicate_module_fails() {
  create_fixture rebase-go-mod-duplicate-module rebase-go-mod-duplicate-module
  assert_fails run_prepare "$FIXTURE_RUNNER" 0.1.163 automation/upstream-sync-test
}

test_atomic_publication() {
  local tag_target

  setup_publication_fixture publish-success
  publish_fixture

  assert_eq "$PUBLICATION_PREPARED_MAIN" "$(bare_ref "$PUBLICATION_FIXTURE" refs/heads/main)"
  assert_eq "$PUBLICATION_PREPARED_CUSTOM" "$(bare_ref "$PUBLICATION_FIXTURE" refs/heads/custom-main)"
  assert_eq tag "$(git --git-dir="$PUBLICATION_FIXTURE/origin.git" cat-file -t "refs/tags/$PUBLICATION_TAG")"
  tag_target=$(git --git-dir="$PUBLICATION_FIXTURE/origin.git" rev-parse "refs/tags/$PUBLICATION_TAG^{}")
  assert_eq "$PUBLICATION_PREPARED_CUSTOM" "$tag_target"
}

test_tag_release_notes_round_trip() {
  local incomplete_message
  local expected
  local actual

  setup_publication_fixture publish-release-notes
  printf '%s\n' \
    'Sync upstream v0.1.163' \
    '' \
    '基于上游 [v0.1.163](https://github.com/Wei-Shaw/sub2api/releases/tag/v0.1.163) 同步，包含以下自定义功能。' \
    '' \
    '## 自定义功能' \
    '' \
    '- 功能 A' \
    '' \
    '## 上游更新' \
    '' \
    '### 修复' \
    '' \
    '- 上游修复 A' >"$PUBLICATION_MESSAGE"
  publish_fixture

  expected=$'基于上游 [v0.1.163](https://github.com/Wei-Shaw/sub2api/releases/tag/v0.1.163) 同步，包含以下自定义功能。\n\n## 自定义功能\n\n- 功能 A\n\n## 上游更新\n\n### 修复\n\n- 上游修复 A'
  actual=$(git --git-dir="$PUBLICATION_FIXTURE/origin.git" \
    tag -l --format='%(contents:body)' "$PUBLICATION_TAG")

  assert_eq "$expected" "$actual"
  (cd "$FIXTURE_RUNNER" && "$SCRIPT" validate-release-notes \
    "$PUBLICATION_TAG" Wei-Shaw/sub2api 0.1.163)

  incomplete_message="$PUBLICATION_FIXTURE/incomplete-tag-message.md"
  printf '%s\n' \
    'Sync upstream v0.1.164' \
    '' \
    '基于上游 [v0.1.164](https://github.com/Wei-Shaw/sub2api/releases/tag/v0.1.164) 同步，包含以下自定义功能。' \
    >"$incomplete_message"
  git -C "$FIXTURE_RUNNER" tag --cleanup=verbatim -a \
    v0.1.164-custom1 -F "$incomplete_message"
  assert_fails bash -c 'cd "$1" && "$2" validate-release-notes "$3" "$4" "$5"' \
    _ "$FIXTURE_RUNNER" "$SCRIPT" \
    v0.1.164-custom1 Wei-Shaw/sub2api 0.1.164
}

test_main_lease_rejects_publication() {
  local concurrent="$TMP_ROOT/concurrent-main"
  local concurrent_sha

  setup_publication_fixture publish-main-race
  git clone -q --branch main "$PUBLICATION_FIXTURE/origin.git" "$concurrent"
  configure_git "$concurrent"
  printf 'concurrent update\n' >"$concurrent/concurrent.txt"
  commit_all "$concurrent" 'concurrent main update'
  git -C "$concurrent" push -q origin main
  concurrent_sha=$(git -C "$concurrent" rev-parse HEAD)

  assert_fails publish_fixture
  assert_eq "$concurrent_sha" "$(bare_ref "$PUBLICATION_FIXTURE" refs/heads/main)"
  assert_eq "$PUBLICATION_ORIGIN_CUSTOM" "$(bare_ref "$PUBLICATION_FIXTURE" refs/heads/custom-main)"
  assert_missing_bare_ref "$PUBLICATION_FIXTURE" "refs/tags/$PUBLICATION_TAG"
}

test_main_race_rejects_publication_at_push() {
  local wrapper_dir="$TMP_ROOT/git-wrapper"
  local real_git
  local rewound_main

  setup_publication_fixture publish-main-push-race merge-version
  real_git=$(command -v git)
  rewound_main=$(git -C "$FIXTURE_RUNNER" rev-parse "${PUBLICATION_ORIGIN_MAIN}^")
  mkdir -p "$wrapper_dir"
  cat >"$wrapper_dir/git" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ " $* " == *' --atomic '* ]]; then
  "$REAL_GIT" --git-dir="$RACE_ORIGIN" update-ref refs/heads/main "$RACE_MAIN_SHA"
fi
exec "$REAL_GIT" "$@"
EOF
  chmod +x "$wrapper_dir/git"

  export REAL_GIT="$real_git"
  export RACE_ORIGIN="$PUBLICATION_FIXTURE/origin.git"
  export RACE_MAIN_SHA="$rewound_main"
  assert_fails env PATH="$wrapper_dir:$PATH" bash -c \
    'cd "$1" && shift && "$@"' _ "$FIXTURE_RUNNER" \
    "$SCRIPT" publish \
    "$PUBLICATION_ORIGIN_MAIN" \
    "$PUBLICATION_ORIGIN_CUSTOM" \
    "$PUBLICATION_PREPARED_MAIN" \
    "$PUBLICATION_PREPARED_CUSTOM" \
    "$PUBLICATION_CANDIDATE" \
    "$PUBLICATION_TAG" \
    "$PUBLICATION_MESSAGE"
  unset REAL_GIT RACE_ORIGIN RACE_MAIN_SHA

  assert_eq "$rewound_main" "$(bare_ref "$PUBLICATION_FIXTURE" refs/heads/main)"
  assert_eq "$PUBLICATION_ORIGIN_CUSTOM" "$(bare_ref "$PUBLICATION_FIXTURE" refs/heads/custom-main)"
  assert_missing_bare_ref "$PUBLICATION_FIXTURE" "refs/tags/$PUBLICATION_TAG"
}

test_candidate_mismatch_rejects_publication() {
  setup_publication_fixture publish-candidate-race
  git -C "$FIXTURE_RUNNER" push -q --force origin \
    "$PUBLICATION_ORIGIN_CUSTOM:refs/heads/$PUBLICATION_CANDIDATE"

  assert_fails publish_fixture
  assert_eq "$PUBLICATION_ORIGIN_MAIN" "$(bare_ref "$PUBLICATION_FIXTURE" refs/heads/main)"
  assert_eq "$PUBLICATION_ORIGIN_CUSTOM" "$(bare_ref "$PUBLICATION_FIXTURE" refs/heads/custom-main)"
  assert_missing_bare_ref "$PUBLICATION_FIXTURE" "refs/tags/$PUBLICATION_TAG"
}

test_candidate_cleanup_scope() {
  local keep_branch=manual-keep

  setup_publication_fixture cleanup
  git -C "$FIXTURE_RUNNER" push -q origin \
    "$PUBLICATION_PREPARED_CUSTOM:refs/heads/automation/upstream-sync-stale" \
    "$PUBLICATION_PREPARED_CUSTOM:refs/heads/$keep_branch"

  (cd "$FIXTURE_RUNNER" && "$SCRIPT" cleanup-candidates)

  assert_missing_bare_ref "$PUBLICATION_FIXTURE" "refs/heads/$PUBLICATION_CANDIDATE"
  assert_missing_bare_ref "$PUBLICATION_FIXTURE" refs/heads/automation/upstream-sync-stale
  assert_eq "$PUBLICATION_PREPARED_CUSTOM" "$(bare_ref "$PUBLICATION_FIXTURE" "refs/heads/$keep_branch")"
}

test_custom_release_notes() {
  local notes="$TMP_ROOT/custom-release-notes.md"
  local expected
  local actual

  printf '## 自定义功能\n\n- 功能 A\n' >"$notes"
  expected=$'基于上游 [v0.1.163](https://github.com/Wei-Shaw/sub2api/releases/tag/v0.1.163) 同步，包含以下自定义功能。\n\n## 自定义功能\n\n- 功能 A'
  actual=$("$SCRIPT" render-custom-notes Wei-Shaw/sub2api 0.1.163 "$notes")

  assert_eq "$expected" "$actual"
}

test_custom_release_notes_rejects_missing_or_empty_file() {
  local empty="$TMP_ROOT/empty-custom-release-notes.md"

  printf ' \n\t\n' >"$empty"
  assert_fails "$SCRIPT" render-custom-notes \
    Wei-Shaw/sub2api 0.1.163 "$TMP_ROOT/missing-custom-release-notes.md"
  assert_fails "$SCRIPT" render-custom-notes Wei-Shaw/sub2api 0.1.163 "$empty"
}

test_custom_release_notes_source() {
  local notes="$ROOT/.github/custom-release-notes.md"

  [[ -f $notes ]]
  grep -q '[^[:space:]]' "$notes"
  rg -q '^## 自定义功能$' "$notes"
  rg -q '`rate_limit\.openai_403_ignore`' "$notes"
  rg -q '`rate_limit\.openai_403_disable_threshold`' "$notes"
}

test_workflow_entry_points() {
  rg -q '^  workflow_dispatch:' "$ROOT/.github/workflows/backend-ci.yml"
  rg -Fq 'run-name: Release ${{ github.event.inputs.tag || github.ref_name }}' \
    "$ROOT/.github/workflows/release.yml"
  rg -q "od -An -N16 -tx1 /dev/urandom" "$ROOT/.github/workflows/release.yml"
  rg -q 'grep -Fqx "\$delimiter" "\$tag_message_file"' \
    "$ROOT/.github/workflows/release.yml"
  if rg -q 'message<<EOF' "$ROOT/.github/workflows/release.yml"; then
    printf 'Release workflow uses a fixed multiline-output delimiter\n' >&2
    return 1
  fi
  rg -Fq 'TAG_MESSAGE: ${{ steps.tag_message.outputs.message }}' \
    "$ROOT/.github/workflows/release.yml"
  if rg -Fq "TAG_MESSAGE='\${{ steps.tag_message.outputs.message }}'" \
      "$ROOT/.github/workflows/release.yml"; then
    printf 'Release workflow interpolates tag message into shell source\n' >&2
    return 1
  fi
}

test_orchestration_contract() {
  local workflow="$ROOT/.github/workflows/sync-upstream-release.yml"

  [[ -f $workflow ]]
  rg -Fq 'repos/${UPSTREAM_REPOSITORY}/releases/latest' "$workflow"
  rg -Fq '.github/scripts/sync-upstream.sh release-version "$upstream_tag"' "$workflow"
  if rg -Fq 'upstream/${MAIN_BRANCH}' "$workflow"; then
    printf 'workflow still syncs from upstream main instead of the release tag\n' >&2
    return 1
  fi
  rg -q "cron: '17 1 \* \* \*'" "$workflow"
  rg -q '^  workflow_dispatch:' "$workflow"
  rg -q 'cancel-in-progress: false' "$workflow"
  rg -q '^  actions: write' "$workflow"
  rg -q '^  contents: write' "$workflow"
  rg -q 'backend-ci\.yml' "$workflow"
  rg -q 'head_branch.*CANDIDATE_BRANCH' "$workflow"
  rg -Fq 'PUSH_TIME: ${{ steps.push-candidate.outputs.push_time }}' "$workflow"
  if rg -Fq 'gh workflow run backend-ci.yml' "$workflow"; then
    printf 'PAT-backed candidate push must not dispatch duplicate Backend CI\n' >&2
    return 1
  fi
  rg -q 'release\.yml' "$workflow"
  if rg -q -- '-f simple_release=' "$workflow"; then
    printf 'Release retries must inherit the same SIMPLE_RELEASE setting as tag pushes\n' >&2
    return 1
  fi
  rg -Fq 'DECISION: ${{ steps.inspect.outputs.decision }}' "$workflow"
  rg -Fq 'if [[ $DECISION == retry-release ]]; then' "$workflow"
  rg -Fq 'event=push' "$workflow"
  rg -Fq 'event=workflow_dispatch' "$workflow"
  rg -q 'gh run watch' "$workflow"
  rg -Fq '.github/scripts/sync-upstream.sh retryable-ci-failure' "$workflow"
  rg -Fq 'gh run rerun "$run_id" --failed' "$workflow"
  rg -q 'gh release view' "$workflow"
  rg -Fq "printf 'Sync upstream %s\\n\\n'" "$workflow"
  rg -Fq '.github/scripts/sync-upstream.sh render-custom-notes \' "$workflow"
  rg -Fq '.github/custom-release-notes.md >>"$message_file"' "$workflow"
  rg -Fq "printf '\\n\\n## 上游更新\\n\\n'" "$workflow"
  if rg -Fq "printf '## Upstream changes" "$workflow"; then
    printf 'workflow writes a duplicate upstream changes heading\n' >&2
    return 1
  fi
  rg -Fq '.github/scripts/sync-upstream.sh validate-release-notes \' "$workflow"
  rg -q 'if: always\(\)' "$workflow"
  rg -Fq 'GH_TOKEN: ${{ secrets.SUB2API_PAT }}' "$workflow"
  rg -Fq 'token: ${{ secrets.SUB2API_PAT }}' "$workflow"
  if rg -Fq 'GH_TOKEN: ${{ github.token }}' "$workflow"; then
    printf 'workflow still uses the built-in token for gh commands\n' >&2
    return 1
  fi
}

test_retryable_ci_failure() {
  local retryable

  # Unacquired hosted runner cancellation alongside passing jobs is retryable.
  retryable=$("$SCRIPT" retryable-ci-failure <<'JSON'
[
  {"name": "test", "status": "completed", "conclusion": "success", "runner_name": "GitHub Actions 1", "steps": [{"name": "Run"}]},
  {"name": "golangci-lint", "status": "completed", "conclusion": "success", "runner_name": "GitHub Actions 2", "steps": [{"name": "Run"}]},
  {"name": "shell", "status": "completed", "conclusion": "cancelled", "runner_name": "", "steps": []}
]
JSON
  )
  assert_eq "shell" "$retryable"

  # Object wrapper with {"jobs": [...]} and skipped jobs are accepted too.
  retryable=$("$SCRIPT" retryable-ci-failure <<'JSON'
{
  "jobs": [
    {"name": "test", "status": "completed", "conclusion": "success", "runner_name": "GitHub Actions 1", "steps": [{"name": "Run"}]},
    {"name": "optional", "status": "completed", "conclusion": "skipped", "runner_name": "", "steps": []},
    {"name": "shell", "status": "completed", "conclusion": "cancelled", "runner_name": null, "steps": []}
  ]
}
JSON
  )
  assert_eq "shell" "$retryable"

  # Any real failure must NOT be retried even if another job was unacquired.
  assert_fails bash -c '"$1" retryable-ci-failure <<'\''JSON'\''
[
  {"name": "test", "status": "completed", "conclusion": "failure", "runner_name": "GitHub Actions 1", "steps": [{"name": "Run"}]},
  {"name": "shell", "status": "completed", "conclusion": "cancelled", "runner_name": "", "steps": []}
]
JSON' _ "$SCRIPT"

  # Cancelled job that already acquired a runner or ran steps must NOT be retried.
  assert_fails bash -c '"$1" retryable-ci-failure <<'\''JSON'\''
[
  {"name": "test", "status": "completed", "conclusion": "success", "runner_name": "GitHub Actions 1", "steps": [{"name": "Run"}]},
  {"name": "shell", "status": "completed", "conclusion": "cancelled", "runner_name": "GitHub Actions 2", "steps": [{"name": "Set up job"}]}
]
JSON' _ "$SCRIPT"

  # Whole run cancelled before any job passed must NOT be retried.
  assert_fails bash -c '"$1" retryable-ci-failure <<'\''JSON'\''
[
  {"name": "test", "status": "completed", "conclusion": "cancelled", "runner_name": "", "steps": []},
  {"name": "shell", "status": "completed", "conclusion": "cancelled", "runner_name": "", "steps": []}
]
JSON' _ "$SCRIPT"

  # In-progress jobs or all-passing runs are not retryable failures.
  assert_fails bash -c '"$1" retryable-ci-failure <<'\''JSON'\''
[
  {"name": "test", "status": "completed", "conclusion": "success", "runner_name": "GitHub Actions 1", "steps": [{"name": "Run"}]},
  {"name": "shell", "status": "in_progress", "conclusion": null, "runner_name": "", "steps": []}
]
JSON' _ "$SCRIPT"

  assert_fails bash -c '"$1" retryable-ci-failure <<'\''JSON'\''
[
  {"name": "test", "status": "completed", "conclusion": "success", "runner_name": "GitHub Actions 1", "steps": [{"name": "Run"}]}
]
JSON' _ "$SCRIPT"
}

test_version_state
test_normal_preparation
test_missing_release_tag_fails
test_merge_version_conflict
test_rebase_version_conflict
test_rebase_go_sum_conflict
test_rebase_go_sum_hash_mismatch_fails
test_rebase_go_mod_conflict
test_rebase_go_mod_version_conflict_fails
test_rebase_go_mod_modify_delete_fails
test_rebase_go_mod_outside_require_fails
test_rebase_go_mod_duplicate_module_fails
test_source_conflict_fails
test_atomic_publication
test_tag_release_notes_round_trip
test_main_lease_rejects_publication
test_main_race_rejects_publication_at_push
test_candidate_mismatch_rejects_publication
test_candidate_cleanup_scope
test_custom_release_notes
test_custom_release_notes_rejects_missing_or_empty_file
test_custom_release_notes_source
test_workflow_entry_points
test_orchestration_contract
test_retryable_ci_failure
printf 'all sync-upstream tests passed\n'
