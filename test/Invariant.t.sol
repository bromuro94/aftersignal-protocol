// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {AfterSignalVaultV2} from "../src/AfterSignalVaultV2.sol";
import {MockSystem} from "./MockSystem.sol";

/// @dev Handler driving random owner/guardian/time actions against one vault.
contract VaultHandler is Test {
    AfterSignalVaultV2 public vault;
    address public owner;
    address[] public beneficiaries;
    address[] public guardians;
    uint256 public totalDeposited;
    uint256 public totalWithdrawn;
    uint256 public totalClaimed;

    constructor(AfterSignalVaultV2 vault_, address owner_, address[] memory bens, address[] memory guards) {
        vault = vault_;
        owner = owner_;
        beneficiaries = bens;
        guardians = guards;
    }

    function deposit(uint96 amount) external {
        if (vault.released() || vault.paused()) return;
        amount = uint96(bound(amount, 0, 5 ether));
        vm.deal(owner, amount);
        vm.prank(owner);
        vault.deposit{value: amount}();
        totalDeposited += amount;
    }

    function withdraw(uint96 amount) external {
        if (vault.released()) return;
        uint256 bal = vault.inheritanceBalance();
        if (bal == 0) return;
        amount = uint96(bound(amount, 0, bal));
        vm.prank(owner);
        vault.withdraw(amount);
        totalWithdrawn += amount;
    }

    function heartbeat() external {
        if (vault.released()) return;
        vm.prank(owner);
        vault.heartbeat();
    }

    function attest(uint8 idx) external {
        if (vault.released() || guardians.length == 0) return;
        vm.prank(guardians[idx % guardians.length]);
        vault.guardianAttestAlive();
    }

    function veto(uint8 idx) external {
        if (vault.released() || guardians.length == 0) return;
        if (block.timestamp < vault.deadline() || block.timestamp >= vault.graceEnd()) return;
        vm.prank(guardians[idx % guardians.length]);
        vault.guardianVeto();
    }

    function warp(uint32 secs) external {
        secs = uint32(bound(secs, 0, 40 days));
        vm.warp(block.timestamp + secs);
    }

    function release() external {
        if (vault.released() || vault.paused()) return;
        if (block.timestamp < vault.graceEnd()) return;
        vault.triggerRelease();
    }

    function claim(uint8 idx) external {
        address b = beneficiaries[idx % beneficiaries.length];
        uint256 amount = vault.claimableEth(b);
        if (amount == 0) return;
        vm.prank(b);
        vault.claim();
        totalClaimed += amount;
    }
}

contract InvariantTest is Test {
    address internal constant SYSTEM_ADDR = 0x8888888888888888888888888888888888888888;
    AfterSignalVaultV2 internal vault;
    VaultHandler internal handler;
    address internal owner = makeAddr("owner");
    address[] internal bens;
    uint256 internal feeFunding = 0.05 ether;

    function setUp() public {
        vm.warp(1_800_000_000);
        MockSystem impl = new MockSystem();
        vm.etch(SYSTEM_ADDR, address(impl).code);
        bens.push(makeAddr("alice"));
        bens.push(makeAddr("bob"));
        bens.push(makeAddr("carol"));
        AfterSignalVaultV2.Beneficiary[] memory b = new AfterSignalVaultV2.Beneficiary[](3);
        b[0] = AfterSignalVaultV2.Beneficiary(bens[0], 6000);
        b[1] = AfterSignalVaultV2.Beneficiary(bens[1], 3000);
        b[2] = AfterSignalVaultV2.Beneficiary(bens[2], 1000);
        address[] memory g = new address[](2);
        g[0] = makeAddr("g1");
        g[1] = makeAddr("g2");
        vm.deal(owner, 100 ether);
        vm.prank(owner);
        vault = new AfterSignalVaultV2{value: feeFunding}(
            owner, IPayable(payable(SYSTEM_ADDR)), makeAddr("rsc"), b, g, 2, 30 days, 7 days, 1 days
        );
        handler = new VaultHandler(vault, owner, bens, g);
        targetContract(address(handler));
    }

    /// Inheritance ETH is always fully accounted: vault balance =
    /// fee funding + unreleased inheritance + unclaimed claims.
    function invariant_ethAccounting() public view {
        uint256 claims;
        for (uint256 i = 0; i < bens.length; i++) claims += vault.claimableEth(bens[i]);
        assertEq(address(vault).balance, feeFunding + vault.inheritanceBalance() + claims);
    }

    /// Deposited = withdrawn + still-held (inheritance + claims) + claimed.
    function invariant_conservation() public view {
        uint256 claims;
        for (uint256 i = 0; i < bens.length; i++) claims += vault.claimableEth(bens[i]);
        assertEq(
            handler.totalDeposited(),
            handler.totalWithdrawn() + vault.inheritanceBalance() + claims + handler.totalClaimed()
        );
    }

    /// Release can only happen at/after grace end of the final heartbeat.
    function invariant_noEarlyRelease() public view {
        if (vault.released()) {
            assertTrue(block.timestamp >= vault.graceEnd() || vault.lastHeartbeat() + 37 days <= block.timestamp);
        }
    }
}
