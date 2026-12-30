# Brick walkthrough

[Walkthrough.Model](../../app-model/Walkthrough/Model.hs) holds the fixture list and the detail state. A detail carries either the decoded walkthrough or a load error. The pure `moveBrowser`, `openFixture` and `backToFixtures` transitions handle bounded list navigation, opening on the decoded text and returning to the same selection. [WalkthroughSpec](../../test/WalkthroughSpec.hs) exercises these transitions and the shared detail selection.

The shared `loadFixture` in [Walkthrough](../../app/Walkthrough.hs) locates every fixture in the installed package data. The interrupted fixture uses the same stream decoder as `replay-stream` and opens the detail after the decoder reports `Interrupted`.

The complete and refusal fixtures decode JSON into the same `Response` type as `replay`. The complete view requires a `Completed` outcome, at least one `Answer` segment and zero `Refusal` items. It displays the answer segments in decoded order and skips other items such as reasoning. The refusal view also requires a `Completed` outcome and looks for at least one decoded `Refusal` item. This is how a response with wire status `completed` can still be a refusal.

`handleBrowserEvent` routes Up and Down to the model, loads the selected fixture on Enter, and returns to the list on `b`. Both this handler and the direct commands’ `handleEvent` ask Brick to halt on `q` or Esc. Brick redraws on resize using the existing state. Both modes use `drawWalkthrough` to mark the selected detail step and wrap text to the terminal width.

After `stack test`, exercise the installed CLI from a temporary working directory with Python 3.11 or later on a Unix system with xterm terminfo.

```sh
python3 test/walkthrough.py "$(stack path --local-install-root)/bin/openai-responses-demo"
```

The test visits all three packaged fixtures in one browser session and exercises the three direct commands. It checks selections after resizing and verifies terminal restoration on quit. Temporary data directories exercise recovery from missing or malformed data in the browser, direct-command failures, changed refusal wording and reordered answer segments.
