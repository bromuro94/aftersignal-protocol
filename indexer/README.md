# AfterSignal v2 indexer-lite

Zero-dependency Node (≥ 18) event indexer for AfterSignal vaults. Polls
`eth_getLogs` over JSON-RPC, folds vault events into `state.json`, and serves
the state over HTTP. No database, no packages — `node index.mjs` is the whole
deployment.

Indexed events: `Heartbeat`, `Deposited`, `TokenDeposited`,
`GuardianAttested`, `GuardianVetoed`, `ReleaseCancelled`, `GraceEntered`,
`Released`, `Claimed` (signatures from `src/AfterSignalVaultV2.sol`; topic
hashes computed by a small pure-JS keccak256 in `lib.mjs`, verified against
known vectors in the test).

## Run

```bash
VAULT_ADDRESSES=0xVault1,0xVault2 \
RPC_URL=https://sepolia.base.org \
FROM_BLOCK=12345678 \
node index.mjs
```

| Env               | Default                 | Meaning                                            |
| ----------------- | ----------------------- | -------------------------------------------------- |
| `VAULT_ADDRESSES` | *(empty)*               | Comma-separated vault addresses to index           |
| `RPC_URL`         | `https://sepolia.base.org` | JSON-RPC endpoint                               |
| `FROM_BLOCK`      | latest block at startup | First block to scan (ignored when resuming)        |
| `POLL_MS`         | `15000`                 | Poll interval                                      |
| `PORT`            | `8787`                  | HTTP port                                          |
| `STATE_FILE`      | `./state.json`          | State file (written atomically; resumed on restart)|

## Endpoints

- `GET /state` — full state JSON
- `GET /health` — `{ ok, vaults, lastProcessedBlock, updatedAt }`

Per-vault state: `lastHeartbeat`, `deadline`, `graceEnd`, `released`,
`releasedAt`, `totalEthReleased`, `totalDepositedWei`, `claims`
(beneficiary → total claimed wei), `guardianAttestations`, `guardianVetoes`,
`releaseCancellations`, `lastBlock`, and a `feed` of decoded events (newest
last, capped at 100). Wei amounts are decimal strings.

Re-polling overlapping ranges is safe: the reducer dedupes by
transaction hash + log index, and on restart it resumes from
`lastProcessedBlock` in the existing `state.json`.

## Test

```bash
node test.mjs   # stubbed JSON-RPC fetch; asserts keccak vectors, decoding,
                # reducer lifecycle + dedupe, pollOnce, HTTP endpoints
```

## Limits (it's "lite")

- One `eth_getLogs` call per poll over `[lastBlock, latest]` — fine for
  testnet/demo vault counts; a long `FROM_BLOCK` backfill may hit provider
  range limits (chunking is the obvious next step).
- State is a single JSON file rewritten each poll; no reorg handling beyond
  re-scanning the last block.
- ETH claims/deposits are totalled; token amounts appear in the feed only.
