# Contributing

Before editing for a GitHub issue, use its Development section or `gh issue develop` to create or reuse a linked branch containing the issue number. Open a pull request against main.

## Local verification

Edit package.yaml and regenerate the Cabal file with Stack. Run `stack test` and `bash .agents/commands/check-patch.sh`. Name Hspec modules *Spec.hs and export spec. Tests run offline after dependencies have been installed.
