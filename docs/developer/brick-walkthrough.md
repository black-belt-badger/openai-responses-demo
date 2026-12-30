# Brick walkthrough

[Walkthrough.Model](../../app-model/Walkthrough/Model.hs) holds the fixture list and the detail state. A detail carries either the decoded walkthrough or a load error. The pure `moveBrowser`, `openFixture` and `backToFixtures` transitions handle bounded navigation, opening on the first step and returning to the same selection. [WalkthroughSpec](../../test/WalkthroughSpec.hs) exercises these transitions and the shared detail selection.

The shared `loadFixture` in [Walkthrough](../../app/Walkthrough.hs) locates the recorded fixtures in the installed package data. The interrupted fixture uses the same stream decoder as `replay-stream` and opens the detail after the decoder reports `Interrupted`.

The complete and refusal fixtures decode JSON into the same `Response` type as `replay`. The complete view requires a `Completed` outcome, at least one `Answer` segment and zero `Refusal` items. It displays the answer segments in decoded order and skips other items such as reasoning. The refusal view also requires a `Completed` outcome and looks for at least one decoded `Refusal` item. This is how a response with wire status `completed` can still be a refusal.

`handleBrowserEvent` routes Up and Down to the model, loads the selected fixture on Enter, and returns to the list on `b`. Both this handler and the direct commands’ `handleEvent` ask Brick to halt on `q` or Esc. Brick redraws on resize using the existing state. Both modes use `drawWalkthrough` to mark the selected detail step and wrap text to the terminal width.

Run `stack run -- walkthrough` and select **Local tool call**, or launch it directly with `stack run -- walkthrough tool-call`. For an installed executable use `openai-responses-demo walkthrough` or `openai-responses-demo walkthrough tool-call`. Up and Down move between the tool call, continuation and final response, `b` returns to the browser list, and `q` or Esc quits.

The local scenario runs the [two-turn workflow](../../src/OpenAI/Responses/Workflow.hs) behind `tool-demo`. The workflow decodes the argument, sends the computed output with the original call and response IDs and validates the final answer. The walkthrough renders those values from the resulting transcript. Opening starts the conversation once, and moving between its steps reads the transcript already held in the detail state. An injected partner in the offline suite tests different values and conversation failures.

After `stack test`, exercise the installed CLI from a temporary working directory with Python 3.11 or later on a Unix system with xterm terminfo.

```sh
python3 test/walkthrough.py "$(stack path --local-install-root)/bin/openai-responses-demo"
```

The test visits the recorded fixtures and the local tool call in the browser and exercises all four direct commands. It checks selections after resizing and verifies terminal restoration on quit. Temporary data directories exercise recovery from missing or malformed data in the browser, direct-command failures, changed refusal wording and reordered answer segments.
