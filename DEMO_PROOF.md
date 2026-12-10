# AfterSignal v2 — local anvil proof (2026-12-10T12:04:19Z)

Full protocol flow on local anvil (chain 31337), MockSystem etched at 0x8888… as Reactive system/proxy stand-in.

- MockSystem etched at 0x8888888888888888888888888888888888888888
- InheritanceReactiveV2: `0x5FbDB2315678afecb367f032d93F642f64180aa3`
- VaultFactory: `0xe7f1725E7734CE288F8367e1Bb143E90bb3F0512`  PriceOracleAdapter: `0xCf7Ed3AccA5a467e9e704C703E8D87F634fB0Fc9`  MockStock: `0xDc64a140Aa3E981100a9becA4E685f962f0cF6C9`
- Vault A (release scenario): `0xB6FB2094151F54Ea657207B8F2Cb483B4cCbe983`
- Vault B (guardian veto scenario): `0x0fD5d1b0f1A4198734214b172F3E420558e37B4B`
- watchVault(0xB6FB2094151F54Ea657207B8F2Cb483B4cCbe983) tx `0x43642e59acc7eff766ef05cfb2c6ffacb8ad1459e143ea53d8fde35362b94c13` deadline=1796904566 graceEnd=1796904686
- watchVault(0x0fD5d1b0f1A4198734214b172F3E420558e37B4B) tx `0x0764220c9a33901c88e22bf6b348bf27b6ceeacc420095ffa9caf19c8034eb51` deadline=1796904570 graceEnd=1796904690
- Vault A deposit 1 ETH tx `0x168b672f469ec4bf95f482684004348ab30672a38c2c7ebe31cf07907aa38f53`
- Mint 100 mSTOCK tx `0xb6a3d732dbf0aedb6d4d66e621355bb8ec5e47de02db39203737bf2ebaa27ff3`
- Approve mSTOCK tx `0xd3dc50478d24422018c4becb7df114ab8455009f985256715bf7ce69e255fe9b`
- Vault A deposit 100 mSTOCK tx `0xc3c4ffa471231d7f797e2b287791c40f17e5587e4f03116fa9c290a9ff9aebbd`
- Vault B deposit 0.5 ETH tx `0x33268deaa04f3ad5225478171cc84d79a58d9f862ffb5e108506a7b1e7e76d33`
- Vault A heartbeat tx `0xe4b09c6786aa21d9c89b096c8428408dec27db6b6a121a8c6bc3d7758c2b407b`
- After 360s silence: Vault A tier=3 (3=Grace)
- Guardian1 veto B tx `0x9a617c9d08361e0faec852b7ffecf8cc18230bde48820e63dd95b96d1a9baab1`
- Guardian2 veto B tx `0xbddd9a1a031ac45f802d534754a6229272926d0b83a8d0b9eeee1e787ea7f2ca` (quorum -> cancelled)
- Vault B tier after veto=0 (0=Safe, release cancelled)
- Vault A triggerRelease tx `0x8ccc3dc5f1956f68057e62bbef7820a32069be97283f939d5c0a53ca8037c995`
- claimable alice: ETH wei=600000000000000000 mSTOCK wei=60000000000000000000
- claimable bob: ETH wei=300000000000000000 mSTOCK wei=30000000000000000000
- claimable carol: ETH wei=100000000000000000 mSTOCK wei=10000000000000000000
- Alice claimAll tx `0x6230b7b316ff4fded133a63c6c2b4c546490698e442105f57ef0ee2773aca8f0`
- Alice mSTOCK balance after claim: 60000000000000000000 (expect 60000000000000000000)
- pushTo(carol) tx `0xf133b098fb03776c0a524b700134d2864ed5cc38cd36cfd3311d682d456177c1`
- Vault B released=false (expect false)

Proof complete: factory -> vaults -> deposits -> heartbeat -> silence -> grace -> guardian veto (B saved) -> release splits 60/30/10 (A) -> pull claim + push verified.
