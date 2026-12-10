// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {AfterSignalVaultV2} from "../src/AfterSignalVaultV2.sol";
import {MockStock, MockUSDC, MockFeeToken} from "../src/Mocks.sol";
import {MockSystem, RevertingReceiver, ReentrantClaimer} from "./MockSystem.sol";

contract VaultV2Test is Test {
    address internal constant SYSTEM_ADDR = 0x8888888888888888888888888888888888888888;
    uint256 internal constant PERIOD = 30 days;
    uint256 internal constant GRACE = 7 days;
    uint256 internal constant TIMELOCK = 1 days;

    AfterSignalVaultV2 internal vault;
    MockStock internal stock;
    MockUSDC internal usdc;
    address internal owner = makeAddr("owner");
    address internal alice = makeAddr("alice"); // 60%
    address internal bob = makeAddr("bob"); // 30%
    address internal carol = makeAddr("carol"); // 10%
    address internal g1 = makeAddr("g1");
    address internal g2 = makeAddr("g2");
    address internal g3 = makeAddr("g3");
    address internal rsc = makeAddr("rsc");
    uint256 internal start;

    function _beneficiaries() internal view returns (AfterSignalVaultV2.Beneficiary[] memory b) {
        b = new AfterSignalVaultV2.Beneficiary[](3);
        b[0] = AfterSignalVaultV2.Beneficiary(alice, 6000);
        b[1] = AfterSignalVaultV2.Beneficiary(bob, 3000);
        b[2] = AfterSignalVaultV2.Beneficiary(carol, 1000);
    }

    function _guardians() internal view returns (address[] memory g) {
        g = new address[](3);
        g[0] = g1;
        g[1] = g2;
        g[2] = g3;
    }

    function setUp() public {
        vm.warp(1_800_000_000);
        start = block.timestamp;
        MockSystem impl = new MockSystem();
        vm.etch(SYSTEM_ADDR, address(impl).code);
        vm.deal(owner, 100 ether);
        vm.prank(owner);
        vault = new AfterSignalVaultV2{value: 0.05 ether}(
            owner, IPayable(payable(SYSTEM_ADDR)), rsc, _beneficiaries(), _guardians(), 2, PERIOD, GRACE, TIMELOCK
        );
        stock = new MockStock();
        usdc = new MockUSDC();
        stock.mint(owner, 1000 ether);
        usdc.mint(owner, 100_000e6);
    }

    function _deposit(uint256 ethAmount) internal {
        vm.prank(owner);
        vault.deposit{value: ethAmount}();
    }

    function _depositStock(uint256 amount) internal {
        vm.startPrank(owner);
        stock.approve(address(vault), amount);
        vault.depositToken(address(stock), amount);
        vm.stopPrank();
    }

    function _warpPastGrace() internal {
        vm.warp(vault.graceEnd() + 1);
    }

    // ------------------------------------------------------------ constructor
    function testConstructorState() public view {
        assertEq(vault.owner(), owner);
        assertEq(vault.deadline(), start + PERIOD);
        assertEq(vault.graceEnd(), start + PERIOD + GRACE);
        assertEq(vault.beneficiaryCount(), 3);
        assertEq(vault.guardianCount(), 3);
        assertEq(vault.guardianThreshold(), 2);
        assertTrue(vault.isBeneficiary(alice));
        assertTrue(vault.isGuardian(g1));
    }

    function testConstructorRejectsBadShares() public {
        AfterSignalVaultV2.Beneficiary[] memory b = new AfterSignalVaultV2.Beneficiary[](1);
        b[0] = AfterSignalVaultV2.Beneficiary(alice, 9999);
        vm.expectRevert();
        new AfterSignalVaultV2(owner, IPayable(payable(SYSTEM_ADDR)), rsc, b, _guardians(), 2, PERIOD, GRACE, TIMELOCK);
    }

    function testConstructorRejectsDuplicateBeneficiary() public {
        AfterSignalVaultV2.Beneficiary[] memory b = new AfterSignalVaultV2.Beneficiary[](2);
        b[0] = AfterSignalVaultV2.Beneficiary(alice, 5000);
        b[1] = AfterSignalVaultV2.Beneficiary(alice, 5000);
        vm.expectRevert();
        new AfterSignalVaultV2(owner, IPayable(payable(SYSTEM_ADDR)), rsc, b, _guardians(), 2, PERIOD, GRACE, TIMELOCK);
    }

    function testConstructorRejectsZeroBeneficiary() public {
        AfterSignalVaultV2.Beneficiary[] memory b = new AfterSignalVaultV2.Beneficiary[](1);
        b[0] = AfterSignalVaultV2.Beneficiary(address(0), 10_000);
        vm.expectRevert();
        new AfterSignalVaultV2(owner, IPayable(payable(SYSTEM_ADDR)), rsc, b, _guardians(), 2, PERIOD, GRACE, TIMELOCK);
    }

    function testConstructorRejectsBadThreshold() public {
        vm.expectRevert();
        new AfterSignalVaultV2(
            owner, IPayable(payable(SYSTEM_ADDR)), rsc, _beneficiaries(), _guardians(), 4, PERIOD, GRACE, TIMELOCK
        );
    }

    function testConstructorRejectsShortPeriod() public {
        vm.expectRevert();
        new AfterSignalVaultV2(
            owner, IPayable(payable(SYSTEM_ADDR)), rsc, _beneficiaries(), _guardians(), 2, 59, GRACE, TIMELOCK
        );
    }

    function testNoGuardiansAllowed() public {
        address[] memory none = new address[](0);
        AfterSignalVaultV2 v = new AfterSignalVaultV2(
            owner, IPayable(payable(SYSTEM_ADDR)), rsc, _beneficiaries(), none, 0, PERIOD, GRACE, TIMELOCK
        );
        assertEq(v.guardianThreshold(), 0);
    }

    // --------------------------------------------------------------- liveness
    function testHeartbeatExtendsDeadline() public {
        vm.warp(start + 10 days);
        vm.prank(owner);
        vault.heartbeat();
        assertEq(vault.deadline(), start + 10 days + PERIOD);
    }

    function testHeartbeatOnlyOwner() public {
        vm.prank(alice);
        vm.expectRevert();
        vault.heartbeat();
    }

    function testDepositCountsAsHeartbeat() public {
        vm.warp(start + 5 days);
        _deposit(1 ether);
        assertEq(vault.lastHeartbeat(), start + 5 days);
        assertEq(vault.inheritanceBalance(), 1 ether);
    }

    function testHookHeartbeat() public {
        address hook = makeAddr("hook");
        vm.prank(owner);
        vault.setHook(hook, true);
        vm.warp(start + 3 days);
        vm.prank(hook);
        vault.hookHeartbeat();
        assertEq(vault.lastHeartbeat(), start + 3 days);
    }

    function testUnauthorizedHookReverts() public {
        vm.prank(alice);
        vm.expectRevert();
        vault.hookHeartbeat();
    }

    function testTiers() public {
        assertEq(uint256(vault.tier()), uint256(AfterSignalVaultV2.Tier.Safe));
        vm.warp(start + 16 days);
        assertEq(uint256(vault.tier()), uint256(AfterSignalVaultV2.Tier.Watch));
        vm.warp(start + 25 days);
        assertEq(uint256(vault.tier()), uint256(AfterSignalVaultV2.Tier.Warning));
        vm.warp(start + PERIOD + 1);
        assertEq(uint256(vault.tier()), uint256(AfterSignalVaultV2.Tier.Grace));
        vm.warp(start + PERIOD + GRACE + 1);
        assertEq(uint256(vault.tier()), uint256(AfterSignalVaultV2.Tier.Releasable));
    }

    function testSecondsUntilReleasable() public view {
        assertEq(vault.secondsUntilReleasable(), PERIOD + GRACE);
    }

    // ------------------------------------------------------------------ funds
    function testPartialWithdraw() public {
        _deposit(10 ether);
        uint256 before = owner.balance;
        vm.prank(owner);
        vault.withdraw(4 ether);
        assertEq(vault.inheritanceBalance(), 6 ether);
        assertEq(owner.balance, before + 4 ether);
    }

    function testWithdrawTooMuchReverts() public {
        _deposit(1 ether);
        vm.prank(owner);
        vm.expectRevert();
        vault.withdraw(2 ether);
    }

    function testTokenDepositAndPartialWithdraw() public {
        _depositStock(100 ether);
        assertEq(vault.tokenBalance(address(stock)), 100 ether);
        vm.prank(owner);
        vault.withdrawToken(address(stock), 40 ether);
        assertEq(vault.tokenBalance(address(stock)), 60 ether);
        assertEq(stock.balanceOf(owner), 940 ether);
    }

    function testFeeOnTransferAccounting() public {
        MockFeeToken fee = new MockFeeToken();
        fee.mint(owner, 100 ether);
        vm.startPrank(owner);
        fee.approve(address(vault), 100 ether);
        vault.depositToken(address(fee), 100 ether);
        vm.stopPrank();
        assertEq(vault.tokenBalance(address(fee)), 90 ether); // actual received
    }

    function testFeeBalanceSeparated() public {
        // Plain transfer funds callback fees, not inheritance.
        vm.prank(owner);
        (bool ok,) = address(vault).call{value: 1 ether}("");
        assertTrue(ok);
        assertEq(vault.inheritanceBalance(), 0);
    }

    // -------------------------------------------------------------- guardians
    function testGuardianAttestQuorumExtends() public {
        vm.warp(start + 20 days);
        vm.prank(g1);
        vault.guardianAttestAlive();
        assertEq(vault.lastHeartbeat(), start); // 1 of 2, no extension yet
        vm.prank(g2);
        vault.guardianAttestAlive();
        assertEq(vault.lastHeartbeat(), start + 20 days);
    }

    function testGuardianDoubleAttestCountsOnce() public {
        vm.warp(start + 20 days);
        vm.startPrank(g1);
        vault.guardianAttestAlive();
        vault.guardianAttestAlive();
        vm.stopPrank();
        assertEq(vault.attestationVotes(), 1);
        assertEq(vault.lastHeartbeat(), start);
    }

    function testNonGuardianAttestReverts() public {
        vm.prank(alice);
        vm.expectRevert();
        vault.guardianAttestAlive();
    }

    function testGuardianVetoDuringGrace() public {
        _deposit(5 ether);
        vm.warp(vault.deadline() + 1 days); // in grace
        vm.prank(g1);
        vault.guardianVeto();
        assertEq(uint256(vault.tier()), uint256(AfterSignalVaultV2.Tier.Grace));
        vm.prank(g3);
        vault.guardianVeto();
        // Quorum veto: clock restarted.
        assertEq(vault.lastHeartbeat(), vault.deadline() - PERIOD);
        assertEq(uint256(vault.tier()), uint256(AfterSignalVaultV2.Tier.Safe));
    }

    function testVetoOutsideGraceReverts() public {
        vm.prank(g1);
        vm.expectRevert();
        vault.guardianVeto();
    }

    function testOwnerCancelDuringGrace() public {
        vm.warp(vault.deadline() + 2 days);
        vm.prank(owner);
        vault.cancelRelease();
        assertEq(uint256(vault.tier()), uint256(AfterSignalVaultV2.Tier.Safe));
    }

    function testHeartbeatDuringGraceCancels() public {
        vm.warp(vault.deadline() + 2 days);
        vm.prank(owner);
        vault.heartbeat();
        vm.warp(block.timestamp + PERIOD + GRACE - 1);
        assertFalse(vault.released());
        vm.expectRevert(); // not yet releasable
        vault.triggerRelease();
    }

    // ---------------------------------------------------------------- release
    function testReleaseSplitsEth() public {
        _deposit(10 ether);
        _warpPastGrace();
        vault.triggerRelease();
        assertTrue(vault.released());
        assertEq(vault.claimableEth(alice), 6 ether);
        assertEq(vault.claimableEth(bob), 3 ether);
        assertEq(vault.claimableEth(carol), 1 ether);
    }

    function testReleaseSplitsTokensAndClaimAll() public {
        _deposit(10 ether);
        _depositStock(100 ether);
        vm.startPrank(owner);
        usdc.approve(address(vault), 10_000e6);
        vault.depositToken(address(usdc), 10_000e6);
        vm.stopPrank();
        _warpPastGrace();
        vault.triggerRelease();
        assertEq(vault.claimableToken(alice, address(stock)), 60 ether);
        assertEq(vault.claimableToken(bob, address(usdc)), 3_000e6);
        vm.prank(alice);
        vault.claimAll();
        assertEq(alice.balance, 6 ether);
        assertEq(stock.balanceOf(alice), 60 ether);
        assertEq(usdc.balanceOf(alice), 6_000e6);
        assertEq(vault.claimableEth(alice), 0);
    }

    function testReleaseRoundingDustToLast() public {
        _deposit(101 wei);
        _warpPastGrace();
        vault.triggerRelease();
        uint256 total = vault.claimableEth(alice) + vault.claimableEth(bob) + vault.claimableEth(carol);
        assertEq(total, 101 wei);
        assertEq(vault.claimableEth(carol), 11 wei); // 10 + 1 dust
    }

    function testReleaseBeforeGraceEndReverts() public {
        _deposit(1 ether);
        vm.warp(vault.deadline() + 1); // grace running
        vm.expectRevert();
        vault.triggerRelease();
    }

    function testCallbackRelease() public {
        _deposit(2 ether);
        uint256 dl = vault.deadline();
        _warpPastGrace();
        vm.prank(SYSTEM_ADDR);
        vault.release(rsc, dl);
        assertTrue(vault.released());
        assertEq(vault.claimableEth(alice), 1.2 ether);
    }

    function testCallbackStaleDeadlineReverts() public {
        _deposit(2 ether);
        uint256 stale = vault.deadline() - 1;
        _warpPastGrace();
        vm.prank(SYSTEM_ADDR);
        vm.expectRevert();
        vault.release(rsc, stale);
    }

    function testCallbackWrongSenderReverts() public {
        uint256 dl = vault.deadline();
        _warpPastGrace();
        vm.prank(SYSTEM_ADDR);
        vm.expectRevert();
        vault.release(alice, dl);
    }

    function testCallbackNotProxyReverts() public {
        uint256 dl = vault.deadline();
        _warpPastGrace();
        vm.prank(alice);
        vm.expectRevert();
        vault.release(rsc, dl);
    }

    function testDoubleReleaseReverts() public {
        _warpPastGrace();
        vault.triggerRelease();
        vm.expectRevert();
        vault.triggerRelease();
    }

    function testClaimPullPayment() public {
        _deposit(10 ether);
        _warpPastGrace();
        vault.triggerRelease();
        vm.prank(bob);
        vault.claim();
        assertEq(bob.balance, 3 ether);
        vm.prank(bob);
        vm.expectRevert();
        vault.claim(); // nothing left
    }

    function testPushToBeneficiary() public {
        _deposit(10 ether);
        _warpPastGrace();
        vault.triggerRelease();
        vault.pushTo(carol); // anyone can push
        assertEq(carol.balance, 1 ether);
        assertEq(vault.claimableEth(carol), 0);
    }

    function testRevertingBeneficiaryDoesNotBlockOthers() public {
        RevertingReceiver bad = new RevertingReceiver();
        AfterSignalVaultV2.Beneficiary[] memory b = new AfterSignalVaultV2.Beneficiary[](2);
        b[0] = AfterSignalVaultV2.Beneficiary(address(bad), 5000);
        b[1] = AfterSignalVaultV2.Beneficiary(alice, 5000);
        vm.prank(owner);
        AfterSignalVaultV2 v = new AfterSignalVaultV2(
            owner, IPayable(payable(SYSTEM_ADDR)), rsc, b, _guardians(), 2, PERIOD, GRACE, TIMELOCK
        );
        vm.prank(owner);
        v.deposit{value: 4 ether}();
        vm.warp(v.graceEnd() + 1);
        v.triggerRelease(); // credits only; no push, cannot revert
        vm.expectRevert();
        v.pushTo(address(bad)); // push fails but claim intact
        assertEq(v.claimableEth(address(bad)), 2 ether);
        vm.prank(alice);
        v.claim();
        assertEq(alice.balance, 2 ether);
    }

    function testReentrantClaimBlocked() public {
        ReentrantClaimer attacker = new ReentrantClaimer();
        AfterSignalVaultV2.Beneficiary[] memory b = new AfterSignalVaultV2.Beneficiary[](1);
        b[0] = AfterSignalVaultV2.Beneficiary(address(attacker), 10_000);
        vm.prank(owner);
        AfterSignalVaultV2 v = new AfterSignalVaultV2(
            owner, IPayable(payable(SYSTEM_ADDR)), rsc, b, _guardians(), 2, PERIOD, GRACE, TIMELOCK
        );
        attacker.setVault(address(v));
        vm.prank(owner);
        v.deposit{value: 3 ether}();
        vm.warp(v.graceEnd() + 1);
        v.triggerRelease();
        attacker.claim();
        assertEq(address(attacker).balance, 3 ether); // exactly once
        assertEq(v.claimableEth(address(attacker)), 0);
    }

    // ------------------------------------------------------------------- pause
    function testPauseBlocksDepositAndRelease() public {
        _deposit(1 ether);
        vm.prank(owner);
        vault.setPaused(true);
        vm.prank(owner);
        vm.expectRevert();
        vault.deposit{value: 1 ether}();
        _warpPastGrace();
        vm.expectRevert();
        vault.triggerRelease();
        // Heartbeat + unpause always available.
        vm.prank(owner);
        vault.setPaused(false);
        vault.triggerRelease();
        assertTrue(vault.released());
    }

    function testPauseNeverBlocksClaims() public {
        _deposit(10 ether);
        _warpPastGrace();
        vault.triggerRelease();
        vm.prank(owner);
        vault.setPaused(true);
        vm.prank(alice);
        vault.claim();
        assertEq(alice.balance, 6 ether);
    }

    // --------------------------------------------------------------- timelock
    function testTimelockedConfig() public {
        vm.prank(owner);
        vault.proposeConfig(60 days, 14 days);
        vm.prank(owner);
        vm.expectRevert(); // too early
        vault.executeConfig();
        vm.warp(block.timestamp + TIMELOCK + 1);
        vm.prank(owner);
        vault.executeConfig();
        assertEq(vault.inactivityPeriod(), 60 days);
        assertEq(vault.gracePeriod(), 14 days);
    }

    function testTimelockedBeneficiaries() public {
        AfterSignalVaultV2.Beneficiary[] memory b = new AfterSignalVaultV2.Beneficiary[](1);
        b[0] = AfterSignalVaultV2.Beneficiary(carol, 10_000);
        vm.prank(owner);
        vault.proposeBeneficiaries(b);
        vm.warp(block.timestamp + TIMELOCK + 1);
        vm.prank(owner);
        vault.executeBeneficiaries();
        assertEq(vault.beneficiaryCount(), 1);
        assertFalse(vault.isBeneficiary(alice));
        assertTrue(vault.isBeneficiary(carol));
    }

    function testTimelockedGuardians() public {
        address[] memory g = new address[](1);
        g[0] = g1;
        vm.prank(owner);
        vault.proposeGuardians(g, 1);
        vm.warp(block.timestamp + TIMELOCK + 1);
        vm.prank(owner);
        vault.executeGuardians();
        assertEq(vault.guardianCount(), 1);
        assertEq(vault.guardianThreshold(), 1);
    }

    function testCancelPending() public {
        vm.startPrank(owner);
        vault.proposeConfig(60 days, 14 days);
        vault.cancelPending("config");
        vm.warp(block.timestamp + TIMELOCK + 1);
        vm.expectRevert();
        vault.executeConfig();
        vm.stopPrank();
    }

    function testExecuteWithoutProposalReverts() public {
        vm.prank(owner);
        vm.expectRevert();
        vault.executeConfig();
    }

    // --------------------------------------------------------------------- KYC
    function testKycClaimGate() public {
        _deposit(10 ether);
        bytes32 secret = keccak256("alice-kyc-secret");
        vm.prank(owner);
        vault.setKycClaimHash(alice, keccak256(abi.encodePacked(alice, secret)));
        _warpPastGrace();
        vault.triggerRelease();
        vm.prank(alice);
        vm.expectRevert(); // proof required
        vault.claim();
        vm.prank(alice);
        vm.expectRevert(); // wrong secret
        vault.claimWithKyc(keccak256("wrong"));
        vm.expectRevert(); // push cannot bypass KYC
        vault.pushTo(alice);
        vm.prank(alice);
        vault.claimWithKyc(secret);
        assertEq(alice.balance, 6 ether);
        // Non-KYC beneficiaries unaffected.
        vm.prank(bob);
        vault.claim();
        assertEq(bob.balance, 3 ether);
    }

    function testKycHashOnlyForBeneficiary() public {
        vm.prank(owner);
        vm.expectRevert();
        vault.setKycClaimHash(g1, bytes32(uint256(1)));
    }

    // -------------------------------------------------------------------- fuzz
    function testFuzzSplitsConserveTotal(uint96 amount, uint16 bpsA) public {
        amount = uint96(bound(amount, 1, 50 ether));
        bpsA = uint16(bound(bpsA, 1, 9998));
        AfterSignalVaultV2.Beneficiary[] memory b = new AfterSignalVaultV2.Beneficiary[](2);
        b[0] = AfterSignalVaultV2.Beneficiary(alice, bpsA);
        b[1] = AfterSignalVaultV2.Beneficiary(bob, uint16(10_000 - bpsA));
        vm.prank(owner);
        AfterSignalVaultV2 v = new AfterSignalVaultV2(
            owner, IPayable(payable(SYSTEM_ADDR)), rsc, b, _guardians(), 2, PERIOD, GRACE, TIMELOCK
        );
        vm.prank(owner);
        v.deposit{value: amount}();
        vm.warp(v.graceEnd() + 1);
        v.triggerRelease();
        assertEq(v.claimableEth(alice) + v.claimableEth(bob), amount);
    }

    function testFuzzHeartbeatAlwaysExtends(uint32 warpSecs) public {
        warpSecs = uint32(bound(warpSecs, 1, 29 days));
        vm.warp(start + warpSecs);
        vm.prank(owner);
        vault.heartbeat();
        assertEq(vault.deadline(), start + warpSecs + PERIOD);
        assertEq(uint256(vault.tier()), uint256(AfterSignalVaultV2.Tier.Safe));
    }

    function testFuzzNoReleaseBeforeGraceEnd(uint32 warpSecs) public {
        warpSecs = uint32(bound(warpSecs, 0, PERIOD + GRACE - 1));
        _deposit(1 ether);
        vm.warp(start + warpSecs);
        vm.expectRevert();
        vault.triggerRelease();
    }
}
