// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {InheritanceReactiveV2} from "../src/InheritanceReactiveV2.sol";
import {MockSystem} from "./MockSystem.sol";

contract ReactiveV2Test is Test {
    address internal constant SYSTEM_ADDR = 0x8888888888888888888888888888888888888888;
    address internal constant LEGACY_SYSTEM = 0x0000000000000000000000000000000000fffFfF;
    uint256 internal constant CRON100_TOPIC0 =
        0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70;
    uint256 internal constant BASE_SEPOLIA = 84532;
    uint256 internal constant HEARTBEAT_TOPIC0 = uint256(keccak256("Heartbeat(address,uint256,uint256,uint256)"));
    uint256 internal constant RELEASE_CANCELLED_TOPIC0 =
        uint256(keccak256("ReleaseCancelled(address,uint256,uint256,uint256)"));
    uint256 internal constant RELEASED_TOPIC0 = uint256(keccak256("Released(uint256,uint256)"));

    MockSystem internal system;
    InheritanceReactiveV2 internal rsc;
    address internal vaultA = makeAddr("vaultA");
    address internal vaultB = makeAddr("vaultB");
    uint256 internal start;

    function setUp() public {
        vm.warp(1_800_000_000);
        start = block.timestamp;
        MockSystem impl = new MockSystem();
        vm.etch(SYSTEM_ADDR, address(impl).code);
        system = MockSystem(payable(SYSTEM_ADDR));
        rsc = new InheritanceReactiveV2{value: 1 ether}(BASE_SEPOLIA);
    }

    function _log(uint256 chainId, address emitter, uint256 topic0, bytes memory data)
        internal
        pure
        returns (IReactive.LogRecord memory)
    {
        return IReactive.LogRecord(chainId, emitter, topic0, 0, 0, 0, data, 1, 2, 0, 0, 0);
    }

    function _cron() internal {
        vm.prank(SYSTEM_ADDR);
        rsc.react(_log(block.chainid, LEGACY_SYSTEM, CRON100_TOPIC0, abi.encode(block.number)));
    }

    function _watch(address vault, uint256 deadline, uint256 graceEnd) internal {
        rsc.watchVault(vault, deadline, graceEnd);
    }

    function testWatchVaultSubscribes() public {
        uint256 before = system.subscribeCalls();
        _watch(vaultA, start + 30 days, start + 37 days);
        assertEq(system.subscribeCalls(), before + 7);
        assertEq(rsc.vaultCount(), 1);
        (uint256 dl, uint256 ge,,, bool watched) = rsc.vaults(vaultA);
        assertEq(dl, start + 30 days);
        assertEq(ge, start + 37 days);
        assertTrue(watched);
    }

    function testWatchDuplicateReverts() public {
        _watch(vaultA, start + 30 days, start + 37 days);
        vm.expectRevert();
        _watch(vaultA, start + 30 days, start + 37 days);
    }

    function testUnwatchVault() public {
        _watch(vaultA, start + 30 days, start + 37 days);
        _watch(vaultB, start + 10 days, start + 17 days);
        rsc.unwatchVault(vaultA);
        assertEq(rsc.vaultCount(), 1);
        assertEq(rsc.vaultList(0), vaultB);
    }

    function testCronBeforeGraceEndNoCallback() public {
        _watch(vaultA, start + 30 days, start + 37 days);
        vm.warp(start + 36 days); // in grace
        _cron();
        assertEq(system.callbackCalls(), 0);
    }

    function testCronAfterGraceRequestsCallback() public {
        _watch(vaultA, start + 30 days, start + 37 days);
        vm.warp(start + 37 days + 1);
        _cron();
        assertEq(system.callbackCalls(), 1);
        assertEq(system.lastCallbackRecipient(), vaultA);
        assertEq(system.lastCallbackChainId(), BASE_SEPOLIA);
        bytes memory expected =
            abi.encodeWithSignature("release(address,uint256)", address(0), start + 30 days);
        assertEq(system.lastCallbackPayload(), expected);
        _cron(); // idempotent: no duplicate request
        assertEq(system.callbackCalls(), 1);
    }

    function testMultiVaultCronOnlyExpired() public {
        _watch(vaultA, start + 30 days, start + 37 days);
        _watch(vaultB, start + 10 days, start + 17 days);
        vm.warp(start + 20 days);
        _cron();
        assertEq(system.callbackCalls(), 1);
        assertEq(system.lastCallbackRecipient(), vaultB);
    }

    function testHeartbeatMirrorsAndCancels() public {
        _watch(vaultA, start + 30 days, start + 37 days);
        vm.warp(start + 38 days);
        _cron();
        assertEq(system.callbackCalls(), 1);
        // Owner heartbeats during/after grace before callback lands.
        uint256 newDeadline = start + 68 days;
        uint256 newGrace = start + 75 days;
        vm.prank(SYSTEM_ADDR);
        rsc.react(
            _log(BASE_SEPOLIA, vaultA, HEARTBEAT_TOPIC0, abi.encode(start + 38 days, newDeadline, newGrace))
        );
        (uint256 dl, uint256 ge, bool requested,,) = rsc.vaults(vaultA);
        assertEq(dl, newDeadline);
        assertEq(ge, newGrace);
        assertFalse(requested);
        _cron();
        assertEq(system.callbackCalls(), 1); // no new request
    }

    function testGuardianVetoCancelMirrors() public {
        _watch(vaultA, start + 30 days, start + 37 days);
        vm.warp(start + 33 days); // grace
        uint256 newDeadline = start + 63 days;
        vm.prank(SYSTEM_ADDR);
        rsc.react(
            _log(
                BASE_SEPOLIA,
                vaultA,
                RELEASE_CANCELLED_TOPIC0,
                abi.encode(start + 33 days, newDeadline, newDeadline + 7 days)
            )
        );
        (uint256 dl,,,,) = rsc.vaults(vaultA);
        assertEq(dl, newDeadline);
        vm.warp(start + 40 days);
        _cron();
        assertEq(system.callbackCalls(), 0);
    }

    function testReleasedStopsWatching() public {
        _watch(vaultA, start + 30 days, start + 37 days);
        vm.prank(SYSTEM_ADDR);
        rsc.react(_log(BASE_SEPOLIA, vaultA, RELEASED_TOPIC0, abi.encode(1 ether, start)));
        vm.warp(start + 100 days);
        _cron();
        assertEq(system.callbackCalls(), 0);
    }

    function testIgnoresOtherChainAndVault() public {
        _watch(vaultA, start + 30 days, start + 37 days);
        vm.prank(SYSTEM_ADDR);
        rsc.react(_log(1, vaultA, HEARTBEAT_TOPIC0, abi.encode(start, start + 99 days, start + 106 days)));
        vm.prank(SYSTEM_ADDR);
        rsc.react(
            _log(BASE_SEPOLIA, vaultB, HEARTBEAT_TOPIC0, abi.encode(start, start + 99 days, start + 106 days))
        );
        (uint256 dl,,,,) = rsc.vaults(vaultA);
        assertEq(dl, start + 30 days);
    }

    function testStaleHeartbeatIgnored() public {
        _watch(vaultA, start + 30 days, start + 37 days);
        vm.prank(SYSTEM_ADDR);
        rsc.react(_log(BASE_SEPOLIA, vaultA, HEARTBEAT_TOPIC0, abi.encode(start, start + 10 days, start + 17 days)));
        (uint256 dl,,,,) = rsc.vaults(vaultA);
        assertEq(dl, start + 30 days);
    }

    function testCrossChainActivityExtends() public {
        _watch(vaultA, start + 30 days, start + 37 days);
        address source = makeAddr("activitySource");
        rsc.watchActivitySource(42161, source, vaultA); // Arbitrum activity
        vm.warp(start + 35 days);
        vm.prank(SYSTEM_ADDR);
        rsc.react(_log(42161, source, uint256(keccak256("Transfer(address,address,uint256)")), ""));
        (uint256 dl, uint256 ge, bool requested,,) = rsc.vaults(vaultA);
        assertTrue(dl > start + 35 days);
        assertEq(ge - dl, 7 days); // grace span preserved
        assertFalse(requested);
    }

    function testPausedIgnoresCron() public {
        _watch(vaultA, start + 30 days, start + 37 days);
        rsc.setPaused(true);
        vm.warp(start + 40 days);
        _cron();
        assertEq(system.callbackCalls(), 0);
        rsc.setPaused(false);
        _cron();
        assertEq(system.callbackCalls(), 1);
    }

    function testOnlyOwnerAdmin() public {
        vm.prank(vaultA);
        vm.expectRevert();
        rsc.watchVault(vaultB, start, start);
    }

    function testReactOnlySystem() public {
        vm.prank(vaultA);
        vm.expectRevert();
        rsc.react(_log(block.chainid, LEGACY_SYSTEM, CRON100_TOPIC0, ""));
    }
}
