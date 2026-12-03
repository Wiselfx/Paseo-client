# Live host tests

`live-host.yml` installs the pinned Paseo daemon (`@getpaseo/cli`), starts it with an isolated
`PASEO_HOME` on a loopback ephemeral port, and runs the `PaseoLiveTests` target against it with
our production client and stores. The daemon is the real 0.17.4 build; no protocol is hand-written
in the tests.

## What it covers

All tests are members of the single serialized `LiveHostSuite` (declared in
`LiveHostSupport.swift`, tests in extensions beside it).

| File | Proves |
| --- | --- |
| `LiveHostConnectionTests.swift` | WebSocket hello with the local credential, `server_info` decoding (version, protocol, features), project/workspace directory subscription, project add + local workspace create. |
| `LiveHostWorkspaceTests.swift` | `file_explorer_request` directory listing in a temp git repo; terminal create/attach/input/echo/kill through `TerminalsStore`. |
| `LiveHostAgentTests.swift` | Provider catalogue, agent create with the keyless `mock` provider, `ConversationStore.send`, a live assistant reply, archive. |
| `LiveHostDictationTests.swift` | 16 kHz PCM fixture → `DictationStreamSender` → daemon local speech model → final transcript. Runs only when the model is available. |

The keyless agent provider is the daemon's development-only `mock` provider. The workflow sets
`PASEO_NODE_ENV=development` to register it, so no API key or provider binary is needed.
Dictation uses the local `sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8` model; the workflow caches
the model directory and waits for the extracted model files (which works for both a fresh
download and a cache hit). If the model cannot be fetched, the job **fails** with a warning
annotation rather than silently dropping dictation coverage. To let a `workflow_dispatch` run pass
without dictation during a known model-download outage, pass `allow_missing_dictation=true`; that
opt-out does not exist for push runs.

## What it has caught

- The first live run against 0.17.4 caught a stale-timeout race in `DictationStreamSender`: a
  cancelled drain-timeout task woke immediately and could resolve the *next* waiter as timed out.
  A burst of chunk acks therefore made `finish()` throw `deliveryTimedOut` without ever sending
  `dictation_stream_finish`. The waiter is now generation-guarded (and the same guard covers the
  finish waiter).

### Dictation fixture

`Packages/PaseoCore/Tests/PaseoLiveTests/Fixtures/dictation.pcm` is 3.84 s of 16 kHz mono
PCM16 (31 chunks of 4096 bytes) with the known transcript "Testing paceo dictation, the quick
brown fox jumps over the lazy dog." It is the voice-rescue rig's `fixture.pcm`, copied as a
test resource. To replace it, generate 16 kHz mono PCM16 and pick a phrase the local
`parakeet-tdt-0.6b-v2-int8` model transcribes reliably; assert on a few words, not exact
punctuation.

## Known gaps

- A daemon that finishes reconciling the speech model after a client's hello leaves that
  client's `canStartDictation` false until it reconnects. The dictation test works around this by
  retrying the handshake; the client should refresh the capability instead. This is a follow-up
  for the voice lane, not a test-side workaround to keep indefinitely.

## Running locally

There is no local Swift toolchain in the main checkout; use CI:

```
gh workflow run live-host.yml --ref <branch>
# Only during a known model-download outage; skips dictation coverage:
gh workflow run live-host.yml --ref <branch> -f allow_missing_dictation=true
gh run watch <id> --exit-status
```

Locally (with a toolchain) start a daemon the same way the workflow does:

```
export PASEO_HOME=/tmp/paseo-live PASEO_NODE_ENV=development \
       PASEO_LISTEN=127.0.0.1:0 PASEO_RELAY_ENABLED=false \
       PASEO_DICTATION_ENABLED=true PASEO_VOICE_MODE_ENABLED=false
paseo daemon run --home "$PASEO_HOME"
# then, in another shell:
LISTEN=$(node -e 'console.log(JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).listen)' "$PASEO_HOME/paseo.pid")
PASEO_LIVE_TEST_URL="ws://$LISTEN/ws" \
PASEO_LIVE_TEST_CREDENTIAL="$(tr -d '\n' < "$PASEO_HOME/local-credential")" \
PASEO_LIVE_TEST_DICTATION=1 \
swift test --package-path Packages/PaseoCore --filter LiveHost
```

Without `PASEO_LIVE_TEST_URL` / `PASEO_LIVE_TEST_CREDENTIAL` the suite is disabled, so
`core-tests.yml` and a plain `swift test` skip it.

## Adding a test

1. Add a `@Test` to `Packages/PaseoCore/Tests/PaseoLiveTests/` (or a new file in that target).
2. Open a `LiveHostConnection` (one fresh connection per test) and drive the production store
   for the feature — never encode frames by hand.
3. Poll with `liveHostWait(for:timeout:_:)`; a live daemon answers asynchronously.
4. Create throwaway state under `LiveHostRepo.make()` and clean it up (archive agents, kill
   terminals).
5. Keep the suite `.serialized` so the shared daemon is not raced by parallel tests.
6. New environment inputs must be documented here and set by `live-host.yml`.

## Bumping the daemon version

Change the version in three places, together:

1. `.github/workflows/live-host.yml`: `PASEO_CLI_VERSION` (and the model-cache key suffix if the
   local speech model set changed).
2. `Packages/PaseoCore/Tests/PaseoLiveTests/LiveHostConnectionTests.swift`: the asserted
   `info.version`.
3. This table if the mock models or speech model change.

Then run `live-host.yml`, `core-tests.yml` and `unsigned-ipa.yml` on the branch before landing.
