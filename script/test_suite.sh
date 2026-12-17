#!/usr/bin/env bash
#
# Runs the XCTest suite: `script/test_suite.sh` runs all of it, `script/test_suite.sh SHARD` one
# third of it, so CI can test on three machines at once.
#
#   editor     Preview editing and writing assistance, in WebKit
#   workspace  the sidebar, file operations, documents and their viewers
#   app        everything else: the window's chrome, menus, terminal, MonknotTests and the
#              repository contracts
#
# A MonknotAppTests class runs in `editor` or `workspace` when its name starts with one of their
# prefixes; every other class runs in `app`, so a new class is never left out.
#
# Tests run one at a time: they share the screen, the pasteboard, key focus and the app's defaults.

set -euo pipefail

readonly editor_filter='^MonknotAppTests\.(MarkdownVisualEditor|MarkdownPreview|MarkdownEditor|Flow|EditorFlow|ProseCompletion|SentenceRepair)'
readonly workspace_filter='^MonknotAppTests\.(Sidebar|WorkspaceStore|WorkspaceFileOperation|WorkspaceSearch|WorkspacePasteboard|WorkspaceQuickOpen|WorkspaceFileWatcher|FileOperations|UnsavedChanges|ExternalDocument|NewFileOpensTab|DocumentViewerRouting|UndoKeyRouting|PDF|ImageMarkup)'

# XCTest has no time limit: a test that hangs holds CI until the job's own timeout. A run that
# prints nothing for this long is stopped, after printing the test process's stacks.
readonly stall_seconds="${MONKNOT_TEST_STALL_SECONDS:-300}"

# Each test line reaches the log as it happens, so a stall names the test it stopped in.
export NSUnbufferedIO=YES

# The processes started by process $1, and theirs.
descendants() {
    local child
    for child in $(pgrep -P "$1" || true); do
        echo "$child"
        descendants "$child"
    done
}

# Runs a command, stopping it after `stall_seconds` without output.
watched() {
    local log
    log="$(mktemp -t monknot-tests)"
    "$@" > >(tee -a "$log") 2>&1 &
    local runner=$!
    while kill -0 "$runner" 2>/dev/null; do
        sleep 5
        if (( $(date +%s) - $(stat -f %m "$log") > stall_seconds )); then
            echo "No test output for ${stall_seconds}s: stopping the run. The test processes' stacks:" >&2
            local processes pid
            processes="$(descendants "$runner")"
            for pid in $processes; do
                if [[ "$(ps -o comm= -p "$pid" 2>/dev/null)" == *xctest ]]; then
                    sample "$pid" 2 2>&1 | head -n 400 >&2 || true
                fi
            done
            kill $processes "$runner" 2>/dev/null || true
            wait "$runner" 2>/dev/null || true
            rm -f "$log"
            return 124
        fi
    done
    local status=0
    wait "$runner" || status=$?
    rm -f "$log"
    return "$status"
}

shard="${1:-all}"
case "$shard" in
    all)
        echo "Running the complete XCTest suite"
        watched swift test --no-parallel
        ;;
    editor)
        echo "Running the editor tests"
        watched swift test --no-parallel --filter "$editor_filter"
        ;;
    workspace)
        echo "Running the workspace tests"
        watched swift test --no-parallel --filter "$workspace_filter"
        ;;
    app)
        echo "Running the app, core and repository tests"
        watched swift test --no-parallel --skip "$editor_filter" --skip "$workspace_filter"
        ;;
    *)
        echo "Usage: script/test_suite.sh [editor|workspace|app]" >&2
        exit 2
        ;;
esac
