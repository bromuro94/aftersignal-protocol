// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {AfterSignalVaultV2} from "../src/AfterSignalVaultV2.sol";
import {ProofOfLife, GraduatedDistributor, EncryptedWill, PortfolioExecutor, MockDEX} from "../src/Novelty.sol";
import {MockStock, MockUSDC} from "../src/Mocks.sol";
import {PriceOracleAdapter, MockOracle} from "../src/PriceOracle.sol";
import {MockSystem} from "./MockSystem.sol";

contract NoveltyTest is Test {
    address internal constant SYSTEM_ADDR = 0x8888888888888888888888888888888888888888;
    AfterSignalVaultV2 internal vault;
    ProofOfLife internal pol;
    uint256 internal ownerPk = 0xA11CE;
    address internal owner;
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal g1 = makeAddr("g1");
    address internal g2 = makeAddr("g2");
    uint256 internal start;

    function setUp() public {
        vm.warp(1_800_000_000);
        start = block.timestamp;
        MockSystem impl = new MockSystem();
        vm.etch(SYSTEM_ADDR, address(impl).code);
        owner = vm.addr(ownerPk);
        AfterSignalVaultV2.Beneficiary[] memory b = new AfterSignalVaultV2.Beneficiary[](2);
        b[0] = AfterSignalVaultV2.Beneficiary(alice, 6000);
        b[1] = AfterSignalVaultV2.Beneficiary(bob, 4000);
        address[] memory g = new address[](2);
        g[0] = g1;
        g[1] = g2;
        vm.deal(owner, 100 ether);
        vm.prank(owner);
        vault = new AfterSignalVaultV2{value: 0.05 ether}(
            owner, IPayable(payable(SYSTEM_ADDR)), makeAddr("rsc"), b, g, 2, 30 days, 7 days, 1 days
        );
        pol = new ProofOfLife(address(vault));
        vm.prank(owner);
        vault.setHook(address(pol), true);
    }

    function _releaseVault() internal {
        vm.prank(owner);
        vault.deposit{value: 10 ether}();
        vm.warp(vault.graceEnd() + 1);
        vault.triggerRelease();
    }

    // --------------------------------------------------------- proof-of-life
    function testSignedHeartbeatRelay() public {
        vm.warp(start + 20 days);
        uint256 expiry = block.timestamp + 1 hours;
        bytes32 digest = pol.heartbeatDigest(0, expiry);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(ownerPk, digest);
        bytes memory sig = abi.encodePacked(r, s, v);
        pol.relaySignedHeartbeat(0, expiry, sig); // anyone relays
        assertEq(vault.lastHeartbeat(), start + 20 days);
        assertEq(pol.nonce(), 1);
    }

    function testSignedHeartbeatReplayReverts() public {
        uint256 expiry = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(ownerPk, pol.heartbeatDigest(0, expiry));
        bytes memory sig = abi.encodePacked(r, s, v);
        pol.relaySignedHeartbeat(0, expiry, sig);
        vm.expectRevert();
        pol.relaySignedHeartbeat(0, expiry, sig);
    }

    function testSignedHeartbeatWrongSignerReverts() public {
        uint256 expiry = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(0xBAD, pol.heartbeatDigest(0, expiry));
        vm.expectRevert();
        pol.relaySignedHeartbeat(0, expiry, abi.encodePacked(r, s, v));
    }

    function testSignedHeartbeatExpiredReverts() public {
        uint256 expiry = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(ownerPk, pol.heartbeatDigest(0, expiry));
        vm.warp(expiry + 1);
        vm.expectRevert();
        pol.relaySignedHeartbeat(0, expiry, abi.encodePacked(r, s, v));
    }

    function testVoiceCheckInRotates() public {
        bytes32 secret1 = keccak256("voice-secret-1");
        bytes32 secret2 = keccak256("voice-secret-2");
        vm.prank(owner);
        pol.setVoiceCommitment(keccak256(abi.encodePacked(secret1)));
        vm.warp(start + 10 days);
        pol.voiceCheckIn(secret1, keccak256(abi.encodePacked(secret2)));
        assertEq(vault.lastHeartbeat(), start + 10 days);
        vm.expectRevert(); // old secret single-use
        pol.voiceCheckIn(secret1, bytes32(0));
        pol.voiceCheckIn(secret2, bytes32(0));
    }

    function testVoiceCheckInWrongSecretReverts() public {
        vm.prank(owner);
        pol.setVoiceCommitment(keccak256(abi.encodePacked(keccak256("right"))));
        vm.expectRevert();
        pol.voiceCheckIn(keccak256("wrong"), bytes32(0));
    }

    // ----------------------------------------------------- graduated release
    function _distributor() internal returns (GraduatedDistributor d) {
        GraduatedDistributor.Tranche[] memory t = new GraduatedDistributor.Tranche[](3);
        t[0] = GraduatedDistributor.Tranche(alice, 2500, 0, 30 days, false, false);
        t[1] = GraduatedDistributor.Tranche(alice, 2500, 30 days, 30 days, false, false);
        t[2] = GraduatedDistributor.Tranche(bob, 5000, 90 days, 30 days, false, false);
        address[] memory g = new address[](2);
        g[0] = g1;
        g[1] = g2;
        d = new GraduatedDistributor(address(vault), t, g, bob, 7 days);
        vm.prank(owner);
        d.fund{value: 8 ether}();
    }

    function testGraduatedTranches() public {
        GraduatedDistributor d = _distributor();
        _releaseVault();
        d.trigger();
        // Challenge window first: tranche 0 locked during dispute period.
        vm.expectRevert();
        d.claimTranche(0);
        vm.warp(block.timestamp + 7 days + 1);
        d.claimTranche(0);
        assertEq(alice.balance, 2 ether);
        vm.expectRevert(); // tranche 1 not unlocked
        d.claimTranche(1);
        vm.warp(block.timestamp + 30 days);
        d.claimTranche(1);
        assertEq(alice.balance, 4 ether);
        vm.warp(block.timestamp + 60 days);
        d.claimTranche(2);
        assertEq(bob.balance, 4 ether);
    }

    function testGraduatedChallengeHalts() public {
        GraduatedDistributor d = _distributor();
        _releaseVault();
        d.trigger();
        vm.prank(g1);
        d.challenge();
        vm.warp(block.timestamp + 8 days);
        vm.expectRevert();
        d.claimTranche(0);
        vm.prank(owner);
        d.liftHalt();
        d.claimTranche(0);
        assertEq(alice.balance, 2 ether);
    }

    function testGraduatedExpiredSweepsToFallback() public {
        GraduatedDistributor d = _distributor();
        _releaseVault();
        d.trigger();
        vm.warp(block.timestamp + 7 days + 31 days); // tranche0 window expired
        vm.expectRevert();
        d.claimTranche(0);
        d.sweepExpired(0);
        assertEq(bob.balance, 2 ether); // fallback
    }

    function testGraduatedTriggerRequiresVaultRelease() public {
        GraduatedDistributor d = _distributor();
        vm.expectRevert();
        d.trigger();
    }

    // --------------------------------------------------------- encrypted will
    function testEncryptedWillUnlockThreshold() public {
        EncryptedWill will = new EncryptedWill(address(vault));
        vm.prank(owner);
        uint256 id = will.commitLetter(alice, "bafybeigdyrzt5sfp7udm7hu76uh7y26nf3efuylqabf3oclgtqy55fbzdi", keccak256("ciphertext"), 2);
        bytes32 share1 = keccak256("share-1");
        bytes32 share2 = keccak256("share-2");
        vm.startPrank(owner);
        will.commitShare(id, g1, keccak256(abi.encodePacked(share1)));
        will.commitShare(id, g2, keccak256(abi.encodePacked(share2)));
        vm.stopPrank();
        // Cannot reveal before trigger.
        vm.prank(g1);
        vm.expectRevert();
        will.revealShare(id, share1);
        _releaseVault();
        vm.prank(g1);
        will.revealShare(id, share1);
        (,,,, uint256 revealed, bool unlocked,) = will.letters(id);
        assertEq(revealed, 1);
        assertFalse(unlocked);
        vm.prank(g2);
        vm.expectRevert(); // wrong share
        will.revealShare(id, keccak256("fake"));
        vm.prank(g2);
        will.revealShare(id, share2);
        (,,,, revealed, unlocked,) = will.letters(id);
        assertEq(revealed, 2);
        assertTrue(unlocked);
        assertEq(will.revealedShares(id).length, 2);
    }

    // ---------------------------------------------------- portfolio execution
    function _executor() internal returns (PortfolioExecutor ex, MockStock stock, MockUSDC usdc, PriceOracleAdapter oracle) {
        stock = new MockStock();
        usdc = new MockUSDC();
        MockOracle ethFeed = new MockOracle(3000e8);
        oracle = new PriceOracleAdapter(address(ethFeed));
        MockOracle stockFeed = new MockOracle(13315e6);
        oracle.setFeed(address(stock), address(stockFeed));
        oracle.setUnderlyingRef(address(stock), 130e8);
        oracle.setMaxStaleness(365 days); // test warp exceeds default 1d
        MockDEX dex = new MockDEX(address(usdc));
        usdc.mint(address(dex), 1_000_000e18);
        ex = new PortfolioExecutor(address(vault), address(dex), address(usdc), address(oracle));
        stock.mint(address(ex), 100 ether);
    }

    function testExecuteInKindDefault() public {
        (PortfolioExecutor ex, MockStock stock,,) = _executor();
        _releaseVault();
        ex.execute(address(stock), alice, 0);
        assertEq(stock.balanceOf(alice), 100 ether);
    }

    function testExecuteLiquidationWithinPremium() public {
        (PortfolioExecutor ex, MockStock stock, MockUSDC usdc,) = _executor();
        vm.prank(owner);
        ex.setPolicy(address(stock), true, 200, 500); // liquidate, 2% slippage, max 5% premium (actual 2.42%)
        _releaseVault();
        uint256 out = ex.execute(address(stock), alice, 100 ether);
        assertEq(out, 99 ether);
        assertEq(usdc.balanceOf(alice), 99 ether);
    }

    function testExecuteSkipsLiquidationOnPremiumBlowout() public {
        (PortfolioExecutor ex, MockStock stock,, PriceOracleAdapter oracle) = _executor();
        vm.prank(owner);
        ex.setPolicy(address(stock), true, 200, 100); // max 1% premium, actual 2.42%
        _releaseVault();
        ex.execute(address(stock), alice, 100 ether);
        assertEq(stock.balanceOf(alice), 100 ether); // in-kind fallback
        oracle; // silence
    }

    function testExecuteRequiresTrigger() public {
        (PortfolioExecutor ex, MockStock stock,,) = _executor();
        vm.expectRevert();
        ex.execute(address(stock), alice, 0);
    }
}
