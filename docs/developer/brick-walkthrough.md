# Brick walkthrough

[Walkthrough.Model](../../app-model/Walkthrough/Model.hs) holds the partial text and current selection. Its pure `selectStep` and `detail` functions drive the two views and are exercised in [WalkthroughSpec](../../test/WalkthroughSpec.hs).

In [Walkthrough](../../app/Walkthrough.hs), `runWalkthrough` locates the packaged fixture and passes its bytes to the same decoder as `replay-stream`. It opens the UI after the decoder reports `Interrupted`. `handleEvent` maps Vty arrow keys to selection changes and asks Brick to halt on `q` or Esc. Brick redraws on resize. `drawWalkthrough` uses built-in text and layout widgets to show the selection and wrap its detail to the terminal width.

After `stack test`, exercise the installed CLI from a temporary working directory with Python 3.11 or later on a Unix system with xterm terminfo.

```sh
python3 test/interrupted_walkthrough.py "$(stack path --local-install-root)/bin/openai-responses-demo"
```
