// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../src/MilestoneEscrow.sol";
import "../src/MockTUSD8.sol";

contract MilestoneEscrowTest is Test {
    MockTUSD8 token;
    MilestoneEscrow escrow;

    address payer = address(0xA11CE);
    address worker = address(0xB0B);
    address arbiter = address(0xA8817E2);
    address agent = address(0xA6E77);

    uint256 constant M1 = 100_000000; // 100 tUSD8 (6 decimals)
    uint256 constant M2 = 50_000000; // 50 tUSD8
    uint256 constant WINDOW = 1 days;

    function setUp() public {
        token = new MockTUSD8();
        escrow = new MilestoneEscrow(address(token));
        token.mint(payer, 1_000_000000);
        vm.prank(payer);
        token.approve(address(escrow), type(uint256).max);
    }

    function _amounts() internal pure returns (uint256[] memory a) {
        a = new uint256[](2);
        a[0] = M1;
        a[1] = M2;
    }

    function _deadlines() internal view returns (uint256[] memory d) {
        d = new uint256[](2);
        d[0] = block.timestamp + 7 days;
        d[1] = block.timestamp + 14 days;
    }

    function _createJob() internal returns (uint256 jobId) {
        vm.prank(payer);
        jobId = escrow.createJob(
            worker, arbiter, _amounts(), _deadlines(), agent, M1 + M2, block.timestamp + 30 days, WINDOW
        );
    }

    // --- happy path ---

    function testCreateJobLocksFullDeposit() public {
        _createJob();
        assertEq(token.balanceOf(address(escrow)), M1 + M2);
        assertEq(token.balanceOf(payer), 1_000_000000 - (M1 + M2));
    }

    function testFullFlowSubmitApproveRelease() public {
        uint256 jobId = _createJob();
        vm.prank(worker);
        escrow.submitMilestone(jobId, 0);
        vm.prank(payer);
        escrow.approveMilestone(jobId, 0);

        vm.expectRevert("dispute window open");
        escrow.releaseMilestone(jobId, 0);

        vm.warp(block.timestamp + WINDOW + 1);
        escrow.releaseMilestone(jobId, 0);
        assertEq(token.balanceOf(worker), M1);
        assertEq(uint8(escrow.getMilestone(jobId, 0).status), uint8(MilestoneEscrow.Status.Released));
    }

    // --- agent scoping ---

    function testAgentCanApproveWithinCapAndExpiry() public {
        uint256 jobId = _createJob();
        vm.prank(worker);
        escrow.submitMilestone(jobId, 0);
        vm.prank(agent);
        escrow.approveMilestone(jobId, 0);
        assertEq(uint8(escrow.getMilestone(jobId, 0).status), uint8(MilestoneEscrow.Status.Approved));
    }

    function testAgentCannotApproveOverCap() public {
        // agent cap covers only M1, not M1+M2
        vm.prank(payer);
        uint256 jobId = escrow.createJob(
            worker, arbiter, _amounts(), _deadlines(), agent, M1, block.timestamp + 30 days, WINDOW
        );
        vm.prank(worker);
        escrow.submitMilestone(jobId, 0);
        vm.prank(agent);
        escrow.approveMilestone(jobId, 0); // uses full cap
        vm.prank(worker);
        escrow.submitMilestone(jobId, 1);
        vm.prank(agent);
        vm.expectRevert("agent cap exceeded");
        escrow.approveMilestone(jobId, 1);
        // payer can still approve directly
        vm.prank(payer);
        escrow.approveMilestone(jobId, 1);
    }

    function testAgentCannotApproveAfterExpiry() public {
        uint256 jobId = _createJob();
        vm.prank(worker);
        escrow.submitMilestone(jobId, 0);
        vm.warp(block.timestamp + 31 days);
        vm.prank(agent);
        vm.expectRevert("agent expired");
        escrow.approveMilestone(jobId, 0);
    }

    function testRevokeAgentBlocksApproval() public {
        uint256 jobId = _createJob();
        vm.prank(payer);
        escrow.revokeAgent(jobId);
        vm.prank(worker);
        escrow.submitMilestone(jobId, 0);
        vm.prank(agent);
        vm.expectRevert("agent revoked");
        escrow.approveMilestone(jobId, 0);
    }

    function testAgentCannotMoveFundsOrChangeJob() public {
        uint256 jobId = _createJob();
        // agent is not payer/worker/arbiter for any privileged money path
        vm.prank(agent);
        vm.expectRevert("only payer");
        escrow.disputeMilestone(jobId, 0);
        vm.prank(agent);
        vm.expectRevert("only arbiter");
        escrow.resolveDispute(jobId, 0, true);
        vm.prank(agent);
        vm.expectRevert("only payer");
        escrow.cancelJob(jobId);
    }

    // --- dispute ---

    function testDisputeThenArbiterPaysWorker() public {
        uint256 jobId = _createJob();
        vm.prank(worker);
        escrow.submitMilestone(jobId, 0);
        vm.prank(payer);
        escrow.approveMilestone(jobId, 0);
        vm.prank(payer);
        escrow.disputeMilestone(jobId, 0);
        vm.prank(arbiter);
        escrow.resolveDispute(jobId, 0, true);
        assertEq(token.balanceOf(worker), M1);
    }

    function testDisputeThenArbiterRefundsPayer() public {
        uint256 jobId = _createJob();
        vm.prank(worker);
        escrow.submitMilestone(jobId, 0);
        vm.prank(payer);
        escrow.approveMilestone(jobId, 0);
        vm.prank(payer);
        escrow.disputeMilestone(jobId, 0);
        vm.prank(arbiter);
        escrow.resolveDispute(jobId, 0, false);
        assertEq(token.balanceOf(payer), 1_000_000000 - M2); // M1 refunded, M2 still locked
    }

    function testDisputeAfterWindowClosedReverts() public {
        uint256 jobId = _createJob();
        vm.prank(worker);
        escrow.submitMilestone(jobId, 0);
        vm.prank(payer);
        escrow.approveMilestone(jobId, 0);
        vm.warp(block.timestamp + WINDOW + 1);
        vm.prank(payer);
        vm.expectRevert("window closed");
        escrow.disputeMilestone(jobId, 0);
    }

    // --- refunds / cancel ---

    function testRefundAfterDeadline() public {
        uint256 jobId = _createJob();
        vm.warp(block.timestamp + 8 days); // past M1 deadline, never submitted
        vm.prank(payer);
        escrow.refundMilestone(jobId, 0);
        assertEq(token.balanceOf(payer), 1_000_000000 - M2);
    }

    function testCancelRefundsPendingOnly() public {
        uint256 jobId = _createJob();
        vm.prank(worker);
        escrow.submitMilestone(jobId, 0);
        vm.prank(payer);
        escrow.approveMilestone(jobId, 0);
        // cancel refunds only Pending/Submitted (M2); Approved M1 stays locked
        vm.prank(payer);
        escrow.cancelJob(jobId);
        assertEq(token.balanceOf(payer), 1_000_000000 - M1);
        // M1 can still be released after its window
        vm.warp(block.timestamp + WINDOW + 1);
        escrow.releaseMilestone(jobId, 0);
        assertEq(token.balanceOf(worker), M1);
    }

    // --- guards ---

    function testCannotDoubleRelease() public {
        uint256 jobId = _createJob();
        vm.prank(worker);
        escrow.submitMilestone(jobId, 0);
        vm.prank(payer);
        escrow.approveMilestone(jobId, 0);
        vm.warp(block.timestamp + WINDOW + 1);
        escrow.releaseMilestone(jobId, 0);
        vm.expectRevert("not approved");
        escrow.releaseMilestone(jobId, 0);
    }

    function testOnlyWorkerSubmits() public {
        uint256 jobId = _createJob();
        vm.prank(payer);
        vm.expectRevert("only worker");
        escrow.submitMilestone(jobId, 0);
    }

    function testCreateJobRejectsZeroMilestones() public {
        vm.prank(payer);
        vm.expectRevert("no milestones");
        escrow.createJob(
            worker, arbiter, new uint256[](0), new uint256[](0), address(0), 0, 0, WINDOW
        );
    }

    function testCreateJobRejectsInsufficientBalance() public {
        address poor = address(0xBEEF);
        token.mint(poor, 1_000000);
        vm.prank(poor);
        token.approve(address(escrow), type(uint256).max);
        vm.prank(poor);
        vm.expectRevert("insufficient balance");
        escrow.createJob(worker, arbiter, _amounts(), _deadlines(), address(0), 0, 0, WINDOW);
    }
}
