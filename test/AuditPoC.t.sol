// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title AuditPoC — attacker PoCs for the Aevum MilestoneEscrow / AgentRegistry hunt.
/// @notice Local-only Foundry PoCs. Post-fix (see AUDIT-FIX.md) the tests
///         prefixed `testFix_` are REGRESSION tests: they PASS when the fix
///         holds, i.e. the old exploit path now reverts or is harmless.
///         Tests that still assert documented by-design behaviour (A3, A5,
///         A6, A9c, A10) and the CLEAN checks are unchanged from the hunt.
///         src/ was fixed, not the exploit — the old exploit bodies were
///         replaced, not kept alongside the fix.
import "forge-std/Test.sol";
import "../src/MilestoneEscrow.sol";
import "../src/AgentRegistry.sol";
import "../src/MockTUSD8.sol";

// --- helper tokens (test-only, defined here so src/ stays untouched) ---

/// @notice ERC20 that takes a 10% fee on every transfer (fee vanishes).
contract FeeToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        return true;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        require(balanceOf[msg.sender] >= amount, "insufficient balance");
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += (amount * 90) / 100;
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        require(allowance[from][msg.sender] >= amount, "allowance exceeded");
        require(balanceOf[from] >= amount, "insufficient balance");
        allowance[from][msg.sender] -= amount;
        balanceOf[from] -= amount;
        balanceOf[to] += (amount * 90) / 100;
        return true;
    }
}

/// @notice ERC20 that silently returns false instead of reverting.
contract FalseToken {
    mapping(address => uint256) public balanceOf;

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
    }

    function approve(address, uint256) external returns (bool) {
        return true;
    }

    function transfer(address, uint256) external returns (bool) {
        return false;
    }

    function transferFrom(address, address, uint256) external returns (bool) {
        return false;
    }
}

/// @notice ERC20 that tries to re-enter releaseMilestone() mid-transfer.
contract EvilToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    address public escrowAddr;
    uint256 public jobId;
    bool public attacked;

    function setTarget(address esc, uint256 jid) external {
        escrowAddr = esc;
        jobId = jid;
    }

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        return true;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        // Reentrancy attempt: release again while the outer release is mid-flight.
        if (!attacked && escrowAddr != address(0)) {
            attacked = true;
            try MilestoneEscrow(escrowAddr).releaseMilestone(jobId, 0) {} catch {}
        }
        require(balanceOf[msg.sender] >= amount, "insufficient balance");
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        require(allowance[from][msg.sender] >= amount, "allowance exceeded");
        require(balanceOf[from] >= amount, "insufficient balance");
        allowance[from][msg.sender] -= amount;
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        return true;
    }
}

contract AuditPoC is Test {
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
    // A1 — REGRESSION (post-fix): arbiter == address(0) is rejected at
    //         creation, so no job can ever reach the locked-Disputed state.
    // ==================================================================
    function testFix_A1_ZeroArbiterRejected() public {
        vm.prank(payer);
        vm.expectRevert("zero arbiter");
        escrow.createJob(
            worker, address(0), _amounts(), _deadlines(), agent, M1 + M2, block.timestamp + 30 days, WINDOW
        );
        // A valid arbiter still creates fine (sanity: the fix is a check,
        // not a blanket rejection).
        uint256 jobId = _create(worker, arbiter, agent, M1 + M2, WINDOW);
        assertEq(token.balanceOf(address(escrow)), M1 + M2);
        // And a disputed milestone with a real arbiter still resolves.
        _submitApprove(jobId, 0);
        vm.prank(payer);
        escrow.disputeMilestone(jobId, 0);
        vm.prank(arbiter);
        escrow.resolveDispute(jobId, 0, true);
        assertEq(token.balanceOf(worker), M1);
    }

    // ==================================================================
    // A2 — REGRESSION (post-fix): agent == worker is rejected at creation.
    // ==================================================================
    function testFix_A2_AgentIsWorkerRejected() public {
        vm.prank(payer);
        vm.expectRevert("agent cannot be worker");
        escrow.createJob(
            worker, arbiter, _amounts(), _deadlines(), worker, M1 + M2, block.timestamp + 30 days, WINDOW
        );
    }

    /// agent == payer stays allowed (documented): the payer can already
    /// approve directly, so this adds no privilege. Full flow still works.
    function testFix_A2_AgentIsPayerStillAllowed() public {
        uint256 t0 = block.timestamp;
        uint256 jobId = _create(worker, arbiter, payer, M1 + M2, WINDOW);
        vm.prank(worker);
        escrow.submitMilestone(jobId, 0);
        vm.prank(payer); // payer approving as agent == payer approving as payer
        escrow.approveMilestone(jobId, 0);
        vm.warp(t0 + WINDOW + 1);
        escrow.releaseMilestone(jobId, 0);
        assertEq(token.balanceOf(worker), M1);
    }

    // ==================================================================
    // A3 — disputeWindow == 0: approval is instantly releasable, undisputable
    // ==================================================================
    function testA3_ZeroDisputeWindowNoDisputePossible() public {
        uint256 jobId = _create(worker, arbiter, agent, M1 + M2, 0);
        _submitApprove(jobId, 0);
        vm.prank(payer);
        vm.expectRevert("window closed");
        escrow.disputeMilestone(jobId, 0);
        // Same-block release succeeds: dispute window never existed.
        escrow.releaseMilestone(jobId, 0);
        assertEq(token.balanceOf(worker), M1);
    }

    // ==================================================================
    // A5 — Submitted milestone past deadline: no single refund, only cancelJob
    // ==================================================================
    function testA5_SubmittedPastDeadlineNoSingleRefund() public {
        uint256 jobId = _create(worker, arbiter, agent, M1 + M2, WINDOW);
        vm.prank(worker);
        escrow.submitMilestone(jobId, 0);
        vm.warp(block.timestamp + 8 days); // past M1 deadline, submitted on time
        vm.prank(payer);
        vm.expectRevert("not pending");
        escrow.refundMilestone(jobId, 0);
        // Only escape: cancelJob — but it refunds EVERYTHING Pending/Submitted,
        // killing the still-live M2 as well (coarse, all-or-nothing).
        vm.prank(payer);
        escrow.cancelJob(jobId);
        assertEq(token.balanceOf(payer), 1_000_000000, "full refund only via whole-job cancel");
    }

    // ==================================================================
    // A6 (NEW) — payer claws back Submitted work via cancelJob, worker unpaid
    // ==================================================================
    function testA6_PayerClawsBackSubmittedViaCancel() public {
        uint256 jobId = _create(worker, arbiter, agent, M1 + M2, WINDOW);
        vm.prank(worker);
        escrow.submitMilestone(jobId, 0); // worker did the work, on time
        // Payer simply never approves and cancels instead. No approval
        // deadline, no worker escalation to the arbiter exists.
        vm.prank(payer);
        escrow.cancelJob(jobId);
        assertEq(token.balanceOf(payer), 1_000_000000, "payer got everything back");
        assertEq(token.balanceOf(worker), 0, "worker got nothing for submitted work");
        assertEq(token.balanceOf(address(escrow)), 0);
    }

    // ==================================================================
    // A7 (NEW) — REGRESSION (post-fix): a self-arbitrating arbiter is
    //         rejected at creation (payer / worker / agent as arbiter).
    // ==================================================================
    function testFix_A7a_ArbiterIsPayerRejected() public {
        vm.prank(payer);
        vm.expectRevert("arbiter not neutral");
        escrow.createJob(
            worker, payer, _amounts(), _deadlines(), agent, M1 + M2, block.timestamp + 30 days, WINDOW
        );
    }

    function testFix_A7b_ArbiterIsWorkerRejected() public {
        vm.prank(payer);
        vm.expectRevert("arbiter not neutral");
        escrow.createJob(
            worker, worker, _amounts(), _deadlines(), agent, M1 + M2, block.timestamp + 30 days, WINDOW
        );
    }

    function testFix_A7c_ArbiterIsAgentRejected() public {
        vm.prank(payer);
        vm.expectRevert("arbiter not neutral");
        escrow.createJob(
            worker, agent, _amounts(), _deadlines(), agent, M1 + M2, block.timestamp + 30 days, WINDOW
        );
    }

    /// The `arbiter != agent` check must stay safe when there is NO agent
    /// (agent == address(0)): a neutral arbiter + no agent creates fine.
    /// This is the ordering edge case — arbiter != 0 is checked first.
    function testFix_A7_AgentZeroWithNeutralArbiterStillAllowed() public {
        uint256 jobId = _create(worker, arbiter, address(0), 0, WINDOW);
        _submitApprove(jobId, 0);
        vm.prank(payer);
        escrow.disputeMilestone(jobId, 0);
        vm.prank(arbiter);
        escrow.resolveDispute(jobId, 0, true);
        assertEq(token.balanceOf(worker), M1);
    }

    // ==================================================================
    // A8 (NEW) — REGRESSION (post-fix): a near-max disputeWindow no longer
    //         panics. Release fails closed with "dispute window open" and
    //         dispute succeeds (elapsed time 0 < window), so the milestone
    //         can still reach the arbiter instead of bricking in Approved.
    // ==================================================================
    function testFix_A8_HugeDisputeWindowNoLongerBricks() public {
        uint256 jobId = _create(worker, arbiter, agent, M1 + M2, type(uint256).max);
        _submitApprove(jobId, 0);
        // Release: no panic, clean revert — window genuinely still open.
        vm.expectRevert("dispute window open");
        escrow.releaseMilestone(jobId, 0);
        // Dispute: no panic either — the milestone reaches the arbiter.
        vm.prank(payer);
        escrow.disputeMilestone(jobId, 0);
        assertEq(uint8(escrow.getMilestone(jobId, 0).status), uint8(MilestoneEscrow.Status.Disputed));
        vm.prank(arbiter);
        escrow.resolveDispute(jobId, 0, true);
        assertEq(token.balanceOf(worker), M1, "arbiter can still pay the worker");
    }

    // ==================================================================
    // A9 (NEW) — REGRESSION (post-fix): giveFeedback enforces the
    //         documented -100..100 range; out-of-range values revert and the
    //         mean can no longer be skewed by one absurd review.
    // ==================================================================
    function testFix_A9a_ValueOutOfRangeRejected() public {
        vm.prank(agent);
        uint256 id = registry.register("https://example.com/agent.json");
        vm.prank(payer);
        vm.expectRevert("value out of range");
        registry.giveFeedback(id, type(int256).max, 0, bytes32("q"), bytes32(0), "", "", bytes32(0));
        vm.prank(payer);
        vm.expectRevert("value out of range");
        registry.giveFeedback(id, type(int256).min, 0, bytes32("q"), bytes32(0), "", "", bytes32(0));
        vm.prank(payer);
        vm.expectRevert("value out of range");
        registry.giveFeedback(id, 101, 0, bytes32("q"), bytes32(0), "", "", bytes32(0));
        vm.prank(payer);
        vm.expectRevert("value out of range");
        registry.giveFeedback(id, -101, 0, bytes32("q"), bytes32(0), "", "", bytes32(0));
        // Boundaries -100 / +100 are accepted and summarise correctly.
        vm.prank(payer);
        registry.giveFeedback(id, 100, 0, bytes32("q"), bytes32(0), "", "", bytes32(0));
        vm.prank(worker);
        registry.giveFeedback(id, -100, 0, bytes32("q"), bytes32(0), "", "", bytes32(0));
        address[] memory trusted = new address[](2);
        trusted[0] = payer;
        trusted[1] = worker;
        (uint256 count, int256 mean) = registry.getSummary(id, trusted);
        assertEq(count, 2);
        assertEq(mean, 0);
    }

    function testFix_A9b_CappedValuesCannotOverflowSummary() public {
        vm.prank(agent);
        uint256 id = registry.register("https://example.com/agent.json");
        // The largest storable reviews (+100 each) sum far below int256 max.
        vm.prank(payer);
        registry.giveFeedback(id, 100, 0, bytes32("q"), bytes32(0), "", "", bytes32(0));
        vm.prank(worker);
        registry.giveFeedback(id, 100, 0, bytes32("q"), bytes32(0), "", "", bytes32(0));
        address[] memory trusted = new address[](2);
        trusted[0] = payer;
        trusted[1] = worker;
        (uint256 count, int256 mean) = registry.getSummary(id, trusted);
        assertEq(count, 2);
        assertEq(mean, 100, "getSummary no longer reverts on extreme stored values");
    }

    function testA9c_SybilSpamDrownsRealReview() public {
        vm.prank(agent);
        uint256 id = registry.register("https://example.com/agent.json");
        vm.prank(payer);
        registry.giveFeedback(id, 100, 0, bytes32("q"), bytes32(0), "", "", bytes32(0));
        // 10 fresh addresses, no stake, no client history: all accepted.
        for (uint256 i = 0; i < 10; i++) {
            vm.prank(address(uint160(0x1000 + i)));
            registry.giveFeedback(id, -100, 0, bytes32("q"), bytes32(0), "", "", bytes32(0));
        }
        assertEq(registry.feedbackCount(id), 11);
        address[] memory trusted = new address[](11);
        trusted[0] = payer;
        for (uint256 i = 0; i < 10; i++) trusted[i + 1] = address(uint160(0x1000 + i));
        (uint256 count, int256 mean) = registry.getSummary(id, trusted);
        assertEq(count, 11);
        assertEq(mean, -81, "10 sybil reviews outweigh 1 real +100 review");
    }

    // ==================================================================
    // A10 (INFO) — no post-deposit balance check: fee-on-transfer token
    //              breaks the last release (assumes standard ERC20)
    // ==================================================================
    function testA10_FeeTokenBreaksLastRelease() public {
        FeeToken fee = new FeeToken();
        MilestoneEscrow esc2 = new MilestoneEscrow(address(fee));
        fee.mint(payer, 1_000_000000);
        vm.prank(payer);
        fee.approve(address(esc2), type(uint256).max);
        vm.prank(payer);
        uint256 jobId = esc2.createJob(
            worker, arbiter, _amounts(), _deadlines(), address(0), 0, 0, WINDOW
        );
        // Deposit of 150 arrived as 135 (10% fee). First release (100) works,
        // second release (50) fails: only 35 left, and it stays Approved.
        assertEq(fee.balanceOf(address(esc2)), 135_000000);
        vm.prank(worker);
        esc2.submitMilestone(jobId, 0);
        vm.prank(payer);
        esc2.approveMilestone(jobId, 0);
        vm.warp(block.timestamp + WINDOW + 1);
        esc2.releaseMilestone(jobId, 0);
        vm.prank(worker);
        esc2.submitMilestone(jobId, 1);
        vm.prank(payer);
        esc2.approveMilestone(jobId, 1);
        vm.warp(block.timestamp + WINDOW + 1);
        vm.expectRevert("insufficient balance");
        esc2.releaseMilestone(jobId, 1);
        assertEq(fee.balanceOf(address(esc2)), 35_000000, "35 stuck, unreleasable");
        assertEq(uint8(esc2.getMilestone(jobId, 1).status), uint8(MilestoneEscrow.Status.Approved));
    }

    // ==================================================================
    // CLEAN checks — exploit attempts that MUST fail (disproof PoCs)
    // ==================================================================

    /// C1: reentrancy into releaseMilestone mid-transfer is blocked; worker
    /// paid exactly once. (EvilToken's hook fires — attacked == true — and
    /// the inner call reverts on the guard + status check.)
    function testClean_ReentrancyOnReleaseBlocked() public {
        EvilToken evil = new EvilToken();
        MilestoneEscrow esc2 = new MilestoneEscrow(address(evil));
        evil.mint(payer, 1_000_000000);
        vm.prank(payer);
        evil.approve(address(esc2), type(uint256).max);
        evil.setTarget(address(esc2), 1);
        vm.prank(payer);
        uint256 jobId = esc2.createJob(
            worker, arbiter, _amounts(), _deadlines(), address(0), 0, 0, WINDOW
        );
        vm.prank(worker);
        esc2.submitMilestone(jobId, 0);
        vm.prank(payer);
        esc2.approveMilestone(jobId, 0);
        vm.warp(block.timestamp + WINDOW + 1);
        esc2.releaseMilestone(jobId, 0);
        assertTrue(evil.attacked(), "reentrancy hook must have fired");
        assertEq(evil.balanceOf(worker), M1, "paid exactly once");
        assertEq(evil.balanceOf(address(esc2)), M2, "no double-spend");
        vm.expectRevert("not approved");
        esc2.releaseMilestone(jobId, 0);
    }

    /// C2: token that returns false (instead of reverting) fails the deposit.
    function testClean_FalseReturningTokenRejected() public {
        FalseToken ft = new FalseToken();
        MilestoneEscrow esc2 = new MilestoneEscrow(address(ft));
        ft.mint(payer, 1_000_000000);
        vm.prank(payer);
        ft.approve(address(esc2), type(uint256).max);
        vm.prank(payer);
        vm.expectRevert("deposit failed");
        esc2.createJob(worker, arbiter, _amounts(), _deadlines(), address(0), 0, 0, WINDOW);
    }

    /// C3: dispute cannot be resolved twice; second resolve reverts.
    function testClean_DoubleResolveReverts() public {
        uint256 jobId = _create(worker, arbiter, agent, M1 + M2, WINDOW);
        _submitApprove(jobId, 0);
        vm.prank(payer);
        escrow.disputeMilestone(jobId, 0);
        vm.prank(arbiter);
        escrow.resolveDispute(jobId, 0, true);
        vm.prank(arbiter);
        vm.expectRevert("not disputed");
        escrow.resolveDispute(jobId, 0, true);
        assertEq(token.balanceOf(worker), M1, "paid exactly once");
    }

    /// C4: payer==worker and zero worker are rejected at creation.
    function testClean_PayerWorkerAndZeroWorkerRejected() public {
        vm.prank(payer);
        vm.expectRevert("payer cannot be worker");
        escrow.createJob(payer, arbiter, _amounts(), _deadlines(), address(0), 0, 0, WINDOW);
        vm.prank(payer);
        vm.expectRevert("zero worker");
        escrow.createJob(address(0), arbiter, _amounts(), _deadlines(), address(0), 0, 0, WINDOW);
    }

    /// C5: worker cannot release, dispute, resolve, refund or cancel — every
    /// money path except submit/release-to-self is payer/arbiter-gated.
    function testClean_WorkerHasNoMoneyPaths() public {
        uint256 jobId = _create(worker, arbiter, agent, M1 + M2, WINDOW);
        vm.prank(worker);
        vm.expectRevert("only payer");
        escrow.disputeMilestone(jobId, 0);
        vm.prank(worker);
        vm.expectRevert("only arbiter");
        escrow.resolveDispute(jobId, 0, true);
        vm.prank(worker);
        vm.expectRevert("only payer");
        escrow.refundMilestone(jobId, 0);
        vm.prank(worker);
        vm.expectRevert("only payer");
        escrow.cancelJob(jobId);
        vm.prank(worker);
        vm.expectRevert("only payer");
        escrow.revokeAgent(jobId);
    }
}
