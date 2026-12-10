// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Script, console} from "forge-std/Script.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {AfterSignalVaultV2} from "../src/AfterSignalVaultV2.sol";
import {VaultFactory} from "../src/VaultFactory.sol";
import {InheritanceReactiveV2} from "../src/InheritanceReactiveV2.sol";
import {PriceOracleAdapter, MockOracle} from "../src/PriceOracle.sol";
import {MockStock, MockUSDC} from "../src/Mocks.sol";

/// @notice Deploy RSC on Reactive Lasna (5318007) or Reactive mainnet (1597).
/// Env: PRIVATE_KEY, DESTINATION_CHAIN_ID (84532 Base Sepolia / 421614 Arb Sepolia), RSC_FUNDING
contract DeployRSC is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        uint256 destChain = vm.envOr("DESTINATION_CHAIN_ID", uint256(84532));
        uint256 funding = vm.envOr("RSC_FUNDING", uint256(1 ether));
        vm.startBroadcast(pk);
        InheritanceReactiveV2 rsc = new InheritanceReactiveV2{value: funding}(destChain);
        vm.stopBroadcast();
        console.log("InheritanceReactiveV2:", address(rsc));
    }
}

/// @notice Deploy factory + oracle adapter + mocks on destination chain.
/// Env: PRIVATE_KEY, CALLBACK_PROXY, REACTIVE_CONTRACT, CREATION_FEE_WEI, ETH_USD_FEED (0 = mock)
contract DeployFactory is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address proxy = vm.envAddress("CALLBACK_PROXY");
        address rsc = vm.envAddress("REACTIVE_CONTRACT");
        uint256 fee = vm.envOr("CREATION_FEE_WEI", uint256(0));
        address ethFeed = vm.envOr("ETH_USD_FEED", address(0));
        vm.startBroadcast(pk);
        VaultFactory factory = new VaultFactory(IPayable(payable(proxy)), rsc, fee);
        if (ethFeed == address(0)) {
            MockOracle mock = new MockOracle(3000e8);
            ethFeed = address(mock);
            console.log("MockOracle (ETH $3000):", ethFeed);
        }
        PriceOracleAdapter oracle = new PriceOracleAdapter(ethFeed);
        MockStock stock = new MockStock();
        MockUSDC usdc = new MockUSDC();
        vm.stopBroadcast();
        console.log("VaultFactory:", address(factory));
        console.log("PriceOracleAdapter:", address(oracle));
        console.log("MockStock:", address(stock));
        console.log("MockUSDC:", address(usdc));
    }
}

/// @notice Create a demo vault via factory (60/30/10 splits, 2-of-3 guardians).
/// Env: PRIVATE_KEY, FACTORY, BENEFICIARY1..3, GUARDIAN1..3, INACTIVITY_SECS, GRACE_SECS, TIMELOCK_SECS, VAULT_FUNDING
contract CreateDemoVault is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        VaultFactory factory = VaultFactory(vm.envAddress("FACTORY"));
        AfterSignalVaultV2.Beneficiary[] memory b = new AfterSignalVaultV2.Beneficiary[](3);
        b[0] = AfterSignalVaultV2.Beneficiary(vm.envAddress("BENEFICIARY1"), 6000);
        b[1] = AfterSignalVaultV2.Beneficiary(vm.envAddress("BENEFICIARY2"), 3000);
        b[2] = AfterSignalVaultV2.Beneficiary(vm.envAddress("BENEFICIARY3"), 1000);
        address[] memory g = new address[](3);
        g[0] = vm.envAddress("GUARDIAN1");
        g[1] = vm.envAddress("GUARDIAN2");
        g[2] = vm.envAddress("GUARDIAN3");
        VaultFactory.VaultParams memory p = VaultFactory.VaultParams(
            b,
            g,
            2,
            vm.envOr("INACTIVITY_SECS", uint256(300)),
            vm.envOr("GRACE_SECS", uint256(120)),
            vm.envOr("TIMELOCK_SECS", uint256(60)),
            keccak256(abi.encodePacked("aftersignal-demo", block.timestamp))
        );
        uint256 funding = vm.envOr("VAULT_FUNDING", uint256(0.02 ether));
        vm.startBroadcast(pk);
        address vault = factory.createVault{value: funding}(p);
        vm.stopBroadcast();
        console.log("DemoVault:", vault);
        console.log("deadline:", AfterSignalVaultV2(payable(vault)).deadline());
        console.log("graceEnd:", AfterSignalVaultV2(payable(vault)).graceEnd());
    }
}

/// @notice Register a vault with the RSC (run on Lasna).
/// Env: PRIVATE_KEY, RSC, VAULT, VAULT_DEADLINE, VAULT_GRACE_END
contract WatchVault is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        InheritanceReactiveV2 rsc = InheritanceReactiveV2(payable(vm.envAddress("RSC")));
        vm.startBroadcast(pk);
        rsc.watchVault(vm.envAddress("VAULT"), vm.envUint("VAULT_DEADLINE"), vm.envUint("VAULT_GRACE_END"));
        vm.stopBroadcast();
        console.log("Watching vault:", vm.envAddress("VAULT"));
    }
}

import {AlertHub, GuardianMirrorReactive, ActivityDetectorReactive, PriceWatcherReactive, HeartbeatAggregatorReactive} from "../src/ReactiveFleet.sol";
import {ActivityEmitter} from "../src/ActivityEmitter.sol";

/// @notice Deploy AlertHub + ActivityEmitter on destination chain (Base/Arb Sepolia).
/// Env: PRIVATE_KEY, CALLBACK_PROXY, PRIMARY_RSC (guardian mirror address)
contract DeployHubEmitter is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        vm.startBroadcast(pk);
        AlertHub hub = new AlertHub(
            IPayable(payable(vm.envAddress("CALLBACK_PROXY"))), vm.envAddress("PRIMARY_RSC")
        );
        ActivityEmitter emitter = new ActivityEmitter();
        vm.stopBroadcast();
        console.log("AlertHub:", address(hub));
        console.log("ActivityEmitter:", address(emitter));
    }
}

/// @notice Deploy RSC fleet on Lasna. Env: PRIVATE_KEY, DESTINATION_CHAIN_ID, ALERT_HUB, FLEET_FUNDING
contract DeployFleet is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        uint256 dest = vm.envOr("DESTINATION_CHAIN_ID", uint256(84532));
        address hub = vm.envAddress("ALERT_HUB");
        uint256 funding = vm.envOr("FLEET_FUNDING", uint256(0.25 ether));
        vm.startBroadcast(pk);
        GuardianMirrorReactive gm = new GuardianMirrorReactive{value: funding}(dest, hub);
        ActivityDetectorReactive ad = new ActivityDetectorReactive{value: funding}(dest, hub);
        PriceWatcherReactive pw = new PriceWatcherReactive{value: funding}(dest, hub);
        HeartbeatAggregatorReactive ha = new HeartbeatAggregatorReactive{value: funding}(dest, hub);
        vm.stopBroadcast();
        console.log("GuardianMirrorReactive:", address(gm));
        console.log("ActivityDetectorReactive:", address(ad));
        console.log("PriceWatcherReactive:", address(pw));
        console.log("HeartbeatAggregatorReactive:", address(ha));
    }
}

import {ProofOfLife, EncryptedWill} from "../src/Novelty.sol";

/// @notice Deploy novelty modules for a vault. Env: PRIVATE_KEY, VAULT
///         (GraduatedDistributor/PortfolioExecutor need tranche/policy params — deploy via cast/factory flow, see NOVELTY.md)
contract DeployNovelty is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address vault = vm.envAddress("VAULT");
        vm.startBroadcast(pk);
        ProofOfLife pol = new ProofOfLife(vault);
        EncryptedWill will = new EncryptedWill(vault);
        vm.stopBroadcast();
        console.log("ProofOfLife:", address(pol));
        console.log("EncryptedWill:", address(will));
        console.log("Next: vault.setHook(ProofOfLife, true) as owner");
    }
}
