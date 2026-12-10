// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;
import {Test} from "forge-std/Test.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {AfterSignalVaultV2} from "../src/AfterSignalVaultV2.sol";
import {ActivityEmitter} from "../src/ActivityEmitter.sol";
import {MockOracle} from "../src/PriceOracle.sol";
import {MockSystem} from "./MockSystem.sol";

contract EmitterTest is Test {
    address internal constant SYSTEM_ADDR = 0x8888888888888888888888888888888888888888;
    ActivityEmitter internal emitter;
    address internal owner = makeAddr("owner");
    address[] internal vaults;

    function setUp() public {
        vm.warp(1_800_000_000);
        MockSystem impl = new MockSystem();
        vm.etch(SYSTEM_ADDR, address(impl).code);
        vm.prank(owner);
        emitter = new ActivityEmitter();
        AfterSignalVaultV2.Beneficiary[] memory b = new AfterSignalVaultV2.Beneficiary[](1);
        b[0] = AfterSignalVaultV2.Beneficiary(makeAddr("alice"), 10_000);
        address[] memory g = new address[](1);
        g[0] = address(emitter); // emitter as guardian
        vm.deal(owner, 10 ether);
        for (uint256 i = 0; i < 10; i++) {
            vm.prank(owner);
            AfterSignalVaultV2 v = new AfterSignalVaultV2(
                owner, IPayable(payable(SYSTEM_ADDR)), makeAddr("rsc"), b, g, 1, 30 days, 7 days, 1 days
            );
            vm.prank(owner);
            v.setHook(address(emitter), true);
            vaults.push(address(v));
        }
    }

    function testBatchHeartbeat10Vaults() public {
        vm.warp(block.timestamp + 5 days);
        vm.prank(owner);
        emitter.batchHeartbeat(vaults);
        assertEq(emitter.totalEventsEmitted(), 10);
        assertEq(AfterSignalVaultV2(payable(vaults[0])).lastHeartbeat(), block.timestamp);
        assertEq(AfterSignalVaultV2(payable(vaults[9])).lastHeartbeat(), block.timestamp);
    }

    function testBatchAttestQuorum() public {
        vm.warp(block.timestamp + 5 days);
        vm.prank(owner);
        emitter.batchAttest(vaults); // 1-of-1 guardian quorum -> heartbeat
        assertEq(AfterSignalVaultV2(payable(vaults[3])).lastHeartbeat(), block.timestamp);
    }

    function testMegaBatchCounts() public {
        MockOracle[] memory feeds = new MockOracle[](3);
        address[] memory feedAddrs = new address[](3);
        int256[] memory answers = new int256[](3);
        for (uint256 i = 0; i < 3; i++) {
            feeds[i] = new MockOracle(100e8);
            feedAddrs[i] = address(feeds[i]);
            answers[i] = 140e8;
        }
        vm.prank(owner);
        emitter.megaBatch(vaults, feedAddrs, answers);
        assertEq(emitter.totalEventsEmitted(), 23); // 10 hb + 10 attest + 3 price
        assertEq(feeds[0].answer(), 140e8);
    }

    function testEmitterOnlyOwner() public {
        vm.prank(makeAddr("mallory"));
        vm.expectRevert();
        emitter.batchHeartbeat(vaults);
    }

    function testBatchGasPerVault() public {
        uint256 g0 = gasleft();
        vm.prank(owner);
        emitter.batchHeartbeat(vaults);
        uint256 used = g0 - gasleft();
        emit log_named_uint("batchHeartbeat 10 vaults gas", used);
        emit log_named_uint("gas per vault heartbeat", used / 10);
        assertTrue(used / 10 < 60_000);
    }
}
