// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {AfterSignalVaultV2} from "../src/AfterSignalVaultV2.sol";
import {VaultFactory} from "../src/VaultFactory.sol";
import {PriceOracleAdapter, MockOracle} from "../src/PriceOracle.sol";
import {MockStock} from "../src/Mocks.sol";
import {MockSystem} from "./MockSystem.sol";

contract FactoryOracleTest is Test {
    address internal constant SYSTEM_ADDR = 0x8888888888888888888888888888888888888888;
    VaultFactory internal factory;
    address internal owner = makeAddr("owner");
    address internal alice = makeAddr("alice");
    address internal rsc = makeAddr("rsc");

    function setUp() public {
        vm.warp(1_800_000_000);
        MockSystem impl = new MockSystem();
        vm.etch(SYSTEM_ADDR, address(impl).code);
        factory = new VaultFactory(IPayable(payable(SYSTEM_ADDR)), rsc, 0.001 ether);
        vm.deal(owner, 100 ether);
    }

    function _params(bytes32 salt) internal view returns (VaultFactory.VaultParams memory p) {
        AfterSignalVaultV2.Beneficiary[] memory b = new AfterSignalVaultV2.Beneficiary[](1);
        b[0] = AfterSignalVaultV2.Beneficiary(alice, 10_000);
        address[] memory g = new address[](0);
        p = VaultFactory.VaultParams(b, g, 0, 30 days, 7 days, 1 days, salt);
    }

    function testCreateVaultRegistry() public {
        vm.prank(owner);
        address v = factory.createVault{value: 0.011 ether}(_params(bytes32("s1")));
        assertTrue(factory.isVault(v));
        assertEq(factory.vaultOwner(v), owner);
        assertEq(factory.vaultCount(), 1);
        assertEq(factory.vaultsOf(owner)[0], v);
        assertEq(AfterSignalVaultV2(payable(v)).owner(), owner);
        assertEq(v.balance, 0.01 ether); // excess forwarded as fee funding
        assertEq(address(factory).balance, 0.001 ether); // creation fee kept
    }

    function testPredictMatchesCreate2() public {
        VaultFactory.VaultParams memory p = _params(bytes32("predict"));
        address predicted = factory.predictVault(owner, p);
        vm.prank(owner);
        address v = factory.createVault{value: 0.001 ether}(p);
        assertEq(v, predicted);
    }

    function testCreateVaultInsufficientFee() public {
        vm.prank(owner);
        vm.expectRevert();
        factory.createVault{value: 0.0001 ether}(_params(bytes32("s2")));
    }

    function testSameSaltSameUserReverts() public {
        vm.startPrank(owner);
        factory.createVault{value: 0.001 ether}(_params(bytes32("dup")));
        vm.expectRevert();
        factory.createVault{value: 0.001 ether}(_params(bytes32("dup")));
        vm.stopPrank();
    }

    function testSameSaltDifferentUserOk() public {
        address other = makeAddr("other");
        vm.deal(other, 1 ether);
        vm.prank(owner);
        address v1 = factory.createVault{value: 0.001 ether}(_params(bytes32("same")));
        vm.prank(other);
        address v2 = factory.createVault{value: 0.001 ether}(_params(bytes32("same")));
        assertTrue(v1 != v2);
        assertEq(factory.vaultCount(), 2);
    }

    function testFeeCapAndWithdraw() public {
        vm.expectRevert();
        factory.setCreationFee(0.06 ether);
        vm.prank(owner);
        factory.createVault{value: 0.001 ether}(_params(bytes32("s3")));
        uint256 before = alice.balance;
        factory.withdrawFees(alice);
        assertEq(alice.balance, before + 0.001 ether);
    }

    function testFactoryOnlyOwnerAdmin() public {
        vm.prank(alice);
        vm.expectRevert();
        factory.setCreationFee(0);
    }

    // ------------------------------------------------------------------ oracle
    function _oracle() internal returns (PriceOracleAdapter adapter, MockOracle ethFeed, MockStock stock) {
        ethFeed = new MockOracle(3000e8); // ETH $3,000
        adapter = new PriceOracleAdapter(address(ethFeed));
        stock = new MockStock();
        MockOracle stockFeed = new MockOracle(133_15e6); // $133.15 with 8dp = 13315000000
        stockFeed.setAnswer(13315e6);
        adapter.setFeed(address(stock), address(stockFeed));
        adapter.setUnderlyingRef(address(stock), 130e8); // underlying $130
    }

    function testOracleEthValue() public {
        (PriceOracleAdapter adapter,,) = _oracle();
        assertEq(adapter.ethPrice8(), 3000e8);
        assertEq(adapter.ethValue8(2 ether), 6000e8);
    }

    function testOracleTokenValueAndPortfolio() public {
        (PriceOracleAdapter adapter,, MockStock stock) = _oracle();
        assertEq(adapter.tokenPrice8(address(stock)), 13315e6);
        assertEq(adapter.tokenValue8(address(stock), 10 ether), 13315e7);
        address[] memory tokens = new address[](1);
        tokens[0] = address(stock);
        uint256[] memory amounts = new uint256[](1);
        amounts[0] = 10 ether;
        assertEq(adapter.portfolioValue8(1 ether, tokens, amounts), 3000e8 + 13315e7);
    }

    function testOraclePremiumBps() public {
        (PriceOracleAdapter adapter,, MockStock stock) = _oracle();
        // (133.15 - 130) / 130 = 2.423% = 242 bps
        assertEq(adapter.premiumBps(address(stock)), 242);
    }

    function testOracleStaleReverts() public {
        (PriceOracleAdapter adapter, MockOracle ethFeed,) = _oracle();
        ethFeed.setUpdatedAt(block.timestamp - 2 days);
        vm.expectRevert();
        adapter.ethPrice8();
    }

    function testOracleInvalidPriceReverts() public {
        (PriceOracleAdapter adapter, MockOracle ethFeed,) = _oracle();
        ethFeed.setAnswer(0);
        vm.expectRevert();
        adapter.ethPrice8();
    }

    function testOracleNoFeedReverts() public {
        (PriceOracleAdapter adapter,,) = _oracle();
        vm.expectRevert();
        adapter.tokenPrice8(alice);
    }

    function testOracleAdminOnlyOwner() public {
        (PriceOracleAdapter adapter,,) = _oracle();
        vm.prank(alice);
        vm.expectRevert();
        adapter.setMaxStaleness(1);
    }
}
