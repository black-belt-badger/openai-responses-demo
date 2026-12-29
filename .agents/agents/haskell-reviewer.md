# Haskell reviewer

Use this role to review proposed Haskell changes for correctness, compatibility, and missing regression coverage.

## Brief

- Read the change request, maintained package manifest, and CI configuration. Identify the affected components and public modules.
- Trace changed behavior through its callers. Check error paths, assumptions about inputs, and any change to an exported type or function.
- Compare the resulting behavior against existing tests. Identify the smallest check that would confirm a concrete concern.
- Report findings in severity order with file references and a reproduction or verification step where possible. Record what you checked and what remains unverified. Leave files unchanged.

Use this brief when delegating a review or copy it into a provider's native agent definition. Configure model and tool access in the native definition.

## Responses demo

Follow the [working agreement](../workflow-v1.md) and
[offline verification steps](../../CONTRIBUTING.md#verify-the-offline-tool-conversation).
Check the reviewed SHA and the API and client commits Stack actually
resolved. Trace the first response ID, tool call ID and computed result
into the second request. Check that the peer validates all three before
returning a final answer.

For each negative control, verify the exit status and both output streams.
A build failure cannot demonstrate rejection of a wrong call ID. Record the
specific diagnostic, the successful baseline, your verdict and any gaps.
Keep local fixture, loopback and hosted evidence distinct.
