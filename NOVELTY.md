# Novelty layer — beyond the dead man's switch

A plain dead man's switch is a known primitive. AfterSignal v2 layers five
differentiators on top, all driven by Reactive Network event automation.
Implemented = contracts + tests in this repo; Designed = interface/spec ready,
honestly marked.

## 1. Proof-of-life mesh (implemented)
Heartbeat from *anywhere*: cross-chain wallet activity on Base/Arbitrum/
Ethereum (ActivityDetectorReactive callback), guardian attestation quorum,
EIP-191 signed message relayed by anyone (`ProofOfLife.relaySignedHeartbeat`,
nonce+expiry, replay-proof), and voice check-in hash commitment with rotating
single-use secrets (`voiceCheckIn`; biometrics stay off-chain, only hashes
on-chain). Owner never needs to touch the vault chain. The RSC aggregator
resets the timer — liveness is a mesh, not a button.

## 2. Graduated release (implemented)
`GraduatedDistributor`: staged tranches (bps, unlock offsets, claim windows)
instead of all-or-nothing; guardian/owner **challenge period** (dispute window)
halts distribution; expired tranches sweep to a fallback beneficiary. Mirrors
real estate planning (staged inheritance for minors, dispute resolution).

## 3. Encrypted will / letters (implemented registry; threshold crypto off-chain)
`EncryptedWill`: IPFS CID + payload hash committed per beneficiary; decryption
key split into guardian threshold shares (hash-committed, revealed on-chain
only after trigger; unlock at threshold). "Letters to beneficiaries" unlocked
by the same event that releases funds. Share generation/reconstruction
(Shamir) is client-side by design — contracts enforce timing and commitments.

## 4. Portfolio-aware execution (implemented with mock DEX; real router = config)
`PortfolioExecutor`: per-asset policy — transfer tokenized stocks in-kind, or
liquidate via DEX with slippage cap; liquidation auto-skips to in-kind when
the tokenized stock trades beyond a premium band vs underlying (Chainlink
oracle adapter; CoinGecko premium data in the Solana watch layer). Beneficiaries
are never forced to sell into a distorted premium.

## 5. Reactive activity as product (implemented)
Public on-chain counters on every RSC (`reactions`, `callbacksRequested`),
AlertHub totals, emitter totals, dashboard "Reactive activity" panel, load
engine generating thousands of testnet reactive txs (documented load test).
The network *is* the automation layer — usage is the demo.

## Prior-art comparison (design-level, not a legal opinion)

| Capability | Sarcophagus | Safe recovery modules | Inheriti | Keeper-based switches | **AfterSignal v2** |
|---|---|---|---|---|---|
| Core primitive | Dead man's switch + archaeologist network, encrypted payload | Social recovery of Safe signers | Inheritance plans, dead-man switch | Bot/keeper polls deadline | Vault + RSC fleet |
| Automation | Archaeologist incentives | Guardian approvals | Platform/backend | Centralized keeper (liveness risk) | **Reactive Network event-driven, no keepers** |
| Proof of life | Resurrection/rewrap by owner | n/a | Owner check-in | Owner tx on vault chain | **Mesh: any-chain activity, guardians, signed msg, voice hash** |
| Release shape | Payload to recipient | Signer rotation | Plan-based distribution | All-or-nothing | **Graduated tranches + challenge window + splits** |
| Beneficiaries | Single recipient focus | n/a | Multiple heirs | Usually single | **Multi-beneficiary bps splits, KYC-claim hash** |
| Encrypted messages | Core feature (payload) | No | Documents feature | No | **Threshold guardian shares + IPFS letters tied to trigger** |
| Tokenized stocks / premium | No | No | No | No | **In-kind vs liquidate policy, premium-aware** |
| Cross-chain | Ethereum-centric | Safe chains | Multi-chain plans | Single chain | **Base + Arbitrum vaults, Lasna/mainnet RSCs, activity any chain** |
| Public activity metrics | No | No | No | No | **On-chain reaction/callback counters + load engine** |

Honest limits: Sarcophagus/Inheriti are more mature products with audits and
users; AfterSignal v2 is a hackathon-stage protocol (testnet, unaudited).
The novelty claim is the *combination*: Reactive-native automation +
proof-of-life mesh + graduated/challenge release + threshold letters +
premium-aware tokenized-stock execution, with quantified network activity.
