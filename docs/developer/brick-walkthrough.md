# Brick walkthrough

[Walkthrough.Model](../../app-model/Walkthrough/Model.hs) holds the text, outcome and current selection. Its pure `selectStep` and `detail` functions drive both walkthroughs and are exercised in [WalkthroughSpec](../../test/WalkthroughSpec.hs).

Both launchers in [Walkthrough](../../app/Walkthrough.hs) locate their fixture in the installed package data. `runInterruptedWalkthrough` uses the same stream decoder as `replay-stream` and opens the UI after the decoder reports `Interrupted`. `runRefusalWalkthrough` decodes JSON into the same `Response` type as `replay`. The refusal view requires a `Completed` outcome and at least one decoded `Refusal` item. This is how a response with wire status `completed` can still be a refusal.

Both use the same Brick controls. `handleEvent` maps Vty arrow keys to selection changes and asks Brick to halt on `q` or Esc. Brick redraws on resize. `drawWalkthrough` uses built-in text and layout widgets to show the selection and wrap its detail to the terminal width.

After `stack test`, exercise the installed CLI from a temporary working directory with Python 3.11 or later on a Unix system with xterm terminfo.

```sh
python3 test/walkthrough.py "$(stack path --local-install-root)/bin/openai-responses-demo"
```

The test navigates both packaged walkthroughs, resizes the terminal, and checks for a clean quit. It then uses a temporary data directory to check that changed refusal wording reaches the view and a completed answer is rejected by the refusal launcher.
