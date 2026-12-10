# AfterSignal v2 — 3-minute demo video script

**Format:** screen recording with voiceover. **Total runtime:** 3:00.
**Setup before recording:** frontend served locally, wallet connected to Base Sepolia with
test ETH, a second browser profile/wallet for the beneficiary, Lasna + Base Sepolia
explorer tabs open, vault pre-created with a **short demo interval** (e.g. 60s inactivity
+ 60s grace) so the full cycle fits the video, MockStock/MockUSDC balances ready. Record
a backup take of the release moment in advance (see Fallback).

| Time | Shot | Narration |
|---|---|---|
| 0:00–0:15 | Title card → frontend home, status tier badge visible | "If you died tonight, who could open your wallet? For most people: nobody. AfterSignal is a dead man's switch for ETH and tokenized stocks — and it triggers itself." |
| 0:15–0:40 | Create vault via factory UI: 2 beneficiaries, 60/40 split, guardian added, interval + grace set; show CREATE2 address + registry entry | "I create my vault through the factory — deterministic address, registered on-chain. Two heirs, sixty-forty split, one guardian, and for this demo a sixty-second inactivity timer with a sixty-second grace period. In real life you'd set months." |
| 0:40–1:00 | Deposit ETH + MockStock; oracle valuation panel updates | "I deposit ETH and tokenized stock. The Chainlink oracle adapter values the portfolio and flags any premium on the tokenized shares." |
| 1:00–1:20 | Heartbeat click; tier goes Warning → Safe; show activity-hook note + guardian attest button | "While I'm alive, a heartbeat resets the clock — or my normal on-chain activity through an authorized hook, or a guardian quorum attesting I'm alive." |
| 1:20–1:45 | Stop heartbeating. Tier: Safe → Watch → Warning → **Grace**. Guardian veto click; tier resets to Safe. Then let it run again into Grace | "Now I go silent. Notice: at the deadline nothing is released — we enter the grace period. My guardian can veto, like this, and the release is cancelled. This time, nobody vetoes…" |
| 1:45–2:15 | Grace expires; cut to Lasna explorer: RSC Cron100 tick + callback request; cut to Base Sepolia: release tx lands. **No wallet popup, no human tx** | "…grace expires, and the Reactive Smart Contract on Lasna — which has been watching the vault's events and the clock — fires the release callback itself. No keeper bot, no executor, no human transaction. The vault re-checks every condition on-chain before releasing." |
| 2:15–2:40 | Switch to beneficiary wallet; claim 60% share (ETH + MockStock); show second heir's share still claimable; mention push fallback + KYC commitment | "Each heir claims their own share — pull payment, so one absent heir blocks nobody, and anyone can push a share to an heir who never shows up. Claims can also be bound to a KYC hash commitment for MiCA-style identity checks, without personal data on-chain." |
| 2:40–3:00 | Architecture diagram (README mermaid) → v1 live tx on explorer → closing card with repo + "testnet, not audited" | "This isn't a mockup: v1 already released live on Base Sepolia and Reactive Lasna with zero human transactions, and the same product runs as a Solana watch layer and a Gno realm. AfterSignal v2 — your assets reach the people you chose, even if you can't press the button. Testnet demo, not audited; code and docs in the repo." |

## Production notes

- Keep the tier badge (Safe/Watch/Warning/Grace/Releasable) on screen during 1:20–2:15 —
  it's the visual story of the product.
- Zoom the explorer tx hash at 2:15 and 2:40 so judges can verify; paste full hashes and
  contract addresses in the video description.
- Captions on; narration pace ~150 wpm fits the timings above.
- State "testnet demo, not audited" out loud and on the closing card — honest framing.

## Fallback if the live tx is slow

Cross-chain callbacks can take longer than a video slot. In order of preference:

1. **Pre-recorded release take:** record the grace-expiry → callback → release sequence
   once before the final take; if the live callback exceeds ~30s, cut to that take and
   say "recorded minutes earlier, same contracts" in narration/description. Never fake a
   tx — the hash on screen must be real and verifiable.
2. **v1 proof cutaway:** show the actual v1 automatic release tx
   (`0x62499578e6a084ebb10efa351c7324b6cb8a0ce4a3f079e0f7e809e0104ab91b`, 0.005 ETH +
   10 mSTOCK, zero human txs) on the explorer while the v2 callback confirms, then cut
   back to the landed v2 release and the claim.
3. **Anvil full-flow:** if testnets are down entirely, run the local anvil full-flow proof
   on camera (create → deposit → silence → grace → release → claim) and label it clearly
   as a local run, with the live v1 tx as the on-chain evidence.
4. **Time compression:** speed up only the waiting segments (heartbeat countdown, grace),
   with an on-screen "×4" indicator; never compress or edit the transaction confirmations.
