# AfterSignal — Roadmap

Honest sequencing: prove safety before custody, custody before scale. Dates are targets,
not commitments; nothing here is a promise of mainnet launch, prizes, or partnerships.

## Done

- [x] **v1 live proof (2026-12-10):** vault on Base Sepolia + RSC on Reactive Lasna;
  automatic release of 0.005 ETH + 10 mSTOCK after demo inactivity, zero human
  transactions (tx `0x62499578e6a084ebb10efa351c7324b6cb8a0ce4a3f079e0f7e809e0104ab91b`).
- [x] **Solana watch layer:** AfterSignal Watch — CoinGecko tokenized-stock premium
  tracker, alerts, Phantom + Memo-program heartbeat on devnet.
- [x] **Gno realm:** multi-vault dead man's switch with permissionless `Release` + tests.
- [x] **v2 protocol (testnet):** CREATE2 factory + registry + separated protocol fee,
  multi-beneficiary bps splits, grace period, M-of-N guardians (attest/veto), activity
  hooks, timelocked config, owner pause (never blocks claims), pull claims +
  permissionless push, KYC-claim hash commitments, Chainlink oracle adapter (+ mock),
  inactivity tiers, TypeScript SDK (viem), indexer-lite, frontend, deploy scripts for
  Base Sepolia / Arbitrum Sepolia / Lasna, anvil full-flow proof.

## Next: hardening (before any real value)

- [ ] Slither run + triage; Foundry invariant/fuzz campaign over the SECURITY.md
  invariant list (heartbeat/veto/attest/release/claim interleavings).
- [ ] Fork tests vs real Chainlink feeds; L2 sequencer-uptime + staleness handling.
- [ ] Token policy: allowlist + balance-delta accounting decision for fee-on-transfer;
  issuer freeze/blacklist behavior for real tokenized stocks.
- [ ] Independent professional audit; bug bounty; capped mainnet pilot (per-vault limits,
  long grace defaults) only after audit findings are resolved.
- [ ] Guardian/heir notification service (email/Telegram/push via indexer-lite events) —
  a veto nobody hears about is no veto at all.
- [ ] Key-recovery UX guidance: guardian selection, interval/grace defaults by use case,
  "test your switch" drills with tiny amounts.

## Then: product expansion

- [ ] Real tokenized-stock integrations (issuer partnerships; premium checks against live
  oracle feeds; corporate-action handling — splits/dividends — with issuers).
- [ ] MiCA/KYC partner integration: licensed identity provider issuing claim credentials
  bound to the on-chain hash commitment; legal review of inheritance/tax treatment per
  jurisdiction; optional legal-wrapper (will/trust) partnerships.
- [ ] Wallet integrations: heartbeat as a wallet-native feature; activity hooks for major
  DeFi protocols so normal usage keeps the switch fed.
- [ ] Guardian marketplace/reputation: professional guardians (law firms, custodians)
  as M-of-N members alongside family.
- [ ] Fee model validation: protocol fee parameters, keeper bounties for push/release
  cranking, RSC funding sustainability.

## Cross-chain parity (see docs/PORTING.md for estimates)

- [ ] **Gno v2 parity:** splits + claimable ledger, grace, guardians, pause, timelock,
  KYC hash, fee ledger (~1 week); GRC20 support when standard matures on target network.
- [ ] **Solana Anchor vault:** PDA vaults, SPL custody, guardians, grace, claims, Pyth
  valuation; wire AfterSignal Watch UI to the program; keeper/crank incentives
  (~2–3 weeks to testnet parity).
- [ ] Additional EVM deployments where tokenized stocks actually trade, driven by issuer
  presence rather than chain count.

## Explicitly not planned / out of scope

- Custodial key holding or seed-phrase escrow — defeats the product's purpose.
- Legal death determination; AfterSignal measures on-chain silence and complements,
  never replaces, a will and legal advice.
- Rebasing/fee-on-transfer token support until accounting is proven safe for them.
- Mainnet launch before audit, regardless of hackathon outcomes.
