# Contributing

Before editing for a GitHub issue, use its Development section or `gh issue develop` to create or reuse a linked branch containing the issue number. Open a pull request against main.

Follow the [Haskell working agreement v1](.agents/workflow-v1.md) and the
[reviewer brief](.agents/agents/haskell-reviewer.md). Check existing work and
record the caller, counterexample and stopping point on the owning issue.

## Local verification

Edit package.yaml and regenerate the Cabal file with Stack. Run `stack test` and `bash .agents/commands/check-patch.sh`. Name Hspec modules *Spec.hs and export spec. Tests run offline after dependencies have been installed.

For the packaged CLI and dependency archives, follow the
[Demo source release guide](docs/developer/demo-source-release.md).

## Verify the offline tool conversation

Start from a clean checkout with the committed Stack files. Compare the API
and client Git URLs and commits in `stack ls dependencies json` with
`stack.yaml` and both the original and completed entries in `stack.yaml.lock`.
Record the resolved commits even when package versions match.

```sh
stack test
stack run -- tool-demo
```

The CLI must print just `42` and exit 0. In [the local fixture](src/OpenAI/Responses/Workflow.hs),
`double_integer` receives 21. The second request must carry
`previous_response_id` = `resp_first` and a single `function_call_output`
with `call_id` = `call_demo` and output `"42"`. The fixture checks all three
before returning `resp_final`. [WorkflowSpec](test/WorkflowSpec.hs) also
checks the HTTP path on loopback with its own IDs, `r2` and `abc`.

For a negative control, run `stack run -- replay < examples/incomplete.json`.
Expect exit 1, `Partial answer` on stdout and `max_output_tokens` on stderr.
Partial text alone cannot establish completion.

To check the call ID guard, copy `src` to a temporary directory and run
the tool workflow from the checkout, where `$dir` contains that copy.

```sh
printf '%s\n' 'import OpenAI.Responses.Demo (runDemo)' 'main = runDemo ["tool-demo"]' > "$dir/ToolProbe.hs"
stack exec -- runghc -i"$dir/src" "$dir/ToolProbe.hs"
```

Confirm the baseline prints `42`. In the copy of `Workflow.hs`, replace only
`callId call` in the outgoing request with `String "call_wrong"`. Keep the
fixture's expectation intact. Repeat the command and require exit 1, empty stdout and
`Incorrect function output or call ID` on stderr.

## Hand off the result

Record the base, head, resolved pins, commands, observed outputs and exit
statuses in the PR. Before an authorized merge, verify the combined tree
and recheck both revisions. After merge, verify the landed commit and its
push checks. Date the handoff and identify remaining evidence and its owner.
Hosted checks and publication each require separate authorization.
