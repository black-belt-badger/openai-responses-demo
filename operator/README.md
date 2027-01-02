# Responses Demo #40 operator

Use Python 3 on Linux and the retained #126 GHC 9.10.3 archive build. From this checkout run `operator/build QUALIFIED_PROJECT OUTPUT_DIR` with networking isolated. The script links the Demo in-place unit and its exact dependency units. The resulting `workflow` binary runs the archived smoke path. The Python supervisor counts inputs, forwards SSE events and journals evidence and cleanup. Both parts identify the driver.

To rehearse, set TMPDIR to private scratch and run in a network namespace with only loopback up:

    python3 operator/rehearse.py /absolute/path/to/workflow

The fixture uses synthetic replies and usage. Each scenario has an exclusive private journal. Reusing an existing journal fails before sending. A real request would require separate #115 approval of the qualified artifacts and the current #40 quote, including the prices/bounds for counting inputs, project and retention. Use one fresh journal for the approval. The hosted command accepts the project credential from OPENAI_API_KEY and uses the fixed api.openai.com TLS endpoint:

    python3 operator/run.py /absolute/path/to/workflow /private/new-journal.jsonl --hosted

The client only sees a process-local relay credential. Generation stops on the first failure. Cleanup has its own intent and receipt; check the journal after any interruption. A lost stored-response reply or an interrupted DELETE requires reconciliation. Never repeat the run against a fresh journal to recover an uncertain operation. Record only redacted evidence publicly.

Per-turn input ceilings are 128, 128, 512 and 1024, with up to 256 output tokens each inclusive of reasoning. The input-count request includes the previous response ID and the tool declaration where applicable. A count above the limit blocks generation, though the count itself has already occurred. The byte limit is checked before each POST. There are at most four counts, four generations and one DELETE. Each upstream request has a 30-second wall-clock deadline, including the stream, and the 10-minute run reserves the final 30 seconds for cleanup.
