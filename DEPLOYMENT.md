# AfterSignal v2 — Live deployment (2026-12-10)

Testnet only. Vaults/hub/emitter on **Base Sepolia (84532)**, RSC fleet on
**Reactive Lasna (5318007)**. Deployer `0xf254f79B63EcaAD9B0A4a3A0dD841D239c16b209`.
Orchestrator: `script/deploy-live.mjs` (phases deploy/status/veto/claims).
Explorers: https://sepolia.basescan.org · https://lasna.reactscan.net

## Reactive Lasna — RSC fleet

| Contract | Address | Deploy tx |
|---|---|---|
| InheritanceReactiveV2 (DeadlineWatcher) | `0x5ec81a00e03f5c2770626a98c8ce0ec743616af7` | `0x196f8812d5d387d3ab5beae1a716cd026c471cb5924cd6ab0254d666a5d0afa6` |
| GuardianMirrorReactive | `0xa222a355b3e34e84457c4db1b39455a7c4c42340` | `0xf606c465200d153d98cd5d4b86cd40643532b7601a87c38ff041d147ce4a93f8` |
| ActivityDetectorReactive | `0x3f1d9c24974f263ee7cfdcb077e66297e9391ee5` | `0xfbdce11a43810c07ccc86ebdcec8f6495b617352b39b62eb69a5bf64b1014eb6` |
| PriceWatcherReactive | `0xc19e4f09ef42694f76a1f93672b8e594e77b5f78` | `0x14d209d2e5f276918de656d441308ffbeef3f22cf0788c8f4aaaa3a7eef72459` |
| HeartbeatAggregatorReactive | `0xba3bd7602ac2553d60b03209530c8a90b7f1ec92` | `0x9b09a385ab36f493d67607f3a80003bbb0e59ff6d7e0c12de9c7087bc0022f4a` |

## Base Sepolia

| Contract | Address | Deploy tx |
|---|---|---|
| VaultFactory | `0x8702a5085bb170853f74d232a61591dc0fff7a46` | `0x165b355634c27408f0440e1dbeb48aefc6bff260125793db49f8a0be3fe897a9` |
| AlertHub | `0x4c92451c3f9d278bc0bab7e81175227f80f37f2d` | `0x73556fbb952e80edd6ccd01127114181b66eb4ee876ba15d454de74d65807f00` |
| ActivityEmitter | `0x2965b75cce7ae8844afda98156fa1780ebc469f4` | `0xb03effeea0c013c353af4703f7efa2c9aae34f3404896a5cd9a30c166e6e0db3` |
| PriceOracleAdapter | `0xd2d97cf4a9da018abaefebc1ddd0eb0ed25ef47f` | `0x0187a2e53059ba8e586677d154f762b3fadeb6c412df7db6b5527fa832867f55` |
| MockOracle ETH/USD | `0xd3b15b46867a3dc1a9ba44ff65b28ef2d16a3252` | `0xb189262331c3b24646025cad56afb0a6ba61cc9bbd6b0f59f73791b3a13d8e68` |
| MockStock (mSTOCK) | `0x7af86194a02082d4eb8a8772ebd6ed2973f92f3c` | `0x0d24840cd1ec7116ea515985a4420ba565dd0fa20521c88558110ca11852a3e5` |
| MockUSDC | `0xd68201bad02524293213ce19aafc823c0d17ee04` | `0x16ddee01460d450101fcbde24389de09fe530f3357b6d45dcd0b4d8a24d3467a` |
| ProofOfLife (release vault) | `0x5ceedeb10396b40fb44298358012cb5b8c51d19f` | `0xab9ce3d7863ec7a38ebd2a97ee6561655ecbf6b48fd51a3d263f8f317183c595` |
| EncryptedWill (release vault) | `0x5f4f9545dad5786512cb03fdc5e8580348404342` | `0xe2630950ec40f8ef9f0d940a1e0c9c8e6a05d71440fdd5f9bd4f25e64807654f` |
| Mock price feed 0 ($130 ref) | `0x61473467548b0b6fc271883b7abe1a5bbff0faf1` | `0x21562a5d65a627f8d9dca0081326c46aa23e5d712743671e4fe153a5275aa4c3` |
| Mock price feed 1 ($130 ref) | `0x0f243ed5f0041abdb3dac6ac23f18c69d78d2b98` | `0x4c4544ce46fc47ec7f610665b44c658aac987ac11a1b1ac45fb101dde4bffdad` |
| Mock price feed 2 ($130 ref) | `0x9c97d5655a9c69069bdc7b9d95bb1da303205a63` | `0x0601cbbdcceb024043ded107c0491f06b09011e1c28e7c019cb687ab128a0ee1` |
| Release demo vault (300s inactivity / 120s grace) | `0x1448589C597B0e4D25ceB85917bb0B830a696b62` | `0x716115303a437d342d151c0650b205057c29ccc889ae8935a2806e5f4120a70f` |
| Veto demo vault (120s / 900s grace) | `0x168fA415BBbD380Ec2Bb9c47a824Cd0eA958bd13` | `0xa896207d6a91865e1ccf242d337ef4566e8e1f08e8c78575fdf4ec4efc7011c5` |
| Load vault 0 (1d inactivity) | `0x4bd54C21b7d999093421f3b2064B00ED053deA39` | `0x66c9973ea7edc311db1284f57509d62c0e708d06fb6adeeccced06e939b029c9` |
| Load vault 1 (1d inactivity) | `0x7fcE64D5a1FF99c8d27Ac55f6A67bFE049782186` | `0x2345eb975f7be874c82838f868320d8265e58ab7b67485313a0902f70cb96bca` |
| Load vault 2 (1d inactivity) | `0x6390cBf962563768a1E42024d58E409c6c4D12da` | `0x81a1e90d6238c2cc0bbfe19803ade085fe4362ed979301e0b47d95ef1e0c72db` |
| Load vault 3 (1d inactivity) | `0x7205C3937fa76731E2D8BC2e43C7afEd4DBB39BD` | `0x4e4e207239ab23439c0d597e8cb6deedf4353a5dba63e28a1b631e7b049bfb38` |
| Load vault 4 (1d inactivity) | `0x45a98Adf80C9Be46aab0013BE6d7Acc9baf0E8bB` | `0x58371b1ccc9da2f25ec4ac2c705f1f2d458990ea93489e6f3b32050090561994` |
| Load vault 5 (1d inactivity) | `0xe3eF1E715E8a26332Cf45F58e1416a06E3B905d7` | `0x2bd9d9b8be1f757cc3d3e0a04ec29b9e49dd2997adaa9414a977d3f2fdaabc37` |
| Load vault 6 (1d inactivity) | `0x974BDfBE04867F1ea438729Cb8E4549f5825a345` | `0x1bfa34d89eb36a2e6b917e29542f6656f82a7d81bb38c4d022e079fd9533b743` |
| Load vault 7 (1d inactivity) | `0xdC90786f0023f8B21F733fd84C83322119433726` | `0xed588c278192c1b8c5c84abce712ab767a926518baa2bc024b1a550af2b98cd8` |
| Load vault 8 (1d inactivity) | `0x40b785E80504932022A56AF04D6eEe90c1a78a82` | `0x2b84e6c7fe225836d5ce8d155fad0d120ad9a8e9b2d711851476a99d365a0fc4` |
| Load vault 9 (1d inactivity) | `0x47709064981473E6641528319E12dC9ec459bfAB` | `0xa6936fa025a61c8e9f8dbc42bf2aa5b345e6acf31b35acfdc98ac3849a371259` |

Demo beneficiaries (60/30/10): `0x5F619DA29AD3A8B01483634e7cF919EEEb9c26b6`,
`0x87a442A8944c2fe15C46A7a719c0B8F5f37c8522`, `0x12EF1F10429f99950F0585ed7B8E5E1635dA931B`.
Guardians (2-of-3 with emitter): `0x8C6Cc454b632d4ef7D7360eF2732e66D28C70Ba5`,
`0x14aF7511975dA1A431045c7f8e947e95e1FD94bE`.

## Live flow — verified on-chain

1. **Deposit + heartbeat** (release vault): ETH deposit tx `0x1099b21fe26ab668e327f9052076b219ffe469c9773a47b77f67fff33606f136`,
   10 mSTOCK deposit tx `0x78507ad9dca1842f5f1fa00ff68532a1bb065209392ab57d9adfc621ae436784`,
   heartbeat tx `0x8cc2cdda60d2d9431362d76e1d1a649fa35162c5dc032e0c851c8631f9b43356`.
   Deadline 1796905667, grace end 1796905787 (unix).
2. **Guardian veto** (veto vault, during grace): guardian1 tx `0x0f54bdfb91459252076f2dce61167dc8085cb0f193d73b2ac494f386896132c5`,
   guardian2 tx `0x0ee4284b9663ea9a971aba49a5f8e842dfb2683416631450a61bfc4b069392db` → 2-of-3 quorum, `ReleaseCancelled`,
   deadline restarted. Vault not released.
3. **Automatic release** (release vault): after 300s silence + 120s grace, Cron100 tick →
   DeadlineWatcher callback → vault `released=true`, `reactiveCallbacksReceived=1`.
   **Release callback tx (Base Sepolia): `0x1afc5b718bd031d11ef4d56187934bf23cf8cc9892a51f7bd66f260ebb3b5c4d`**
   (block 69919984). Zero human transactions for the release itself.
4. **Claims 60/30/10** of 0.0008 ETH + 10 mSTOCK: push ETH txs
   `0x6122b956d848bd58cf9ada0f9b460a9f863bb0ffc36603b0c0622f2cd34e2938`, `0xd151408c56fde7457635c606ba4313d7d00dfedd89bdc643d865a890e2b512f8`, `0xcb4eca8177ad676ca82fcd2d4d5e6ae63e27ee004164138b79c2c901bea5a44c`;
   token claim txs `0xaf9673db21475ed3056346b477b3259df6f879ea3c65aae4e2978d636917f203`,
   `0x5bbd9d8e7e6ec0dee80603085ce956223a1cb9f2a5b435b12b4091a4e8fb79d7`, `0x39fd8546f41e79654607eadb3549d89671c20b54863bbd3ccfefec8f5975b6ab`.
   Beneficiary balances verified: 6/3/1 mSTOCK + ETH shares.
5. Primary RSC paused after the demo to stop Cron100 balance drain
   (tx `0x2999f8d11cb1ba6104e24fc497b938f84b032c859ff05df2d0e34a78b3c5a7a0`);
   unpause with `setPaused(false)` before the next demo run.

## Load test — honest numbers (documented load test, NOT organic usage)

`ActivityEmitter.megaBatch` ×3 (10 vaults + 3 feeds) + `batchPriceUpdate` ×2.
Origin txs: `0x77332e3844ecf3f40f347fe5d466f36acacbb0efb2f3f6e33b0b27247f1e7d22`,
`0x6c0aeecd58e83327a4869fcdfba370326bd9e67e6b9ab9ddd00ceafbb8b1f7e4`,
`0x0ba442db1230a930303d081548b2c47b760c54bf625a1df8a4e671f7bc5fec44`,
`0xc3519f8f1d31bf6448fa0a4df87e2ed5961bbde11a2af0ef5ac7770267f131f2`,
`0x84e154ed21936d7bad259589999ba1da7c7773222c215bd761d47c92038909db`.

On-chain counters at last check (2026-12-10 ~13:41 CET):

| RSC | reactions | callbacksRequested |
|---|---|---|
| DeadlineWatcher | 14 | 1 (the release) |
| GuardianMirror | 28 | 28 |
| ActivityDetector | 11 | 11 |
| PriceWatcher | 15 | 15 |
| HeartbeatAggregator | 28 | 28 |
| **Total** | **96 reactive txs** | **83 callbacks** |

AlertHub `totalAlerts=71`; emitter `totalBatches=5`, `totalEventsEmitted=75`.
Verify: reactscan contract pages above + `node script/deploy-live.mjs status`.

### Measured reaction cost — why thousands need funding

Lasna gas price is fixed at 100 gwei and each `react()` + callback request
costs **≈0.013–0.016 lREACT** (measured from RSC balance deltas; debt accrues
on the system contract when an RSC balance runs dry — `coverDebt()` settles it).
One mega-batch (25 fleet reactions) costs ≈0.42 lREACT. **2,000 reactions ≈
26–32 lREACT ≈ 0.26–0.32 Sepolia ETH** via the Reactive faucet
(1 Sepolia ETH → 100 lREACT). The deployer started this run with 0.96 lREACT;
top-ups converted 0.015 Base Sepolia ETH → 1.5 lREACT. Remaining balances are
near zero on Base Sepolia and ~0.02 lREACT deployer-side on Lasna, so the
thousands-scale run is **funding-blocked, not code-blocked**: the load script
is resumable (`script/load-test.mjs`, state in `script/.load-state.json`) and
each additional 0.1 Sepolia ETH buys ≈750 more reactions.

## Notes

- `foundry.toml` uses `optimizer_runs = 1`: at 200 runs `VaultFactory` runtime
  was 24,579 B (over the EIP-170 limit of 24,576 B); at 1 run it is 24,024 B.
  Full suite re-verified: **110/110 tests pass**.
- Lasna rejects EIP-1559 transactions; the orchestrator sends legacy txs at
  100 gwei gas price on Lasna.
- Callback-fee funding: AlertHub holds ~0.00295 ETH; vaults were created with
  small fee balances. Top up hub/vaults before large callback runs.
