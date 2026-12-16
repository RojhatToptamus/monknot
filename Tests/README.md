# Tests

`script/test_suite.sh` runs every XCTest one at a time. They share the screen, the pasteboard, key
focus, the app's preferences, WebKit's and PDFKit's processes and the disk, so never run the whole
suite with `--parallel`: a separate process isolates none of these.

## CI shards

CI runs the suite as three shards on three machines at once: `script/test_suite.sh editor`
(Preview editing and writing assistance), `workspace` (the sidebar, file operations, documents and
their viewers) and `app` (everything else, with `MonknotTests`, the repository contracts, the
release builds and the smoke executables). A `MonknotAppTests` class belongs to `editor` or
`workspace` by the start of its name, as the runner's filters list; every other class runs in
`app`, so a new class is never left out. `WorkflowPolicyTests` fails when a filter names a prefix
that no class starts with.

A run that prints nothing for 300 seconds (`MONKNOT_TEST_STALL_SECONDS`) has hung: the runner
prints the test process's stacks and stops it, so CI fails in minutes and names the stuck test.
Test output is unbuffered (`NSUnbufferedIO`) so the log shows the test that was running.

## Writing a test

- Wait for what the test needs, never for a length of time: `waitUntil` and `waitOrFail`
  (`TestSupport.swift`). Where the test shows that nothing happens, wait only as long as the code
  could take to do it; in Preview, `PreviewPage.settle` waits for the page's own timers.
- Take folders from `makeTemporaryDirectory()`, which removes them, and preferences from a
  `UserDefaults` suite of the test's own.
- Cases that differ only in their values are rows of one table, each with a name that its failure
  prints.
- Text, names and files in tests are invented.
- A CI runner is several times slower than a Mac at a desk. The wall-clock budgets of
  `MarkdownVisualEditorTests` are four times larger when `CI` is set.

A test process is never the active app, at a desk or on CI:

- Tests that need a key window (keys, WebKit page focus, SwiftUI focus) use `KeyTestWindow`, which
  answers as the key and main window, and `MonknotKeyFocus.window` where the app asks for it.
- Keys for a web page go through `PageKeyboard`, which returns once the page has received them:
  WebKit hands a page one key at a time, so on a slow runner a test that reads the page a moment
  after a key could read it before the key arrived.
- A click on an AppKit control queues its mouse-up before the mouse-down, since the control tracks
  the press in a loop of its own.
- WebKit runs no animations, and gives a page in no window no animation frames.
- Nothing reads where the pointer is: someone may be moving it.

A movement of the window's panes is played at made-up times (`WorkspacePanesTests`), so how many
frames a display draws does not matter. Tests that record real frames skip on CI
(`skipFrameByFrameRecordingOnCI`), whose virtual display drops them.

`MonknotContextMenuController` and `MonknotPopoverController` are one each for the app. A suite that
opens menus or popovers closes both before it starts.

## Shared fixtures

- `showWorkspaceWindow` hosts the whole window (`ContentView`) over a workspace.
- `EditorPaneHost` hosts the document area over a store, as the window does.
- `PreviewPageTestCase` opens a note in an editable Preview and types, presses keys and reads the
  page.
- `SidebarMenuHarness` hosts the real sidebar over a real workspace.
- `FlowEditorTestCase` hosts Source with stand-ins for the spell checker and the on-device model.
- `FileOperationsTestCase` and `WorkspaceStoreTestCase` make stores over temporary workspaces.
- `DocumentFileTypeFixtures` writes one small file of every type the app lists.
