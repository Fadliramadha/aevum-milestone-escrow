# MilestoneEscrow — tUSD8 milestone payments on Aevum Testnet

> **Aevum Builder Challenge #1** (DoraHacks) submission — solo build.
> One working stablecoin payment flow: a payer locks **tUSD8** in escrow for a
> job split into milestones; the worker submits each milestone; the payer — or
> a **scoped AI agent** acting for the payer — approves it; funds release to
> the worker only after a dispute window, during which the payer can dispute
> and a neutral arbiter resolves. No unlimited allowances, no owner backdoor.

## Why milestone escrow (not a plain transfer or subscription)

Freelance / agent-work payment is the stablecoin flow where both sides most
need protection: the payer fears paying for undone work, the worker fears
working unpaid. A subscription assumes trust that repeats; a milestone escrow
removes the need for it — money is locked up-front, released only per
verified milestone, with a dispute path. That maps directly onto the
hackathon's judging criteria: real-world utility, safety/trust/controls, and
agentic mechanics (the scoped agent approver).

## Architecture

```
                ┌──────────────────┐
                │  AgentRegistry   │  ERC-8004-aligned identity +
                │  (Identity +     │  reputation (register / giveFeedback /
                │   Reputation)    │  getSummary). Official ERC-8004
                └────────┬─────────┘  registries are not live on Aevum yet
                         │ agentId     (see "Known limitations").
                         ▼
  payer ──approve exact──▶ tUSD8 ──deposit──▶ ┌─────────────────────┐
  (or scoped agent)                            │  MilestoneEscrow    │
  worker ──submit────────▶ milestones          │  createJob / submit /│
  arbiter ──resolve──────▶ disputes            │  approve / release / │
                                               │  dispute / resolve / │
                                               │  refund / cancel     │
                                               └─────────────────────┘
```

| Contract | Role |
|---|---|
| `src/MilestoneEscrow.sol` | Core escrow. Immutable tUSD8 address, pull-style release, reentrancy guard, events on every state change. |
| `src/AgentRegistry.sol` | ERC-8004-aligned agent identity + reputation subset (see below). |
| `src/MockTUSD8.sol` | ERC-20 mock (6 decimals) for **local tests only**. Never deploy as "real tUSD8". |
| `script/Deploy.s.sol` | Deploys both contracts to Aevum testnet, writes `deployments/aevum-testnet.json`. |
| `demo/index.html` | Static demo UI (ethers v6 + MetaMask, no build step). `Dockerfile` serves it with nginx. |

### Payment flow

1. **Create job** — payer approves exactly the job total in tUSD8, then
   `createJob(worker, arbiter, amounts[], deadlines[], agent, agentCap, agentExpiry, disputeWindow)`.
   The full amount is locked in one `transferFrom`. No standing allowance remains.
2. **Submit** — worker calls `submitMilestone(jobId, i)` before the deadline.
3. **Approve** — payer calls `approveMilestone`, OR the scoped agent does —
   only if not revoked, before `agentExpiry`, and `agentApproved + amount <= agentCap`.
   Approval starts the dispute window; it moves **no funds**.
4. **Release** — anyone calls `releaseMilestone` after the window; tUSD8 goes to the worker.
5. **Dispute** — payer calls `disputeMilestone` inside the window; arbiter calls
   `resolveDispute(jobId, i, payWorker)` to pay the worker or refund the payer.
6. **Edge paths** — `refundMilestone` (missed deadline), `cancelJob` (refunds
   Pending/Submitted only; Approved milestones must resolve normally),
   `revokeAgent` (instant, payer-only).

### Agentic mechanics (scoped agent = on-chain session key)

The agent is authorised per job with three hard bounds — **address + spend cap
+ expiry** — and can be revoked instantly. It can only *approve* milestones;
it can never move funds, change the worker/amounts, raise its own cap, or
resolve disputes. That is least privilege by construction, and it is the
pattern the hackathon's "smart account / scoped session keys" criterion asks
for, implemented at the contract level so it works today on Aevum without
waiting for account-abstraction tooling to ship.

### ERC-8004

`AgentRegistry` implements the EIP-8004 function names and semantics for the
Identity + Reputation registries (`register`, `giveFeedback`, `getSummary`,
with the "reviewers you trust" filter and the "owners can't review themselves"
rule). The Validation Registry is out of scope for v1. The escrow references
agent *addresses*; agent *identities* live in the registry, so when QDay
publishes official ERC-8004 registries on Aevum, the registry address can be
swapped without changing the escrow's scoping model.

## Verified network facts (checked 2026-11-19, ~16:00 WIB)

| Item | Value | How verified |
|---|---|---|
| RPC | `https://rpc-test.qday.info` | `eth_chainId` → `0xabe5` (44005); `eth_blockNumber` → `0x36c375` (3,579,893) |
| Chain ID | **44005** | Same RPC call; also QDay wiki + Medium guide |
| Explorer | `https://explorer-test.qday.info` (Blockscout) | QDay wiki + Medium guide; API `api/v2/search` live |
| Verifier URL | `https://explorer-test.qday.info/api` | Medium guide (Blockscout verify flow) |
| Native gas token | tQDAY (testnet only, no value) | Faucet page env config |
| Faucet (gas) | `https://faucet.qday.info` — **5 tQDAY / 24h**, Cloudflare Turnstile captcha required, EOA only, per-address cooldown | Faucet page HTML env (`NEXT_PUBLIC_FAUCET_*`) + Medium guide |
| Faucet contract (website) | `0x33d19Bde2e1798c13808f17BfBa1780b28e4bACC` | Faucet page env config |
| Faucet contract (wiki widget) | `0xE5074CBbd046AFb491EB8692abD6cF7ECCC6dEE5` | Medium guide ("Official contract addresses" page) |
| **tUSD8** | **`0x456569838f1d43009A91ebA4263147Afd7233483`** — name/symbol `tUSD8`, **6 decimals**, 398 holders, total supply 3,227,400 tUSD8 | Read on-chain via RPC (`decimals()`/`symbol()`/`name()`) + Blockscout token search/holders. The only other `tUSD8` on the explorer is explicitly named **"tUSD8 (Mock)"** (`0xDe313Fd80080Eaa55974684320A79212cec50d97`, 2 holders, 8 decimals) — do NOT use it. |
| tUSD8 faucet | Same faucet site, **1 tUSD8 per claim**, requires **email + verification code** (server-side relay; cannot be claimed by curl) | Faucet frontend JS (`/api/tusd8/*`, `TUSD8_ENABLED=true`, "1 tUSD8" per claim) |

> Re-confirm the tUSD8 address on the explorer before deploying — testnet
> addresses can be republished. If it changes, set `TUSD8_ADDRESS` in `.env`.

## Setup (user steps — nothing here signs or submits anything)

### 1. Get testnet gas (from phone)

1. Open `https://faucet.qday.info` in the phone browser.
2. Connect wallet (the testnet EOA), switch to **QDay Aevum, chain 44005**.
3. Complete the Turnstile captcha → claim **5 tQDAY** (24h cooldown).
4. Same page, tUSD8 tab → enter email → enter the code sent to the email →
   claim **1 tUSD8**. Repeat daily if you need more for demos.
5. Check balances on `https://explorer-test.qday.info/address/<your address>`.
   (As of 2026-11-19 the demo EOA `0x4C5f010c9953547568ee4f60Da19757d1448AA24`
   held **0 tQDAY / 0 tUSD8** — faucet claims are still pending.)

> The faucet cannot be claimed by script/curl: gas claims need the Turnstile
> captcha, tUSD8 claims need the email code. That is a deliberate anti-bot
> gate — do not try to bypass it.

### 2. Build & test (this VM, already done)

```bash
curl -sSfL https://foundry.paradigm.xyz | bash && foundryup   # if forge missing
cd ~/workspace/hackathons/aevum
forge build
forge test        # 20 tests, all passing (2026-11-19)
```

### 3. Deploy to Aevum testnet (user's wallet — deployer runs this)

```bash
cp .env.example .env        # fill PRIVATE_KEY with a TESTNET-ONLY key
source .env
forge script script/Deploy.s.sol --rpc-url aevum --broadcast --verify \
  --verifier blockscout --verifier-url https://explorer-test.qday.info/api
# addresses are printed + written to deployments/aevum-testnet.json
```

Then paste the deployed `MilestoneEscrow` address into `demo/index.html`
(`escrowAddr` field) or serve the demo:

```bash
docker build -t aevum-milestone-escrow .
docker run -p 8080:80 aevum-milestone-escrow   # open http://localhost:8080
```

> **Deploy caveat (found 2026-11-19):** from this VM, `forge script` fails
> against `https://rpc-test.qday.info` with a rustls TLS error
> (`peer closed connection without sending TLS close_notify`), while `curl`
> and `cast chain-id` (→ `44005`) work fine against the same RPC. It may be
> specific to this VM's egress/Cloudflare path — retry from the deployer's
> own machine first. Fallback if it persists: deploy with `cast send`
> (compile with `forge build`, then `cast send --rpc-url https://rpc-test.qday.info
> --private-key $PRIVATE_KEY --create $(cat out/MilestoneEscrow.sol/MilestoneEscrow.json
> | python3 -c "import json,sys; print(json.load(sys.stdin)['bytecode']['object'])")
> <constructor-args>`), or via Remix with the same RPC. Docker is also not
> installed on this VM, so the `Dockerfile` is included but not build-tested here.

### 4. Demo script (for the video, ~3 min)

1. Connect MetaMask to Aevum 44005; show tQDAY + tUSD8 balances.
2. Create job: worker = second address, milestones `100, 50` tUSD8,
   agent = agent address, cap `150`, dispute window `1` hour (demo value).
3. Worker submits milestone 0 → agent approves it (show the approval tx).
4. Try releasing early → reverts ("dispute window open"). Wait / use a short
   window for the video, then release → worker balance +100 tUSD8.
5. Milestone 1: submit → approve → payer disputes → arbiter refunds.
   Show all tx hashes + explorer links.
6. Show `revokeAgent` and the agent-cap revert as the security beat.

## Tests

`forge test` — 20 tests, 0 failures:

- Happy path: deposit lock, submit → approve → release after window, early-release revert, double-release revert.
- Agent scoping: approve within cap/expiry; over-cap revert; expired revert; revoked revert; agent cannot dispute/resolve/cancel (money paths).
- Disputes: arbiter pays worker; arbiter refunds payer; dispute after window reverts.
- Refunds/cancel: missed-deadline refund; cancel refunds Pending/Submitted only, Approved still releasable.
- Guards: only-worker submits; zero milestones rejected; insufficient balance rejected.
- AgentRegistry: incremental IDs, owner can't self-review, summary filters by trusted clients, empty client list reverts.

## Security notes

- Exact-amount `transferFrom` on job creation; the payer approves exactly the
  job total, never `type(uint256).max` to the escrow in production use (the
  demo UI approves the exact total; the test setup uses max only for brevity).
- Pull payments: releases transfer to the worker only after the window; no
  push to arbitrary addresses.
- Reentrancy guard on all fund-moving functions; checks-effects-interactions
  (state set before transfer, events emitted before external calls).
- No owner/admin role, no upgradeability, no pausing backdoor — the deployer
  has no special power after deployment.
- Arbiter trust assumption is explicit: pick a neutral arbiter per job. A
  malicious arbiter can mis-resolve a *disputed* milestone only — they cannot
  touch undisputed funds or change the job.
- Testnet only: tUSD8/tQDAY have no value. Never reuse the deployer key on mainnet.

## Known limitations (honest)

- **No official ERC-8004 registry on Aevum yet.** QDay's FAQ lists agent
  registration / x402 / agent wallets as "coming". `AgentRegistry` is a
  compatible subset shipped so the integration story is real and swappable —
  it is not the official registry.
- **tUSD8 supply is faucet-limited** (1 tUSD8/claim/day). Demo jobs should be
  sized in single-digit tUSD8, or use several days of claims. The contracts
  accept any ERC-20, so the same escrow works with larger amounts if QDay
  raises the faucet.
- **Dispute window is per-job, not per-milestone**, and the arbiter is a
  single address (no multi-arbiter voting) — fine for v1, noted as roadmap.
- Demo UI is a single static page (ethers + MetaMask); no hosted deployment
  yet — serve via the included `Dockerfile` or any static host.

## Roadmap

- Point `AgentRegistry` at official ERC-8004 registries when QDay publishes them.
- Optional: ERC-4337 smart-account payer + EIP-7702 session keys for the agent.
- Multi-arbiter / arbitration-fee model; per-milestone dispute windows.

## Live deployment + demo evidence (Aevum testnet, chain 44005)

Deployed 2026-12-10 (viem path, `deploy-viem.mjs`):

| Contract | Address | Deploy tx |
|---|---|---|
| AgentRegistry | `0xaddf1d017d3045ee98fe4e04b44f12c26b082d19` | `0x7a680ccb805e91b9353a19b6f08c0dafae19244cf235924944d50cdfa8ebc54c` |
| MilestoneEscrow | `0xc19aca76aea40887ddf32e1b65ee09a28e568a75` | `0x32048bf39f00dea20d6310a5e7faf3bb495cf87c8f6bbdd2a37c514c30b97fe8` |
| tUSD8 (official) | `0x456569838f1d43009A91ebA4263147Afd7233483` | — |

Full end-to-end demo executed on-chain 2026-12-10 (`demo-viem.mjs`, jobId 1,
agentId 1; amounts scaled to the 5 tUSD8 faucet balance — job total 3 tUSD8,
milestones [2, 0.5, 0.5], agent cap 3, dispute window 120 s). Every step is a
separate verifiable transaction on https://explorer-test.qday.info:

| Step | Tx |
|---|---|
| Agent registers (`register`) | `0x053a8428f48e079aa68c8efdf4332cdfb5b27f224569577fbd2e0c84dcb41a3f` |
| Approve exact 3 tUSD8 | `0xcf11a909ad1f9ba300a5b40e9445e71b0f8cdbafa2dcb32f9bf36b300e666187` |
| `createJob` | `0x62a2294709c5976e994719ee6f689a5058b4069a5170bec614e5b1de0c619fc9` |
| m0 submit / agent approve / release | `0x212afd3d…` / `0x6aa8fdaa…` / `0xe424a52c…` (early release reverts: "dispute window open") |
| m1 submit / agent approve / dispute / arbiter refund | `0x73a380a3…` / `0x565512e3…` / `0x8832d719…` / `0xd0bb416e…` |
| m2 submit / `revokeAgent` / agent approve **reverts** | `0x3f93fade…` / `0x0153136b…` / `0xc0383feb…` ("agent revoked") |
| m2 payer approve / release | `0x45c2ce5a…` / `0x80a97d66…` |
| `giveFeedback` +95 | `0xdecf567611b04acdb329b5ac314cde57567beaaf6cf70c74660648af437c23ba` |

Final state read back from chain: escrow balance **0**, worker paid **2.5**,
payer refunded **0.5**, allowance left **0**, milestones
[Released, Refunded, Released], agent approved 2.5 of 3 cap and revoked,
reputation summary 1 review / mean 95. Machine-readable record:
`demo-results.json`; terminal log: `demo-run.log`; video: `aevum-demo.mp4`.

## Submission checklist (DoraHacks — deadline 11 Dec 2026, 08:00 UTC)

- [x] Public GitHub repo (clean code)
- [x] Aevum integration evidence (contracts + ERC-8004-aligned registry)
- [x] Live deployment (addresses above)
- [x] Demo UI + Dockerfile
- [x] Documentation (this README)
- [x] Video pitch/demo (`aevum-demo.mp4`, ~3 min, captioned evidence video)
- [ ] Submit on DoraHacks — **user taps final submit after review**

## Links

- Hackathon: https://dorahacks.io/hackathon/qday/detail
- QDay news: https://qday.io/news
- QDay wiki: https://wiki.qday.info
- Explorer: https://explorer-test.qday.info
- Faucet: https://faucet.qday.info
- ERC-8004 (EIP-8004): https://eips.ethereum.org/EIPS/eip-8004
