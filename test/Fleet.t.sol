// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {AfterSignalVaultV2} from "../src/AfterSignalVaultV2.sol";
import {
    AlertHub,
    GuardianMirrorReactive,
    ActivityDetectorReactive,
    PriceWatcherReactive,
    HeartbeatAggregatorReactive
} from "../src/ReactiveFleet.sol";
import {MockSystem} from "./MockSystem.sol";

contract FleetTest is Test {
    address internal constant SYSTEM_ADDR = 0x8888888888888888888888888888888888888888;
    uint256 internal constant BASE_SEPOLIA = 84532;
    uint256 internal constant ARB_SEPOLIA = 421614;
    uint256 internal constant ETH_SEPOLIA = 11155111;

    MockSystem internal system;
    AlertHub internal hub;
    GuardianMirrorReactive internal guardianMirror;
    ActivityDetectorReactive internal activity;
    PriceWatcherReactive internal priceWatcher;
    HeartbeatAggregatorReactive internal aggregator;
    AfterSignalVaultV2 internal vault;
    address internal owner = makeAddr("owner");
    address internal alice = makeAddr("alice");
    uint256 internal start;

    function setUp() public {
        vm.warp(1_800_000_000);
        start = block.timestamp;
        MockSystem impl = new MockSystem();
        vm.etch(SYSTEM_ADDR, address(impl).code);
        system = MockSystem(payable(SYSTEM_ADDR));

        guardianMirror = new GuardianMirrorReactive{value: 0.1 ether}(BASE_SEPOLIA, address(0));
        hub = new AlertHub(IPayable(payable(SYSTEM_ADDR)), address(guardianMirror));
        guardianMirror.setAlertHub(address(hub));
        activity = new ActivityDetectorReactive{value: 0.1 ether}(BASE_SEPOLIA, address(hub));
        priceWatcher = new PriceWatcherReactive{value: 0.1 ether}(BASE_SEPOLIA, address(hub));
        aggregator = new HeartbeatAggregatorReactive{value: 0.1 ether}(BASE_SEPOLIA, address(hub));
        hub.setSender(address(priceWatcher), true);
        hub.setSender(address(aggregator), true);
        hub.setSender(address(activity), true);

        AfterSignalVaultV2.Beneficiary[] memory b = new AfterSignalVaultV2.Beneficiary[](1);
        b[0] = AfterSignalVaultV2.Beneficiary(alice, 10_000);
        address[] memory g = new address[](0);
        vm.deal(owner, 10 ether);
        vm.prank(owner);
        vault = new AfterSignalVaultV2{value: 0.05 ether}(
            owner, IPayable(payable(SYSTEM_ADDR)), makeAddr("deadlineWatcher"), b, g, 0, 30 days, 7 days, 1 days
        );
        vm.prank(owner);
        vault.setAuthorizedReactiveSender(address(activity), true);
    }

    function _log(uint256 chainId, address emitter, uint256 topic0, uint256 topic1, bytes memory data)
        internal
        pure
        returns (IReactive.LogRecord memory)
    {
        return IReactive.LogRecord(chainId, emitter, topic0, topic1, 0, 0, data, 1, 2, 0, 0, 0);
    }

    function testAlertHubAuthorizedOnly() public {
        vm.prank(SYSTEM_ADDR);
        hub.receiveAlert(address(guardianMirror), address(vault), 1, 2);
        assertEq(hub.totalAlerts(), 1);
        vm.prank(SYSTEM_ADDR);
        vm.expectRevert();
        hub.receiveAlert(alice, address(vault), 1, 2);
        vm.prank(alice);
        vm.expectRevert();
        hub.receiveAlert(address(guardianMirror), address(vault), 1, 2);
    }

    function testGuardianMirrorRelaysSignals() public {
        guardianMirror.watchVault(address(vault));
        uint256 attestTopic = uint256(keccak256("GuardianAttested(address,uint256,uint256)"));
        uint256 vetoTopic = uint256(keccak256("GuardianVetoed(address,uint256,uint256)"));
        vm.prank(SYSTEM_ADDR);
        guardianMirror.react(_log(BASE_SEPOLIA, address(vault), attestTopic, 0, abi.encode(1, 2)));
        vm.prank(SYSTEM_ADDR);
        guardianMirror.react(_log(BASE_SEPOLIA, address(vault), vetoTopic, 0, abi.encode(2, 2)));
        assertEq(guardianMirror.reactions(), 2);
        assertEq(guardianMirror.callbacksRequested(), 2);
        assertEq(system.callbackCalls(), 2);
        assertEq(system.lastCallbackRecipient(), address(hub));
    }

    function testActivityDetectorCrossChainHeartbeat() public {
        address source = makeAddr("ownerWalletArb");
        activity.watchSource(ARB_SEPOLIA, source, address(vault));
        activity.watchSource(ETH_SEPOLIA, source, address(vault));
        vm.warp(start + 20 days);
        vm.prank(SYSTEM_ADDR);
        activity.react(_log(ARB_SEPOLIA, source, uint256(keccak256("Transfer(address,address,uint256)")), 0, ""));
        assertEq(activity.reactions(), 1);
        assertEq(activity.heartbeatsDelivered(address(vault)), 1);
        assertEq(system.lastCallbackRecipient(), address(vault));
        // Simulate proxy delivering the callback to the vault.
        vm.prank(SYSTEM_ADDR);
        vault.reactiveHeartbeat(address(activity));
        assertEq(vault.lastHeartbeat(), start + 20 days);
        assertEq(vault.reactiveCallbacksReceived(), 1);
    }

    function testReactiveHeartbeatUnauthorizedSenderReverts() public {
        vm.prank(SYSTEM_ADDR);
        vm.expectRevert();
        vault.reactiveHeartbeat(alice);
    }

    function testPriceWatcherPremiumAlert() public {
        address feed = makeAddr("nvdaFeed");
        priceWatcher.watchFeed(feed, address(vault), 130e8, 500); // 5% band vs $130
        uint256 topic = uint256(keccak256("AnswerUpdated(int256,uint256,uint256)"));
        // $133.15 = +2.4% -> no alert
        vm.prank(SYSTEM_ADDR);
        priceWatcher.react(_log(BASE_SEPOLIA, feed, topic, uint256(int256(13315e6)), abi.encode(start)));
        assertEq(priceWatcher.alertsFired(), 0);
        // $140 = +7.7% -> alert
        vm.prank(SYSTEM_ADDR);
        priceWatcher.react(_log(BASE_SEPOLIA, feed, topic, uint256(int256(140e8)), abi.encode(start)));
        assertEq(priceWatcher.alertsFired(), 1);
        assertEq(priceWatcher.callbacksRequested(), 1);
    }

    function testHeartbeatAggregator() public {
        aggregator.watchVault(address(vault), owner);
        uint256 topic = uint256(keccak256("Heartbeat(address,uint256,uint256,uint256)"));
        for (uint256 i = 0; i < 5; i++) {
            vm.prank(SYSTEM_ADDR);
            aggregator.react(
                _log(BASE_SEPOLIA, address(vault), topic, 0, abi.encode(start, start + 30 days, start + 37 days))
            );
        }
        assertEq(aggregator.heartbeatsByOwner(owner), 5);
        assertEq(aggregator.callbacksRequested(), 5);
    }

    /// Quantified demo: dozens of origin events -> reactions -> callbacks.
    function testFleetDozensOfReactions() public {
        guardianMirror.watchVault(address(vault));
        aggregator.watchVault(address(vault), owner);
        address source = makeAddr("src");
        activity.watchSource(ARB_SEPOLIA, source, address(vault));
        address feed = makeAddr("feed");
        priceWatcher.watchFeed(feed, address(vault), 130e8, 100);

        uint256 attestTopic = uint256(keccak256("GuardianAttested(address,uint256,uint256)"));
        uint256 hbTopic = uint256(keccak256("Heartbeat(address,uint256,uint256,uint256)"));
        uint256 priceTopic = uint256(keccak256("AnswerUpdated(int256,uint256,uint256)"));

        for (uint256 i = 0; i < 12; i++) {
            vm.prank(SYSTEM_ADDR);
            guardianMirror.react(_log(BASE_SEPOLIA, address(vault), attestTopic, 0, abi.encode(1, 2)));
            vm.prank(SYSTEM_ADDR);
            aggregator.react(
                _log(BASE_SEPOLIA, address(vault), hbTopic, 0, abi.encode(start, start + 30 days, start + 37 days))
            );
            vm.prank(SYSTEM_ADDR);
            activity.react(_log(ARB_SEPOLIA, source, uint256(keccak256("Transfer(address,address,uint256)")), 0, ""));
            vm.prank(SYSTEM_ADDR);
            priceWatcher.react(_log(BASE_SEPOLIA, feed, priceTopic, uint256(int256(140e8)), abi.encode(start)));
        }
        uint256 totalReactions =
            guardianMirror.reactions() + aggregator.reactions() + activity.reactions() + priceWatcher.reactions();
        uint256 totalCallbacks = guardianMirror.callbacksRequested() + aggregator.callbacksRequested()
            + activity.callbacksRequested() + priceWatcher.callbacksRequested();
        assertEq(totalReactions, 48);
        assertEq(totalCallbacks, 48);
        assertEq(system.callbackCalls(), 48);
    }
}
