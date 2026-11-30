// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Script.sol";
import "../src/AgentRegistry.sol";
import "../src/MilestoneEscrow.sol";

/// @notice Deploy AgentRegistry + MilestoneEscrow to Aevum testnet (chain 44005).
/// @dev TUSD8 is NOT deployed by this script — it uses the official testnet
///      tUSD8. Override with env TUSD8_ADDRESS if the official address changes.
///      NEVER put a mainnet key in .env. Testnet key only.
///
///      forge script script/Deploy.s.sol --rpc-url aevum --broadcast --verify \
///        --verifier blockscout --verifier-url https://explorer-test.qday.info/api
contract Deploy is Script {
    // Official tUSD8 on Aevum testnet, verified on-chain 2026-11-19:
    // name/symbol "tUSD8", 6 decimals, 398 holders on explorer-test.qday.info.
    address constant DEFAULT_TUSD8 = 0x456569838f1d43009A91ebA4263147Afd7233483;

    function run() external {
        address tusd8 = vm.envOr("TUSD8_ADDRESS", DEFAULT_TUSD8);
        require(tusd8 != address(0), "zero tUSD8");

        vm.startBroadcast();

        AgentRegistry registry = new AgentRegistry();
        MilestoneEscrow escrow = new MilestoneEscrow(tusd8);

        vm.stopBroadcast();

        console.log("chainId:      ", block.chainid);
        console.log("tUSD8:        ", tusd8);
        console.log("AgentRegistry:", address(registry));
        console.log("MilestoneEscrow:", address(escrow));

        string memory json = string.concat(
            "{\n",
            '  "chainId": 44005,\n',
            '  "chainName": "QDay Aevum Testnet",\n',
            '  "rpcUrl": "https://rpc-test.qday.info",\n',
            '  "explorer": "https://explorer-test.qday.info",\n',
            '  "tUSD8": "',
            vm.toString(tusd8),
            '",\n',
            '  "agentRegistry": "',
            vm.toString(address(registry)),
            '",\n',
            '  "milestoneEscrow": "',
            vm.toString(address(escrow)),
            '"\n}\n'
        );
        vm.writeFile("deployments/aevum-testnet.json", json);
        console.log("wrote deployments/aevum-testnet.json");
    }
}
