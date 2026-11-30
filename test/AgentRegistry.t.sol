// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../src/AgentRegistry.sol";

contract AgentRegistryTest is Test {
    AgentRegistry registry;
    address owner = address(0xA6E77);
    address client = address(0xC11E77);

    function setUp() public {
        registry = new AgentRegistry();
    }

    function testRegisterReturnsIncrementalId() public {
        vm.prank(owner);
        uint256 id = registry.register("https://example.com/agent.json");
        assertEq(id, 1);
        (address o, string memory uri, uint256 at) = registry.agents(id);
        assertEq(o, owner);
        assertEq(uri, "https://example.com/agent.json");
        assertGt(at, 0);
    }

    function testOwnerCannotReviewOwnAgent() public {
        vm.prank(owner);
        uint256 id = registry.register("https://example.com/agent.json");
        vm.prank(owner);
        vm.expectRevert("cannot review own agent");
        registry.giveFeedback(id, 90, 0, bytes32("quality"), bytes32("delivery"), "", "", bytes32(0));
    }

    function testFeedbackSummaryFiltersByTrustedClients() public {
        vm.prank(owner);
        uint256 id = registry.register("https://example.com/agent.json");
        address stranger = address(0x57A);
        vm.prank(client);
        registry.giveFeedback(id, 80, 0, bytes32("quality"), bytes32(0), "", "", bytes32(0));
        vm.prank(stranger);
        registry.giveFeedback(id, 10, 0, bytes32("quality"), bytes32(0), "", "", bytes32(0));

        address[] memory trusted = new address[](1);
        trusted[0] = client;
        (uint256 count, int256 mean) = registry.getSummary(id, trusted);
        assertEq(count, 1);
        assertEq(mean, 80);
    }

    function testGetSummaryRequiresNonEmptyClientList() public {
        vm.prank(owner);
        uint256 id = registry.register("https://example.com/agent.json");
        vm.expectRevert("client list empty");
        registry.getSummary(id, new address[](0));
    }
}
