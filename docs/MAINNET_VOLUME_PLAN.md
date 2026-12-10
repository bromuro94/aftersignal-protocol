# AfterSignal — Reactive Network Mainnet Volume Plan

Research date: **2026-12-10**. Budget assumed: **500,000 REACT** (Ivan's stated budget; nothing spent or moved by this research).
Sources: official docs dev.reactive.network (Economy, Origins & Destinations, Token Portal, Reactive Contracts — crawled 2026-12-10), live read-only RPC queries to Reactive mainnet / Base / Arbitrum / Ethereum on 2026-12-10, market trackers cited below. All fee parameters are owner-changeable on-chain; re-query before any spend.

## TL;DR

- A reactive transaction costs roughly **0.012–0.020 REACT** at current mainnet parameters (lean `react()`), dominated by a fixed 100,000-gas surcharge.
- 500,000 REACT therefore funds roughly **25–42 million reactive transactions** in total.
- Sustainable rates from the REACT budget alone: **~1.1M/day for 30 days, ~370k/day for 90 days, ~91k/day for 365 days** (at 0.015 REACT/tx).
- "Millions per day" is arithmetically possible for about a month; "millions per day for 40 years" is not (would need ~220M REACT at current fees, 440x the budget — before destination-chain ETH).
- The real constraints are not REACT: they are **destination callback ETH** (Base is cheapest), **validator delivery capacity** (network is currently near-idle, ~1 tx/block), and **legitimacy** — volume must be real protocol activity, disclosed as such, or it reads as spam/wash activity to judges, the Reactive team, and grant reviewers.
- Recommended posture: **10k–100k reactive txs/day of genuine protocol activity** (heartbeats, guardian attestations, price/premium watches, cron deadline checks), callbacks only where they do real work. That stretches 500k REACT for ~1–9 years and is defensible everywhere.

## 1. Mainnet parameters (verified live, 2026-12-10)

| Parameter | Value | Source |
|---|---|---|
| Chain | Reactive Mainnet, chain ID **1597**, RPC `https://mainnet-rpc.rnk.dev/`, explorer reactscan.net | dev.reactive.network/reactive-mainnet |
| System contract | `0x8888888888888888888888888888888888888888` (mainnet + Lasna) | docs |
| Block base fee / gas price | **100 gwei REACT** (100,000,000,000 wei), flat in sampled blocks | live RPC `eth_gasPrice`, block headers |
| Block time | ~0.8–1 s (86,400 blocks ≈ 19.0 h in sample); gas limit 200M/block | live RPC |
| Current load | ~1 tx/block, ~22.7k gas/block baseline — network near-idle | live RPC sample, blocks ~12.028M |
| Fee coefficient `_gasPriceCoeffPer1000` | **1000** (C = 1.0) | live `cast call` on system contract |
| Surcharge `_extraGas` | **100,000 gas** | live `cast call` |
| Payment budget `_maxChargeGas` | 50,000 gas | live `cast call` |
| Reactive tx gas cap | 900,000 gas | docs/economy |
| Callback gas limit minimum | 100,000 gas (below = ignored) | docs/economy |

Fee formula (docs/economy): `fee = p_base * C * (g_used + K)` where `p_base` = max(tx.gasprice, block.basefee), `C` = coefficient/1000, `K` = `_extraGas`. Charged after execution; **a reverting `react()` or failing callback is still charged in full**. Per current docs the fee goes to `tx.origin` (the validator that posted/delivered it) as a kickback; an older Reactive blog post describes fees as burned — treat the current Economy doc as authoritative and do not claim burn in pitches without re-verifying.

## 2. Cost per reactive transaction

At p_base = 100 gwei, C = 1, K = 100,000:

| `react()` gas used | Fee per reactive tx |
|---|---|
| 20,000 (lean mirror/counter) | **0.012 REACT** |
| 50,000 (typical fleet logic) | **0.015 REACT** |
| 100,000 (heavier logic) | 0.020 REACT |
| 200,000 | 0.030 REACT |

Design implication: keep `react()` lean (early-exit filters must return, not revert — reverts are billed too). The 100k surcharge means micro-optimizing below ~20k gas has diminishing returns; the lever that matters is **events per useful outcome**, not gas shaving.

Ordinary transactions on Reactive (deploy, subscribe, depositTo, coverDebt) pay standard gas at 100 gwei: 21k gas = 0.0021 REACT; 500k gas = 0.05 REACT; a 2M-gas deploy = 0.2 REACT. Negligible vs the budget.

**Subscriptions:** no documented recurring subscription rent. `SYSTEM.subscribe(...)` is an ordinary tx (est. 50–100k gas ≈ 0.005–0.01 REACT each, estimate — measure at deploy). You pay per delivered event/tick, not per subscription. Duplicate subscriptions bill twice; track them client-side (they live in the node, not readable on-chain).

**Cron ticks** bill every tick whether or not `react()` does anything (docs). Per RSC per day at 0.012–0.015 REACT/tick:

| Cron | Interval | Ticks/day | REACT/day/RSC |
|---|---|---|---|
| Cron1 | ~1 s | 86,400 | 1,037–1,296 |
| Cron10 | ~10 s | 8,640 | 104–130 |
| Cron100 | ~2 min | 720 | 8.6–10.8 |
| Cron1000 | ~17 min | 72 | 0.86–1.08 |
| Cron10000 | ~3 h | 8 | 0.10–0.12 |

AfterSignal deadline watching should use **Cron100** (720 ticks/day ≈ 9–11 REACT/day per watcher RSC; one watcher can mirror up to ~100 vaults, so cron cost per vault is trivial). Never Cron1 in production.

## 3. RSC funding / debt mechanics (coverDebt)

Three numbers per contract (docs/economy): **balance** (contract's own funds), **reserves** (prepaid credit held by system contract / callback proxy), **debt** (fees owed). Charges consume reserves first; deposits clear debt before adding reserves; a contract never holds both.

- **Any debt > 0 blocks execution entirely**: system contract stops calling `react()` (BlacklistContract event), callback proxy reverts `InDebt`. It goes quiet, it does not fail loudly — monitoring reserves/debt is mandatory.
- Funding routes: (1) `depositTo(contract)` on the system contract — credits reserves, settles debt first, no cooperation needed from target, safest revival route; (2) direct transfer to the contract + `pay()` auto-settlement during charging (AbstractPayer), or manual `coverDebt()` wrapper if exposed. A direct transfer alone settles nothing and can strand funds in an indebted contract without a coverDebt wrapper.
- Same mechanics on destination chains against the callback proxy, paid in **destination native token (ETH on Base/Arbitrum/Ethereum), never REACT**.
- Operational rule for the volume plan: fund RSC **reserves** via `depositTo()` in tranches (e.g. 30 days of projected burn at a time), alert at <7 days of reserves, expose public `coverDebt()` on every fleet contract.

## 4. Callback costs (destination ETH)

Callback proxies (current docs, Origins & Destinations; note legacy docs list different addresses — verify against current page before deploying, proxy address is immutable in callback contracts):

| Destination | Chain ID | Callback proxy | Coeff | `_extraGas` | Gas price read 2026-12-10 |
|---|---|---|---|---|---|
| Base | 8453 | `0xCc780DdE33f56f55dE778D42c930959374a4a068` | 1100 (C=1.1) | 80,000 | 0.006 gwei (base fee 0.005) |
| Arbitrum One | 42161 | `0xaee8d2deBaB5bE353bfec167C58a549923892e11` | 1100 | 80,000 | 0.0202 gwei |
| Ethereum | 1 | `0xFCE1F192F489c988392aBC16E91e359d540d94Fe` | 1100 | 150,000 | 0.0793 gwei |

Proxy parameters read live via `cast call` 2026-12-10. Callback fee = `p_base * 1.1 * (g_used + 80,000)` on Base/Arbitrum, charged to the **recipient** contract.

| Callback execution gas | Base ETH/callback | Arbitrum ETH/callback | Base ETH/day @100k callbacks | Base ETH/day @1M callbacks |
|---|---|---|---|---|
| 30,000 | 0.00000073 | 0.00000245 | 0.073 | 0.73 |
| 80,000 | 0.00000106 | 0.00000356 | 0.106 | 1.06 |
| 150,000 | 0.00000152 | 0.00000512 | 0.152 | 1.52 |

Arbitrum figures exclude any L1 data-fee component not captured in the sampled gas price; treat as lower bounds. Ethereum callbacks are ~20x Base — avoid for volume.

**Origin event cost** (batch emitter on Base, measured in v2 load test): ~31.8k gas/vault heartbeat, ~44k origin gas per reactive tx via megaBatch. At Base 0.006 gwei that is ~0.00000026 ETH per event; 100k events/day ≈ 0.026 ETH/day. Origin gas is not the bottleneck: Base capacity is 40M gas/2s block; even 1M events/day ≈ 0.51M origin gas/s (~2.5% of capacity). Callback delivery at 1M/day ≈ 11.6 tx/s and ~7.5% of Base gas capacity — technically feasible, but it makes AfterSignal a visible share of Base and of Reactive validator work; see legitimacy section.

Key ratio: **not every reaction needs a callback.** Mirroring, aggregation, counters and price-watch evaluations are reaction-only (REACT cost only). Callbacks should fire only for real state changes on destination chains (heartbeat extension, release, alert hub updates at meaningful thresholds). A 10:1 reaction:callback ratio cuts ETH burn by 10x at equal reactive volume.

## 5. What 500,000 REACT buys

At 0.015 REACT/reactive tx (50k-gas `react()`): **33.3M reactive txs total**.

| Horizon | Sustainable reactive txs/day | REACT/day | Plus Base ETH/day if 1 callback per 10 reactions (80k-gas callbacks) | Plus Base ETH/day if 1 callback per reaction |
|---|---|---|---|---|
| 30 days | ~1,111,000 | 16,667 | ~0.12 | ~1.17 |
| 90 days | ~370,000 | 5,556 | ~0.04 | ~0.39 |
| 365 days | ~91,000 | 1,370 | ~0.01 | ~0.10 |
| 40 years | ~2,280 | 34 | ~0.0002 | ~0.0024 |

Sensitivity: at 0.012 REACT/tx multiply rates by 1.25; at 0.020 multiply by 0.75. If base fee or coefficient rises (both owner/protocol-controlled; base fee sampled flat at 100 gwei — congestion pricing behaviour under load is **unknown** and is the biggest uncertainty in this plan), costs scale linearly.

Reference points:
- 1M reactive txs/day burns ~15,000 REACT/day → budget lasts **~33 days**, plus ~0.7–1.5 ETH/day on Base if every reaction callbacks.
- 100k/day burns ~1,500 REACT/day → **~333 days**.
- 10k/day burns ~150 REACT/day → **~9.1 years**.
- Market context: REACT ≈ **$0.00122** on 2026-12-10 (CoinPaprika; other trackers $0.00118–0.00127), mcap ~$0.38M–1.4M depending on circulating-supply basis (304–319M vs 1.12B of 2.4B max — supply figures conflict across trackers, as noted in earlier research), 24h volume ~$57–94k. 500k REACT ≈ **~$610** at that price. Liquidity is thin: acquiring or exiting 500k REACT (~0.8% of a day's volume in token terms is fine, but order-book depth is unverified) should be done patiently; price impact is a real risk in both directions. Sources: coinpaprika.com/coin/react-reactive-network, chainregistry.net/coins/reactive-network, crypheat.com/c/reactive-network (all read 2026-12-10).

## 6. Bridge routes (getting REACT native on Reactive)

Official Token Portal (portal.reactive.network, docs/token-portal): **Swap** moves REACT between native (Reactive) and wrapped ERC-20 on **Ethereum** (`0x817162975186d4D53dBF5a7377dd45376e2D2fc5`) or **Base** (`0xeDAcC73AE9f73235934f72a43388404E4a2C4A24`).

- Ethereum route bridge: Reactive side `0x1aa8615D92e0F5b65Bf02939C116db3AA654D38A`, Ethereum side `0x42458259d5c85fB2bf117f197f1Fef8C3b7dCBfe`.
- Base route bridge: Reactive side `0xCAe30c6Ca71E830bE6370d110758e76fB9e44D9B`, Base side `0xe68eAD313A33A78E0B00e25aE22800D4455cd5C8`.
- To Reactive: two txs (approve + bridge) plus a delivery fee in ETH shown by the portal ("Bridge cost"); completes after 2 destination confirmations. From Reactive: single tx.
- Mainnet origins/destinations must not mix with testnets. No Arbitrum bridge route for REACT is documented — fund RSCs via Ethereum/Base route; Arbitrum is a callback destination only.
- Verify every address against the docs table before sending; tokens at other addresses are not REACT.

## 7. Legitimate activity design (what the volume should be)

Volume that is real protocol work, each event traceable to a user-meaningful action:

1. **Proof-of-life mesh heartbeats** — owner activity events from Base/Arbitrum/Ethereum (transfers, swaps, signed check-ins) mirrored by ActivityDetector; each resets vault timers via callback only when it actually extends a deadline.
2. **Guardian attestations** — M-of-N guardian sign-offs and vetoes, mirrored by GuardianMirror.
3. **Price/premium watches** — tokenized-stock premium bands evaluated per oracle update; callback only on band crossing (alert/release-policy), reactions otherwise.
4. **Cron deadline checks** — one Cron100 watcher per ~100 vaults; callback only on expiry+grace.
5. **Graduated release tranches** — claim-window openings, challenge periods, sweeps.
6. **Load tests** — explicitly labeled, time-boxed, announced (as in docs/LOAD_TEST.md), used for hackathon demos and capacity proof, not disguised as organic usage.

Scaling honestly: 10k reactions/day ≈ 1,000 active vaults heartbeating ~10x/day across chains, or 100 vaults + price watches on 50 assets updating every ~7 minutes. 100k/day needs either ~10k vaults or high-frequency price/premium monitoring — present it as monitoring infrastructure, not fake users. Counters (`reactions()`, `callbacksRequested()`) and reactscan listings are the public evidence; publish the methodology alongside the numbers.

## 8. Spam / reputation risks

- **Network rules:** no published anti-spam rate limit was found in docs, but the system contract supports blacklisting (debt-based today; owner can change fee parameters). A single actor going from ~1 tx/block network-wide to 11.6 tx/s sustained will be noticed by the 5-validator set; expect questions, possible parameter changes (base fee/coefficient), or throttling. Coordinate with the Reactive team before any >100k/day mainnet run — framing it as a flagship integration/load partnership is both safer and better marketing.
- **Judge/grant perception:** undisclosed self-generated volume presented as adoption is wash activity; if discovered (it is all on-chain and attributable), it damages hackathon, grant and Reactive Circuit credibility far more than the volume helps. Disclosed load tests + real protocol counters have the opposite effect.
- **Market:** burning through 500k REACT in fees at ~$610 total value is cheap; but if fees accrue to validators rather than burning, volume does not create deflationary pressure to cite in pitches. Do not claim burn.
- **Destination chains:** 1M callbacks/day on Base is ~7.5% of gas capacity and 11.6 tx/s of validator-posted txs; recipient contracts must stay funded or callbacks stop (InDebt) while reactions keep billing.
- **Failure billing:** reverting `react()`/callbacks are charged in full — a bug at 100k/day volume burns budget 100k times a day. Rate-limit, circuit-breaker (pause), and reserve alerts are prerequisites, all present or planned in v2.

## 9. Recommended plan

1. **Phase 0 (now):** testnet Lasna load proof (thousands of txs, counters, video) for hackathons. Cost: faucet funds only.
2. **Phase 1 (mainnet pilot):** deploy fleet + factory on Base + Reactive mainnet; fund RSC reserves with ~5,000 REACT (~333k reactions); run **1k–10k reactions/day** of real demo-vault + price-watch activity for 30 days; measure actual `g_used`, base-fee behaviour, callback delivery latency. Cost ≈ 150 REACT/day max + ~0.01 ETH/day.
3. **Phase 2 (scale):** if pilot is clean and Reactive team is aware/supportive, scale to **50k–100k/day** tied to vault count and monitored assets; budget runway ~1 year at 90k/day. Publish live counters + methodology.
4. **Phase 3 (burst):** time-boxed, announced load bursts (e.g. 1M reactions in a day during a launch/hackathon final) only with team coordination and ETH pre-funded on Base (~1–1.5 ETH if callback-heavy, ~0.15 ETH at 10:1 ratio).
5. Keep ≥20% of the 500k REACT unallocated as reserve for fee-parameter changes; re-query `_gasPriceCoeffPer1000`, `_extraGas`, base fee and proxy parameters before each phase.

## Uncertainties

- Base-fee dynamics under load (sampled flat 100 gwei on an idle network; EIP-1559-style adjustment, if any, unverified).
- Validator delivery throughput/latency at >10 reactive txs/s sustained; no published SLA or rate limit found.
- Exact `g_used` per fleet `react()` on mainnet (testnet/anvil estimates used; surcharge dominates anyway).
- Arbitrum callback true cost incl. L1 data fees.
- REACT price/liquidity and circulating-supply basis (trackers conflict: ~0.31B vs ~1.12B).
- Whether fees burn or accrue to validators (current docs: validator kickback; older blog: burn).
- Legacy vs current callback proxy addresses differ in docs; current Origins & Destinations page used here — re-verify at deploy time.
