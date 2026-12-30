# Qualify the Demo source archive

Demo 0.2.0.0 identifies the installed walkthrough package built against the
Responses API and Client 0.2 release sources. Use the reviewed API and Client
archives from [API #116](https://github.com/black-belt-badger/openai-responses-api/pull/116)
and [Client #39](https://github.com/black-belt-badger/openai-responses-client/pull/39).
Check each archive against its supplied `SHA256SUMS` before unpacking it.

Use Stack 3.11.1, GHC 9.10.3, LTS 24.67 and Cabal 3.16.1.0. Start with
prepared Stack and Cabal caches. Run the tests and installed commands with
hosted credentials unset and only loopback networking available. On Linux,
an unprivileged network namespace with its loopback interface enabled can
provide that isolation.

From the Demo checkout, use an absolute `SDIST_DIR` outside the checkout:

```sh
stack --system-ghc test
stack --system-ghc ls dependencies json
stack --system-ghc ls dependencies cabal --test > "$SDIST_DIR/demo.constraints"
cabal check
cabal sdist --output-directory="$SDIST_DIR"
(cd "$SDIST_DIR" && sha256sum openai-responses-demo-0.2.0.0.tar.gz)
```

Check both the original and completed Git entries in `stack.yaml.lock` against
the resolved dependency report. Stack enables the manual `strict` flag for
Demo's library, executable and tests. Cabal's default build uses `-Wall`.

Unpack the three archives into one fresh directory and create this
`cabal.project` beside their unpacked directories:

```cabal
packages: openai-responses-api-0.2.0.0
          openai-responses-client-0.2.0.0
          openai-responses-demo-0.2.0.0
optimization: False
tests: True
```

Use the version constraints from the qualification evidence's
`cabal.project.freeze`. It combines the Demo and upstream test dependencies
resolved against LTS 24.67. Prime the cache with `cabal build --only-download all`
if any of these pinned dependencies are missing. If the Cabal store also
needs those dependencies built, run `cabal build --only-dependencies all`
before using a fresh build directory for offline qualification. Review
`dist-newstyle/cache/plan.json` for the three local archive sources and versions.
Set `INSTALL_DIR` to an absolute, empty directory outside all sources.

```sh
cabal build --offline all
cabal test --offline all --test-show-details=direct
cabal haddock --offline --disable-documentation all
cabal install --offline --disable-tests --disable-optimization exe:openai-responses-demo --installdir="$INSTALL_DIR" --install-method=copy
demo="$INSTALL_DIR/openai-responses-demo"
suite="$PWD/openai-responses-demo-0.2.0.0/test"
python3 "$suite/walkthrough.py" "$demo"
bash "$suite/installed-cli.sh" "$demo"
```

The two installed checks launch the executable from temporary working
directories. The PTY check clears the data-directory override for normal
visits, verifies all four direct walkthroughs and browser navigation, and
checks terminal restoration. It also exercises missing and malformed data via
explicit overrides. The three walkthrough inputs live under the installed
data directory. The incomplete JSON is a source fixture for stdin replay.

Keep Demo as a downloadable source example alongside the library releases for
now. Its CLI and terminal fixtures teach how to use the libraries. Defer a
separate package publication until there is demand for an independently
maintained Demo release.
