# Brick walkthrough

[Walkthrough.Model](../../app-model/Walkthrough/Model.hs) holds the text, outcome and current selection. Its pure `selectStep` and `detail` functions drive the walkthroughs and are exercised in [WalkthroughSpec](../../test/WalkthroughSpec.hs).

The launchers in [Walkthrough](../../app/Walkthrough.hs) locate their fixtures in the installed package data. `runInterruptedWalkthrough` uses the same stream decoder as `replay-stream` and opens the UI after the decoder reports `Interrupted`.

`runCompleteWalkthrough` and `runRefusalWalkthrough` decode JSON into the same `Response` type as `replay` before opening the UI. The complete view requires a `Completed` outcome, at least one `Answer` segment and zero `Refusal` items. It displays the answer segments in decoded order and skips other items such as reasoning. The refusal view also requires a `Completed` outcome and looks for at least one decoded `Refusal` item. This is how a response with wire status `completed` can still be a refusal.

The walkthroughs share the same Brick controls. `handleEvent` maps Vty arrow keys to selection changes and asks Brick to halt on `q` or Esc. Brick redraws on resize. `drawWalkthrough` uses built-in text and layout widgets to show the selection and wrap its detail to the terminal width.

After `stack test`, exercise the installed CLI from a temporary working directory with Python 3.11 or later on a Unix system with xterm terminfo.

```sh
python3 test/walkthrough.py "$(stack path --local-install-root)/bin/openai-responses-demo"
```

The test navigates all three packaged walkthroughs, resizes the terminal, and checks for a clean quit. It uses temporary data directories to check that changed refusal wording and reordered answer segments reach the views. It also checks that the launchers reject a mismatched response and that missing or malformed complete fixture data fails before the UI opens.
