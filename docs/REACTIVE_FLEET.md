# Reactive fleet — the core engine

AfterSignal is the inheritance protocol powered end-to-end by Reactive
Network: no keepers, no bots, pure event-driven automation across chains.
Every vault action emits an origin event; RSCs on Reactive Lasna (testnet) /
Reactive mainnet (1597) react and call back. Counters on every RSC
(`reactions`, `callbacksRequested`) make usage measurable on-chain.

## Fleet

| RSC | Subscribes to | Reaction | Callback |
|---|---|---|---|
| **DeadlineWatcher** (`InheritanceReactiveV2`) | Vault liveness events (Heartbeat/Deposited/Withdrawn/Configured/ReleaseCancelled/Released) for up to 100 vaults + Cron100 | Mirrors deadline+graceEnd per vault; heartbeat/veto cancels pending release | `vault.release(sender, observedDeadline)` after grace |
| **GuardianMirrorReactive** | `GuardianAttested` / `GuardianVetoed` / `ReleaseCancelled` | Mirrors guardian signals per vault | `AlertHub.receiveAlert` kinds 1/2/5 |
| **ActivityDetectorReactive** | Any event from owner activity contracts on Base / Arbitrum / Ethereum (origin chains) | "Alive on any chain = alive everywhere" | `vault.reactiveHeartbeat(sender)` |
| **PriceWatcherReactive** | Chainlink `AnswerUpdated` on tokenized-stock feeds | Premium/deviation vs reference beyond band | `AlertHub` kind 3 (alert-only, no custody) |
| **HeartbeatAggregatorReactive** | `Heartbeat` from all owner vaults | Single aggregated liveness stream per owner | `AlertHub` kind 4 |

Destination side: `AlertHub` (alert sink, authorized fleet senders only) and
vaults with an **authorized reactive sender registry**
(`setAuthorizedReactiveSender`) so each fleet RSC can callback safely;
unauthorized senders revert. Vault counter: `reactiveCallbacksReceived`.

## Cross-chain topology

- **Testnet (now):** vaults on Base Sepolia (84532) *and* Arbitrum Sepolia
  (421614), both driven by Lasna RSCs (5318007). Callback proxies: Base
  Sepolia `0x476F44b11F5C942c58f4c8E3d0300E5710743585`; Arbitrum Sepolia proxy
  to confirm from Reactive docs at deploy time. One DeadlineWatcher instance
  per destination chain (immutable `destinationChainId`).
- **Mainnet path:** Reactive mainnet 1597 → Base One (8453, proxy
  `0xCc780DdE33f56f55dE778D42c930959374a4a068`) and Arbitrum One (42161,
  proxy `0xaee8d2deBaB5bE353bfec167C58a549923892e11`). Same contracts; fund
  RSCs with REACT, vaults/hub with destination ETH for callback fees.
  Mainnet activity volume is a funding decision, never a default.

## Quantified activity

- Unit proof (`test/Fleet.t.sol::testFleetDozensOfReactions`): 48 origin
  events → 48 reactions → 48 callbacks requested, asserted on-chain counters.
- Load engine (`ActivityEmitter` + `script/load-test.mjs`, docs/LOAD_TEST.md):
  1 mega-batch origin tx (10 vaults + 3 feeds) → 33 reactive txs + 23
  callbacks; 100 batches ≈ 3,300 reactive txs. Documented load test, never
  claimed as organic usage.
- Dashboard "Reactive activity" panel surfaces the counters.

## Reactive Circuit bonus — evidence format

For any hackathon win with Reactive integration, file within **two weeks of
results** with, per claim:
1. Reactive tx hash(es) on Lasna/mainnet (reactscan link) showing the RSC
   reaction to an origin event.
2. Resulting callback tx hash on the destination chain (explorer link).
3. RSC + vault contract addresses, public repo link, demo video link.
4. Prize announcement link + amount (bonus = 10–30% in REACT on cash prize).
Keep a running evidence log during demo runs: origin tx → reactive tx →
callback tx triples, exactly as printed by the load script + reactscan.
