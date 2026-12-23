#!/usr/bin/env bats
# rubocop-mcp picks a project beneath $CLAUDE_PROJECT_DIR and starts rubocop
# there. bundle, rubocop and mise are stubs that print where and how they run,
# with nothing else but the system's own programs on PATH.

setup() {
	bats_require_minimum_version 1.5.0
	LAUNCHER=$(cd "$BATS_TEST_DIRNAME/.." && pwd)/claude/bin/rubocop-mcp
	PROJECT=$(mkdir -p "$BATS_TEST_TMPDIR/project" && cd "$BATS_TEST_TMPDIR/project" && pwd -P)
	export CLAUDE_PROJECT_DIR=$PROJECT
	STUBS=$BATS_TEST_TMPDIR/stubs
	mkdir -p "$STUBS"
	stub bundle '[ "$1" = show ] || echo "$PWD: bundle $*"'
	stub rubocop '[ "$1" = --version ] || echo "$PWD: rubocop $*"'
	PATH=$STUBS:/usr/bin:/bin
}

stub() {
	printf '#!/bin/sh\n%s\n' "$2" >"$STUBS/$1"
	chmod +x "$STUBS/$1"
}

# Usage: ruby_project <directory> [gem in its bundle]
ruby_project() {
	mkdir -p "$1"
	touch "$1/Gemfile"
	printf 'GEM\n  specs:\n    %s (1.0.0)\n' "${2:-rubocop}" >"$1/Gemfile.lock"
}

starts_bundled_in() {
	run -0 "$LAUNCHER"
	[ "$output" = "$1: bundle exec rubocop --no-server --mcp" ]
}

@test "starts in the project whose bundle has the mcp gem" {
	ruby_project "$PROJECT/admin"
	ruby_project "$PROJECT/apps/backend" mcp

	starts_bundled_in "$PROJECT/apps/backend"
}

@test "takes the shallowest of several projects with the mcp gem" {
	ruby_project "$PROJECT/a/deep/one" mcp
	ruby_project "$PROJECT/z" mcp

	starts_bundled_in "$PROJECT/z"
}

@test "finds the mcp gem above a subdirectory Claude started in" {
	ruby_project "$PROJECT" mcp
	mkdir -p "$PROJECT/app/models"
	export CLAUDE_PROJECT_DIR=$PROJECT/app/models

	starts_bundled_in "$PROJECT"
}

@test "ignores projects in vendored directories" {
	ruby_project "$PROJECT/vendor/gem" mcp
	ruby_project "$PROJECT/node_modules/package" mcp
	ruby_project "$PROJECT/backend"

	starts_bundled_in "$PROJECT/backend"
}

@test "falls back to a project with a .rubocop.yml, over a shallower Gemfile" {
	ruby_project "$PROJECT/docs"
	ruby_project "$PROJECT/apps/backend"
	touch "$PROJECT/apps/backend/.rubocop.yml"

	starts_bundled_in "$PROJECT/apps/backend"
}

@test "uses a global rubocop when the bundle has none" {
	ruby_project "$PROJECT"
	stub bundle 'exit 1'

	run -0 "$LAUNCHER"

	[ "$output" = "$PROJECT: rubocop --no-server --mcp" ]
}

@test "runs through mise when the project pins its tools" {
	ruby_project "$PROJECT"
	touch "$PROJECT/mise.toml"
	stub mise 'echo "mise $1 $2" >&2; shift 2; exec "$@"'

	run -0 --separate-stderr "$LAUNCHER"

	[ "$output" = "$PROJECT: bundle exec rubocop --no-server --mcp" ]
	[[ "$stderr" == *"mise exec --"* ]]
}

@test "fails and says so when there is no rubocop" {
	stub rubocop 'exit 127'

	run -1 "$LAUNCHER"

	[ "$output" = "rubocop-mcp: no rubocop found for $PROJECT" ]
}
