#!/usr/bin/env python3
"""Render the Aevum demo video: captioned evidence slideshow (real tx hashes,
real terminal log lines) following VIDEO-SCRIPT.md beats. No voiceover —
captions carry the narration text from the script."""
import json, os, textwrap
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(ROOT, "video-frames")
os.makedirs(OUT, exist_ok=True)
W, H = 1920, 1080
BG = (13, 17, 23); FG = (230, 237, 243); ACC = (88, 214, 141); MUT = (139, 148, 158); RED = (255, 123, 114); YEL = (240, 200, 90)
SANS = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
SANSB = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"
MONO = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf"

def font(p, s): return ImageFont.truetype(p, s)
R = json.load(open(os.path.join(ROOT, "demo-results.json")))
T = R["txs"]; F = R["checks"]["final"]
short = lambda h: h[:14] + "…" + h[-6:]

def frame(idx, title, lines, caption, dur, title_color=ACC):
    img = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(img)
    d.rectangle([0, 0, W, 10], fill=ACC)
    d.text((80, 60), title, font=font(SANSB, 54), fill=title_color)
    y = 170
    for ln in lines:
        col = FG
        text = ln
        if ln.startswith("!"): col, text = RED, ln[1:]
        elif ln.startswith("~"): col, text = MUT, ln[1:]
        elif ln.startswith("*"): col, text = YEL, ln[1:]
        elif ln.startswith("+"): col, text = ACC, ln[1:]
        f = font(MONO, 30) if text.startswith("0x") or "hash=" in text or text.startswith("$") or text.startswith("[") else font(SANS, 34)
        for wln in textwrap.wrap(text, 92) or [""]:
            d.text((80, y), wln, font=f, fill=col); y += 46
        y += 8
    # caption band
    d.rectangle([0, H - 210, W, H], fill=(22, 27, 34))
    cy = H - 180
    for wln in textwrap.wrap(caption, 88):
        d.text((80, cy), wln, font=font(SANS, 32), fill=FG); cy += 44
    p = os.path.join(OUT, f"f{idx:02d}.png")
    img.save(p)
    return (p, dur)

frames = []
frames.append(frame(1, "MilestoneEscrow — Aevum Testnet",
    ["Stablecoin milestone payments with a scoped AI agent approver",
     "~Aevum Builder Challenge #1 · QDay Aevum Testnet (chain 44005)",
     "~Live demo with real transactions — every hash on explorer-test.qday.info"],
    "Freelancers fear working unpaid. Payers fear paying for undone work. This escrow fixes both — and an AI agent can approve milestones for you, with a hard spending cap it can never exceed.", 14))
frames.append(frame(2, "The problem",
    ["1. Pay up front  = payer risk.  Pay at the end = worker risk.",
     "2. Unlimited token approvals (type(uint256).max) can drain a wallet.",
     "3. An unbounded AI agent can approve anything."],
    "Today you either trust a stranger, or you hand an agent a blank cheque. MilestoneEscrow locks the exact job total up front, releases money only per verified milestone, and scopes the agent with an address, a spend cap, and an expiry — revocable instantly.", 24))
frames.append(frame(3, "Architecture",
    ["payer ──approve exact──▶ tUSD8 ──deposit──▶ MilestoneEscrow",
     "worker ──submit────────▶ milestones (submit / approve / release)",
     "agent ──approve (capped)▶ dispute window protects the payer",
     "arbiter ──resolve──────▶ disputes only",
     "~AgentRegistry: ERC-8004-aligned identity + reputation",
     "+MilestoneEscrow 0xc19aca76aea40887ddf32e1b65ee09a28e568a75",
     "+AgentRegistry   0xaddf1d017d3045ee98fe4e04b44f12c26b082d19"],
    "Two contracts: MilestoneEscrow holds the money; AgentRegistry gives the agent an on-chain identity and reputation. The agent can approve — it can never move funds.", 20))
frames.append(frame(4, "Demo 1 — register agent, lock exactly 3 tUSD8",
    [f"$ register agent            tx {short(T['register-agent']['hash'])}  agentId=1",
     f"$ approve tUSD8 exact 3.0   tx {short(T['approve-tusd8']['hash'])}",
     f"$ createJob [2, 0.5, 0.5]   tx {short(T['create-job']['hash'])}  jobId=1",
     "*agent cap 3 tUSD8 · expiry 24h · dispute window 120s (demo)",
     "+exactly 3.0 locked — no unlimited allowance left"],
    "The agent registers in AgentRegistry. The payer approves exactly 3 tUSD8 — never unlimited — and creates a three-milestone job. The full amount locks in one transfer.", 26))
frames.append(frame(5, "Demo 2 — milestone 0: agent approves, window protects",
    [f"$ worker submit m0          tx {short(T['m0-submit']['hash'])}",
     f"$ agent approve m0          tx {short(T['m0-approve-agent']['hash'])}",
     "!release too early  ->  REVERT: dispute window open",
     "~(120 seconds later — edited)",
     f"$ release m0                tx {short(T['m0-release']['hash'])}",
     "+worker balance +2.0 tUSD8"],
    "The worker submits milestone zero. The scoped agent approves it — approval alone moves zero funds. Early release reverts: the dispute window protects the payer. After the window, anyone can release, and the worker gets paid 2 tUSD8.", 30))
frames.append(frame(6, "Demo 3 — milestone 1: dispute + arbiter refund",
    [f"$ worker submit m1          tx {short(T['m1-submit']['hash'])}",
     f"$ agent approve m1          tx {short(T['m1-approve-agent']['hash'])}",
     f"$ payer dispute m1          tx {short(T['m1-dispute']['hash'])}",
     f"$ arbiter resolve (refund)  tx {short(T['m1-resolve-refund']['hash'])}",
     "+0.5 tUSD8 back to the payer"],
    "Milestone one is disputed inside the window, and the neutral arbiter refunds the payer. Disputed funds never move without the arbiter; undisputed funds are untouchable.", 24))
frames.append(frame(7, "Demo 4 — revoke the agent, it can approve nothing",
    [f"$ worker submit m2          tx {short(T['m2-submit']['hash'])}",
     f"$ payer revokeAgent         tx {short(T['revoke-agent']['hash'])}",
     f"!agent approve m2  ->  REVERT: agent revoked  (tx {short(T['m2-agent-approve-revert']['hash'])})",
     f"$ payer approve m2          tx {short(T['m2-approve-payer']['hash'])}",
     f"$ release m2                tx {short(T['m2-release']['hash'])}",
     "+worker +0.5 tUSD8 · over-cap approvals revert too — cap is on-chain"],
    "The payer revokes the agent in one transaction. Its next approval reverts on-chain — revocation is enforced by the contract, not the UI. The payer approves directly and the final milestone releases.", 28))
frames.append(frame(8, "Verified final state",
    [f"+escrow balance      {F['escrowTusd8']} tUSD8",
     f"+worker received     {F['workerTusd8']} tUSD8   (milestones 0 + 2)",
     f"+payer refunded      {F['totalRefunded']} tUSD8   (milestone 1 dispute)",
     f"+allowance left      {F['allowanceLeft']}  (exact-amount approve, fully consumed)",
     f"+milestones          {', '.join(F['milestoneStatuses'])}",
     f"+agent approved      {F['agentApproved']} of 3 cap · revoked: {str(F['agentRevoked']).lower()}",
     f"+agent reputation    {F['feedbackSummary']['reviews']} review, mean {F['feedbackSummary']['mean']} (giveFeedback tx {short(T['feedback']['hash'])})"],
    "Final state, read back from chain: escrow empty, worker paid 2.5, payer refunded 0.5, zero allowance left behind, and the agent carries a 95-point reputation review.", 24))
frames.append(frame(9, "MilestoneEscrow — live on Aevum testnet",
    ["+MilestoneEscrow  0xc19aca76aea40887ddf32e1b65ee09a28e568a75",
     "+AgentRegistry    0xaddf1d017d3045ee98fe4e04b44f12c26b082d19",
     "~Explorer: https://explorer-test.qday.info",
     "~Repo: https://github.com/Fadliramadha/aevum-milestone-escrow",
     "~Hackathon: https://dorahacks.io/hackathon/qday/detail",
     "~50/50 Foundry tests green · self-audited (5 findings fixed)"],
    "MilestoneEscrow: exact-amount escrow, scoped AI agents, and a dispute path — live on Aevum testnet. Contracts and demo linked below. Built for the Aevum Builder Challenge #1.", 18))

with open(os.path.join(OUT, "concat.txt"), "w") as f:
    for p, dur in frames:
        f.write(f"file '{p}'\nduration {dur}\n")
    f.write(f"file '{frames[-1][0]}'\n")
total = sum(d for _, d in frames)
print(f"{len(frames)} frames, total {total}s")
