// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title AuditDisproof — counter-PoCs against the Aevum AUDIT-HUNT findings.
/// @notice Adversarial re-test: each test here tries to REFUTE or DOWNGRADE a
///         finding from AUDIT-HUNT.md. A test that PASSES means the hunt's
///         claim (as stated) does NOT hold in the form claimed, or the
///         behaviour is documented / self-consistent / recoverable.
///         POST-FIX (see AUDIT-FIX.md): the D-A2/A7 and D-A9b tests were
///         updated because the configs they relied on are now rejected at
///         creation / at giveFeedback; all other tests are unchanged.
import "forge-std/Test.sol";
import "../src/MilestoneEscrow.sol";
import "../src/AgentRegistry.sol";
import "../src/MockTUSD8.sol";

contract AuditDisproof is Test {
    MockTUSD8 token;
    MilestoneEscrow escrow;
    AgentRegistry registry;

    address payer = address(0xA11CE);
    address worker = address(0xB0B);
    address arbiter = address(0xA8817E2);
    address agent = address(0xA6E77);
    address stranger = address(0x57A);

    uint256 constant M1 = 100_000000; // 100 tUSD8
    uint256 constant M2 = 50_000000; // 50 tUSD8
    uint256 constant WINDOW = 1 days;

    function setUp() public {
        token = new MockTUSD8();
        escrow = new MilestoneEscrow(address(token));
        registry = new AgentRegistry();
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

    function _create(
        address worker_,
        address arbiter_,
        address agent_,
        uint256 cap,
        uint256 window
    ) internal returns (uint256 jobId) {
        vm.prank(payer);
        jobId = escrow.createJob(
            worker_, arbiter_, _amounts(), _deadlines(), agent_, cap, block.timestamp + 30 days, window
        );
    }

    function _submitApprove(uint256 jobId, uint256 idx) internal {
        vm.prank(worker);
        escrow.submitMilestone(jobId, idx);
        vm.prank(payer);
        escrow.approveMilestone(jobId, idx);
    }

    // ==================================================================
    // D-A8 — the overflow needs a window within `approvedAt` of uint256 max.
    //         Any realistic window — even a century — works fine.
    // ==================================================================

    /// A window of ~100 years releases normally: the overflow is not
    /// reachable by any plausible "large" value, only by near-max garbage.
    function testDisproof_A8_CenturyWindowReleasesFine() public {
        uint256 jobId = _create(worker, arbiter, agent, M1 + M2, 36500 days);
        _submitApprove(jobId, 0);
        vm.warp(block.timestamp + 36500 days + 1);
        escrow.releaseMilestone(jobId, 0);
        assertEq(token.balanceOf(worker), M1, "100-year window releases fine");
    }

    /// Exact threshold: overflow happens iff window > type(uint256).max -
    /// approvedAt. With approvedAt ~= 1.8e9 (2027), the vulnerable band is
    /// only ~1.8e9 wide out of 2^256 — the caller must pick a window within
    /// ~57 years of the maximum uint256. A window one second below the
    /// threshold does NOT panic: dispute works normally.
    function testDisproof_A8_WindowJustBelowOverflowThresholdDoesNotPanic() public {
        vm.warp(1_800_000_000); // realistic "now"
        uint256 window = type(uint256).max - 1_800_000_000; // approvedAt + window == max exactly
        uint256 jobId = _create(worker, arbiter, agent, M1 + M2, window);
        _submitApprove(jobId, 0); // approvedAt == 1_800_000_000
        assertEq(escrow.getMilestone(jobId, 0).approvedAt, 1_800_000_000);
        // No panic: approvedAt + window == type(uint256).max, not max + 1.
        vm.prank(payer);
        escrow.disputeMilestone(jobId, 0);
        assertEq(uint8(escrow.getMilestone(jobId, 0).status), uint8(MilestoneEscrow.Status.Disputed));
    }

    // ==================================================================
    // D-A3 — window 0 is self-consistent instant release, not a defect:
    //         no funds lock, no stuck milestone, M2 stays live.
    // ==================================================================
    function testDisproof_A3_ZeroWindowIsSelfConsistentInstantRelease() public {
        uint256 jobId = _create(worker, arbiter, agent, M1 + M2, 0);
        vm.prank(worker);
        escrow.submitMilestone(jobId, 0);
        vm.prank(payer);
        escrow.approveMilestone(jobId, 0);
        // Same-block release: window 0 means "release immediately" — exactly
        // what the parameter value says. Nothing is locked or lost.
        escrow.releaseMilestone(jobId, 0);
        assertEq(token.balanceOf(worker), M1);
        assertEq(token.balanceOf(address(escrow)), M2, "nothing stuck; M2 still live");
        vm.prank(payer);
        escrow.cancelJob(jobId);
        assertEq(token.balanceOf(payer), 1_000_000000 - M1, "M2 refunded in full via cancel");
    }

    // ==================================================================
    // D-A5 — refundMilestone works exactly as its natspec documents
    //         ("a single milestone the worker never submitted in time"),
    //         and the Submitted case loses no funds (cancel escape).
    // ==================================================================
    function testDisproof_A5_RefundWorksAsDocumentedForNeverSubmitted() public {
        uint256 jobId = _create(worker, arbiter, agent, M1 + M2, WINDOW);
        vm.warp(block.timestamp + 8 days); // past M1 deadline, never submitted
        vm.prank(payer);
        escrow.refundMilestone(jobId, 0);
        assertEq(token.balanceOf(payer), 1_000_000000 - M2);
        assertEq(uint8(escrow.getMilestone(jobId, 1).status), uint8(MilestoneEscrow.Status.Pending));
    }

    function testDisproof_A5_SubmittedPastDeadlineLosesNoFunds() public {
        uint256 jobId = _create(worker, arbiter, agent, M1 + M2, WINDOW);
        vm.prank(worker);
        escrow.submitMilestone(jobId, 0);
        vm.warp(block.timestamp + 8 days); // past M1 deadline, submitted on time
        vm.prank(payer);
        escrow.cancelJob(jobId);
        assertEq(token.balanceOf(payer), 1_000_000000, "no funds lost; only granularity lost");
    }

    // ==================================================================
    // D-A6 — cancelJob behaves EXACTLY as its natspec documents:
    //         "Refunds every milestone still Pending or Submitted.
    //         Approved/Disputed milestones must resolve normally, so an
    //         approval can never be silently clawed back." The PoC proves
    //         documented behaviour, not a deviation from it.
    // ==================================================================
    function testDisproof_A6_CancelMatchesDocumentedNatspec() public {
        uint256 jobId = _create(worker, arbiter, agent, M1 + M2, WINDOW);
        vm.prank(worker);
        escrow.submitMilestone(jobId, 0);
        vm.prank(payer);
        escrow.approveMilestone(jobId, 0);
        vm.prank(payer);
        escrow.cancelJob(jobId);
        // Only Pending M2 refunded; Approved M1 untouched, still releasable.
        assertEq(token.balanceOf(payer), 1_000_000000 - M1);
        assertEq(uint8(escrow.getMilestone(jobId, 0).status), uint8(MilestoneEscrow.Status.Approved));
        vm.warp(block.timestamp + WINDOW + 1);
        escrow.releaseMilestone(jobId, 0);
        assertEq(token.balanceOf(worker), M1, "approved milestone still pays out after cancel");
    }

    // ==================================================================
    // D-A9b — POST-FIX: the "permanent getSummary DoS" is no longer even
    //         constructible — giveFeedback rejects values outside -100..100,
    //         so two max reviews can never be stored. The caller trust
    //         filter still works: dropping an untrusted reviewer from the
    //         list leaves a correct summary from the trusted reviewer only.
    // ==================================================================
    function testDisproof_A9b_SumOverflowNoLongerConstructible() public {
        vm.prank(agent);
        uint256 id = registry.register("https://example.com/agent.json");
        vm.prank(worker);
        vm.expectRevert("value out of range");
        registry.giveFeedback(id, type(int256).max, 0, bytes32("q"), bytes32(0), "", "", bytes32(0));
        vm.prank(payer);
        registry.giveFeedback(id, 100, 0, bytes32("q"), bytes32(0), "", "", bytes32(0));
        vm.prank(worker);
        registry.giveFeedback(id, 100, 0, bytes32("q"), bytes32(0), "", "", bytes32(0));

        // Summary over both capped reviews works — no overflow possible.
        address[] memory both = new address[](2);
        both[0] = payer;
        both[1] = worker;
        (uint256 countBoth, int256 meanBoth) = registry.getSummary(id, both);
        assertEq(countBoth, 2);
        assertEq(meanBoth, 100);

        // Same agent, same stored feedback — caller drops one reviewer from
        // the trusted list and the summary follows the filter.
        address[] memory trustedOnly = new address[](1);
        trustedOnly[0] = payer;
        (uint256 count, int256 mean) = registry.getSummary(id, trustedOnly);
        assertEq(count, 1);
        assertEq(mean, 100, "summary follows the caller trust filter");
    }

    // ==================================================================
    // D-A9c — sybil reviews are invisible to any caller that does not put
    //         the sybil addresses in its trusted list. The trust filter is
    //         the mitigation; permissionless feedback is the EIP-8004 design.
    // ==================================================================
    function testDisproof_A9c_SybilOnlyCountsIfCallerTrustsSybils() public {
        vm.prank(agent);
        uint256 id = registry.register("https://example.com/agent.json");
        vm.prank(payer);
        registry.giveFeedback(id, 100, 0, bytes32("q"), bytes32(0), "", "", bytes32(0));
        for (uint256 i = 0; i < 10; i++) {
            vm.prank(address(uint160(0x1000 + i)));
            registry.giveFeedback(id, -100, 0, bytes32("q"), bytes32(0), "", "", bytes32(0));
        }
        address[] memory trustedOnly = new address[](1);
        trustedOnly[0] = payer;
        (uint256 count, int256 mean) = registry.getSummary(id, trustedOnly);
        assertEq(count, 1);
        assertEq(mean, 100, "sybil reviews invisible to a caller that does not trust them");
    }

    // ==================================================================
    // D-A10 — with a standard ERC20 (MockTUSD8 mirrors official tUSD8:
    //         6 decimals, no fee), the deposit arrives exact and every
    //         release succeeds. The fee-token case needs a different token
    //         than the one this deployment uses.
    // ==================================================================
    function testDisproof_A10_StandardTokenExactDepositAndFullRelease() public {
        // NOTE: warp targets are absolute from a once-captured t0 — re-reading
        // block.timestamp in the test frame after vm.warp is stale in this
        // Foundry version (verified with a minimal repro); the escrow itself
        // sees the warped time correctly.
        uint256 t0 = block.timestamp;
        uint256 jobId = _create(worker, arbiter, address(0), 0, WINDOW);
        assertEq(token.balanceOf(address(escrow)), M1 + M2, "deposit arrives exact, no fee skimmed");
        _submitApprove(jobId, 0);
        vm.warp(t0 + WINDOW + 1);
        escrow.releaseMilestone(jobId, 0);
        vm.prank(worker);
        escrow.submitMilestone(jobId, 1);
        vm.prank(payer);
        escrow.approveMilestone(jobId, 1);
        vm.warp(t0 + 2 * (WINDOW + 1)); // approvedAt(M1) + WINDOW + 1
        escrow.releaseMilestone(jobId, 1);
        assertEq(token.balanceOf(worker), M1 + M2, "both milestones pay in full");
        assertEq(token.balanceOf(address(escrow)), 0, "nothing stuck");
    }

    // ==================================================================
    // D-A2/A7 (severity support) — POST-FIX: role confusion is now rejected
    //         at creation, not merely visible on-chain. A valid job's roles
    //         remain readable via jobs(jobId) before the worker starts.
    // ==================================================================
    function testDisproof_A2A7_RoleConfusionRejectedAtCreation() public {
        // arbiter == payer: rejected.
        vm.prank(payer);
        vm.expectRevert("arbiter not neutral");
        escrow.createJob(
            worker, payer, _amounts(), _deadlines(), agent, M1 + M2, block.timestamp + 30 days, WINDOW
        );
        // agent == worker: rejected.
        vm.prank(payer);
        vm.expectRevert("agent cannot be worker");
        escrow.createJob(
            worker, arbiter, _amounts(), _deadlines(), worker, M1 + M2, block.timestamp + 30 days, WINDOW
        );
        // Valid config: roles readable on-chain before any work.
        uint256 jobId = _create(worker, arbiter, agent, M1 + M2, WINDOW);
        (address payer_, address worker_, address arbiter_, address agent_,,,,,,,,,) =
            escrow.jobs(jobId);
        assertEq(payer_, payer);
        assertEq(worker_, worker);
        assertEq(arbiter_, arbiter);
        assertEq(agent_, agent);
        bool selfDealing = (arbiter_ == payer_ || arbiter_ == worker_ || arbiter_ == agent_ || agent_ == worker_);
        assertFalse(selfDealing, "valid config has no self-dealing roles");
    }
}
