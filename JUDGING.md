# AfterSignal — Judging criteria mapping

How AfterSignal's features map to what each hackathon evaluates. Written to help judges
find the relevant evidence quickly — and to be explicit about what was built for each
event vs pre-existing. Testnet demos, not audited, no outcomes guaranteed.

## The product in one paragraph

AfterSignal is a dead man's switch inheritance protocol: per-user vaults (CREATE2
factory) holding ETH + ERC-20 tokenized stocks, up to 10 beneficiaries with bps splits,
M-of-N guardians who can attest the owner alive or veto during a grace period,
timelocked config, KYC-claim hash commitments, pull claims + permissionless push, a
Chainlink oracle adapter, and — the core mechanism — a Reactive Smart Contract on Lasna
that watches vault events + Cron100 and fires the release callback itself after deadline
+ grace. v1 proved this live on 2026-12-10 (automatic release of 0.005 ETH + 10 mSTOCK,
zero human transactions, tx
`0x62499578e6a084ebb10efa351c7324b6cb8a0ce4a3f079e0f7e809e0104ab91b`).

## Cross-cutting criteria

| Criterion | Evidence |
|---|---|
| Technical depth | Cross-chain reactive automation (event subscriptions, Cron100, callbacks with on-chain re-validation), CREATE2 factory + registry, M-of-N guardians, grace/veto state machine, timelock, KYC commitments, oracle adapter, reentrancy-safe pull/push claims, inactivity tiers |
| Completeness | Full lifecycle implemented + SDK (viem), indexer-lite, frontend, deploy scripts for Base Sepolia / Arbitrum Sepolia / Lasna, anvil full-flow proof |
| Demo | v1 live release with zero human txs; v2 3-minute scripted demo (demo/VIDEO_SCRIPT.md) incl. guardian veto and beneficiary claim |
| Documentation | README, PITCH, docs/SECURITY.md (threat model + invariants), docs/PORTING.md, ROADMAP |
| Usefulness | Solves stranded-asset inheritance — a real, unsolved problem that grows with tokenized stocks — without a trusted operator |
| Honesty | Testnet/unaudited status, residual risks and limitations stated in README + SECURITY; pre-existing vs new work declared per event below |

## Per hackathon

### Base Stocks Maxxing (Programmable Stock Markets track)
- **Fit:** tokenized-stock succession is a programmable-stock-market primitive: splits,
  conditional release and claims over stock tokens, with oracle-based valuation/premium
  checks.
- **Evidence:** vault + factory on Base Sepolia, MockStock, v1 live automatic release,
  v2 multi-beneficiary splits and claim flow, demo video + post.
- **Pre-existing vs new:** v1 vault/RSC and the live release predate v2; v2 protocol
  (factory, guardians, grace, timelock, KYC, SDK, indexer) is the expansion.

### Gnome Tavern (Gno.land)
- **Fit:** native Gno realm implementation of the same product, using Gno's model
  (realm as factory+registry, pooled ledger, permissionless `Release`) instead of
  porting EVM patterns blindly.
- **Evidence:** `r/aftersignal/vault.gno` multi-vault realm + `vault_test.gno`, demo
  video; docs/PORTING.md maps v2 features onto the realm with effort estimates.
- **Honest scope:** Gno version is single-beneficiary, native-coin only, no automation
  layer (explicit permissionless release) — parity roadmap is documented, not claimed.

### Long Tail: CoinGecko × Solana (Superteam Earn)
- **Fit:** tokenized-stock market data product: live CoinGecko prices for 8 xStocks,
  premium/discount vs underlying, alerts, portfolio valuation — plus a Solana Memo
  heartbeat anchoring the inheritance config on-chain.
- **Evidence:** AfterSignal Watch web app, verified CoinGecko coin IDs, Phantom connect,
  devnet Memo heartbeat txs linked to Explorer, labeled snapshot fallback (never passed
  off as live).
- **Honest scope:** watch/monitoring layer; no custody on Solana. The custody/release
  engine is the Base × Reactive vault; Anchor program design is in docs/PORTING.md.
  Pre-existing AfterSignal declared per rules; Watch was the new feature for this event.

### MasterZ / MiCA-oriented track
- **Fit:** inheritance of tokenized assets under an EU regulatory lens: KYC-claim hash
  commitments bind payouts to off-chain-verified identity without personal data
  on-chain; timelocked config and guardian veto provide consumer-protection-style
  safeguards against wrongful or coerced release.
- **Evidence:** KYC commitment design + claim flow, SECURITY.md discussion of commitment
  weaknesses and GDPR/MiCA limits, oracle premium checks (investor-protection signal for
  tokenized stocks trading away from underlying value).
- **Honest scope:** a hash commitment is not MiCA compliance. Real deployment needs a
  licensed partner and legal review — stated in README/PITCH, not glossed over.

### Arbitrum Open House (online)
- **Fit:** same protocol deployed to Arbitrum Sepolia via dedicated deploy script;
  demonstrates chain-portability of the vault/factory/oracle stack while Reactive
  automation remains the trigger layer.
- **Evidence:** `DeployArbitrumSepolia` script, identical feature set to Base deployment,
  SDK/indexer chain-agnostic by config.
- **Honest scope:** testnet deployment; L2-specific considerations (sequencer uptime for
  oracle staleness) are on the audit checklist, not yet mainnet-proven.

## What we are *not* claiming

- Not audited; not mainnet; mock tokens and mock price feed on testnets.
- Liveness-by-silence is not legal death determination; this complements a will.
- No hackathon result, prize, or partnership is guaranteed or implied.
- Features listed as roadmap/porting (Solana Anchor vault, Gno v2 parity, real
  tokenized-stock integrations) are designs with estimates, not shipped code.

| Reactive depth | 5-RSC fleet, cross-chain activity detection, authorized-sender registry, on-chain reaction/callback counters, load engine (1 tx → ~33 reactive txs), Circuit-bonus evidence format (docs/REACTIVE_FLEET.md) |
