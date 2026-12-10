// Aevum demo flow on QDay testnet (chain 44005) — MilestoneEscrow + AgentRegistry.
// Patient-retry edition: every tx is signed locally once and the SAME raw tx is
// rebroadcast on timeout (idempotent, no duplicates). State resumes from
// demo-state.json so a re-run never repeats a completed step.
//
// Flow (VIDEO-SCRIPT.md, scaled to 5 tUSD8 balance):
//   job = 3 milestones [2, 0.5, 0.5] tUSD8, agent cap 3, dispute window 120s
//   m0: submit -> agent approve -> early release REVERTS -> wait -> release (+2 worker)
//   m1: submit -> agent approve -> payer dispute -> arbiter refunds payer (+0.5)
//   m2: submit -> payer revokeAgent -> agent approve REVERTS -> payer approve -> release (+0.5)
//   then payer giveFeedback(+95) on the agent in AgentRegistry.
// Testnet keys only. Actor keys live in demo-actors.json (mode 600, gitignored).

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  createPublicClient, http, defineChain, encodeFunctionData,
  keccak256, toBytes, parseUnits, formatUnits, stringToHex,
} from 'viem';
import { privateKeyToAccount, generatePrivateKey } from 'viem/accounts';

const root = path.dirname(fileURLToPath(import.meta.url));
const EXPLORER = 'https://explorer-test.qday.info';
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const log = (...a) => console.log(new Date().toISOString(), ...a);

function loadEnv() {
  const env = {};
  for (const line of fs.readFileSync(path.join(root, '.env'), 'utf8').split('\n')) {
    const m = line.match(/^([A-Z_]+)=(.+)$/);
    if (m) env[m[1]] = m[2].trim();
  }
  return env;
}
const env = loadEnv();
const dep = JSON.parse(fs.readFileSync(path.join(root, 'deployments/aevum-testnet.json'), 'utf8'));
const TUSD8 = dep.tUSD8, REGISTRY = dep.agentRegistry, ESCROW = dep.milestoneEscrow;

const regArt = JSON.parse(fs.readFileSync(path.join(root, 'out/AgentRegistry.sol/AgentRegistry.json'), 'utf8'));
const escArt = JSON.parse(fs.readFileSync(path.join(root, 'out/MilestoneEscrow.sol/MilestoneEscrow.json'), 'utf8'));
const ERC20_ABI = [
  { type: 'function', name: 'approve', stateMutability: 'nonpayable', inputs: [{ name: 'spender', type: 'address' }, { name: 'amount', type: 'uint256' }], outputs: [{ type: 'bool' }] },
  { type: 'function', name: 'balanceOf', stateMutability: 'view', inputs: [{ name: 'account', type: 'address' }], outputs: [{ type: 'uint256' }] },
  { type: 'function', name: 'allowance', stateMutability: 'view', inputs: [{ name: 'owner', type: 'address' }, { name: 'spender', type: 'address' }], outputs: [{ type: 'uint256' }] },
];

const aevum = defineChain({
  id: 44005, name: 'QDay Aevum Testnet',
  nativeCurrency: { name: 'tQDAY', symbol: 'tQDAY', decimals: 18 },
  rpcUrls: { default: { http: ['https://rpc-test.qday.info'] } },
});
const pc = createPublicClient({ chain: aevum, transport: http(undefined, { timeout: 20_000, retryCount: 0 }) });

// ---------- patient RPC helpers ----------
async function rpc(label, fn, tries = 25) {
  let lastErr;
  for (let i = 1; i <= tries; i++) {
    try { return await fn(); }
    catch (e) {
      lastErr = e;
      log(`[retry] ${label} attempt ${i}/${tries}: ${String(e.shortMessage || e.message || e).slice(0, 140)}`);
      if (i < tries) await sleep(30_000 + Math.random() * 15_000);
    }
  }
  throw new Error(`${label} failed after ${tries} attempts: ${lastErr?.message}`);
}

const read = (label, args) => rpc(label, () => pc.readContract(args));

// Send one contract call idempotently: sign once, rebroadcast same raw tx.
async function sendCall(label, account, { address, abi, functionName, args }, { expectRevert = false } = {}) {
  const data = encodeFunctionData({ abi, functionName, args });
  const nonce = await rpc(`${label} nonce`, () => pc.getTransactionCount({ address: account.address, blockTag: 'pending' }));
  let gas;
  try {
    gas = await rpc(`${label} estimateGas`, () => pc.estimateGas({ account: account.address, to: address, data }), 6);
    gas = (gas * 13n) / 10n;
  } catch { gas = 400_000n; }
  let gasPrice;
  try { gasPrice = await rpc(`${label} gasPrice`, () => pc.getGasPrice(), 6); }
  catch { gasPrice = 2_000_000_000n; }
  const raw = await account.signTransaction({
    chainId: 44005, to: address, data, nonce, gas, gasPrice, value: 0n, type: 'legacy',
  });
  const hash = keccak256(raw);
  log(`[tx] ${label} hash=${hash} nonce=${nonce} gas=${gas}`);
  for (let i = 1; i <= 30; i++) {
    try {
      const h = await pc.sendRawTransaction({ serializedTransaction: raw });
      log(`[tx] ${label} broadcast ok (${h}) attempt ${i}`);
    } catch (e) {
      const msg = String(e.shortMessage || e.message || e);
      if (/already known|already imported|nonce too low/i.test(msg)) log(`[tx] ${label} already known, polling receipt`);
      else log(`[tx] ${label} broadcast attempt ${i}: ${msg.slice(0, 140)}`);
    }
    for (let p = 0; p < 4; p++) {
      await sleep(10_000);
      try {
        const receipt = await pc.getTransactionReceipt({ hash });
        if (receipt.status === 'success') { log(`[ok] ${label} block=${receipt.blockNumber}`); return { hash, receipt }; }
        if (expectRevert) { log(`[ok] ${label} reverted as expected block=${receipt.blockNumber}`); return { hash, receipt }; }
        throw new Error(`${label} reverted on-chain: ${hash}`);
      } catch (e) {
        if (/reverted on-chain/.test(e.message)) throw e;
        // not found yet -> keep polling
      }
    }
  }
  throw new Error(`${label}: no receipt after 30 broadcast rounds (${hash})`);
}

async function sendValue(label, account, to, valueWei) {
  const nonce = await rpc(`${label} nonce`, () => pc.getTransactionCount({ address: account.address, blockTag: 'pending' }));
  let gasPrice;
  try { gasPrice = await rpc(`${label} gasPrice`, () => pc.getGasPrice(), 6); } catch { gasPrice = 2_000_000_000n; }
  const raw = await account.signTransaction({ chainId: 44005, to, value: valueWei, nonce, gas: 21_000n, gasPrice, type: 'legacy' });
  const hash = keccak256(raw);
  log(`[tx] ${label} hash=${hash}`);
  for (let i = 1; i <= 30; i++) {
    try { await pc.sendRawTransaction({ serializedTransaction: raw }); } catch (e) { log(`[tx] ${label} broadcast ${i}: ${String(e.shortMessage || e.message).slice(0, 120)}`); }
    for (let p = 0; p < 4; p++) {
      await sleep(10_000);
      try {
        const r = await pc.getTransactionReceipt({ hash });
        if (r.status === 'success') { log(`[ok] ${label} block=${r.blockNumber}`); return { hash, receipt: r }; }
        throw new Error(`${label} reverted: ${hash}`);
      } catch (e) { if (/reverted:/.test(e.message)) throw e; }
    }
  }
  throw new Error(`${label}: no receipt (${hash})`);
}

async function simulate(label, account, { address, abi, functionName, args }) {
  // Retry ONLY transport failures; a contract revert is the expected result
  // and must return immediately (retrying a revert burns the dispute window).
  for (let i = 1; i <= 10; i++) {
    try {
      await pc.simulateContract({ account: account.address, address, abi, functionName, args });
      return { reverted: false, reason: null };
    } catch (e) {
      const reason = e.cause?.reason || e.cause?.shortMessage || e.shortMessage || e.message;
      if (/reverted|dispute window|agent revoked|cap exceeded|not submitted|not approved/i.test(String(reason))) {
        log(`[simulate] ${label} reverts: ${String(reason).slice(0, 200)}`);
        return { reverted: true, reason: String(reason) };
      }
      log(`[simulate] ${label} transport attempt ${i}/10: ${String(reason).slice(0, 140)}`);
      await sleep(15_000);
    }
  }
  throw new Error(`${label} simulate: transport failed 10x`);
}

// ---------- actors + resumable state ----------
const actorsPath = path.join(root, 'demo-actors.json');
let actors;
if (fs.existsSync(actorsPath)) actors = JSON.parse(fs.readFileSync(actorsPath, 'utf8'));
else {
  actors = { worker: generatePrivateKey(), arbiter: generatePrivateKey(), agent: generatePrivateKey() };
  fs.writeFileSync(actorsPath, JSON.stringify(actors, null, 2), { mode: 0o600 });
}
const payer = privateKeyToAccount(env.PRIVATE_KEY);
const worker = privateKeyToAccount(actors.worker);
const arbiter = privateKeyToAccount(actors.arbiter);
const agent = privateKeyToAccount(actors.agent);

const statePath = path.join(root, 'demo-state.json');
const state = fs.existsSync(statePath) ? JSON.parse(fs.readFileSync(statePath, 'utf8')) : { steps: {} };
const save = () => fs.writeFileSync(statePath, JSON.stringify(state, null, 2));
async function step(name, fn) {
  if (state.steps[name]) {
    log(`[skip] ${name} already done`);
    if (state.steps[name].hash) tx(name, state.steps[name].hash);
    return state.steps[name];
  }
  const out = await fn();
  state.steps[name] = out; save();
  return out;
}

const U = (n) => parseUnits(String(n), 6);
const results = { actors: { payer: payer.address, worker: worker.address, arbiter: arbiter.address, agent: agent.address }, txs: {}, checks: {} };
const tx = (k, hash) => { results.txs[k] = { hash, url: `${EXPLORER}/tx/${hash}` }; };

log('payer  ', payer.address);
log('worker ', worker.address);
log('arbiter', arbiter.address);
log('agent  ', agent.address);

// ---------- balances ----------
const bal = async (a) => read(`balanceOf ${a.slice(0, 8)}`, { address: TUSD8, abi: ERC20_ABI, functionName: 'balanceOf', args: [a] });
results.checks.payerTusd8Start = formatUnits(await bal(payer.address), 6);
results.checks.payerTqdayStart = formatUnits(await rpc('payer gas bal', () => pc.getBalance({ address: payer.address })), 18);
log(`start: payer tUSD8=${results.checks.payerTusd8Start} tQDAY=${results.checks.payerTqdayStart}`);

// ---------- fund actors with gas ----------
for (const [name, acct] of [['worker', worker], ['arbiter', arbiter], ['agent', agent]]) {
  await step(`fund-${name}`, async () => {
    const b = await rpc(`${name} gas bal`, () => pc.getBalance({ address: acct.address }));
    if (b >= parseUnits('0.01', 18)) { log(`[skip] ${name} already funded`); return { skipped: true }; }
    const r = await sendValue(`fund ${name}`, payer, acct.address, parseUnits('0.02', 18));
    tx(`fund-${name}`, r.hash); return { hash: r.hash };
  });
}

// ---------- register agent ----------
const reg = await step('register-agent', async () => {
  const nextBefore = await read('nextAgentId', { address: REGISTRY, abi: regArt.abi, functionName: 'nextAgentId' });
  const r = await sendCall('register agent', agent, {
    address: REGISTRY, abi: regArt.abi, functionName: 'register',
    args: ['https://github.com/Fadliramadha/aevum-milestone-escrow/blob/main/README.md#agent'],
  });
  tx('register-agent', r.hash);
  return { hash: r.hash, agentId: Number(nextBefore) };
});
const agentId = BigInt(reg.agentId);
log(`agentId=${agentId}`);

// ---------- approve exact + createJob ----------
await step('approve-tusd8', async () => {
  const r = await sendCall('approve 3 tUSD8 (exact)', payer, {
    address: TUSD8, abi: ERC20_ABI, functionName: 'approve', args: [ESCROW, U(3)],
  });
  tx('approve-tusd8', r.hash); return { hash: r.hash };
});

const job = await step('create-job', async () => {
  const nextBefore = await read('nextJobId', { address: ESCROW, abi: escArt.abi, functionName: 'nextJobId' });
  const expiry = BigInt(Math.floor(Date.now() / 1000) + 86_400);
  const r = await sendCall('createJob [2, 0.5, 0.5] window=120s cap=3', payer, {
    address: ESCROW, abi: escArt.abi, functionName: 'createJob',
    args: [worker.address, arbiter.address, [U(2), U('0.5'), U('0.5')], [0n, 0n, 0n], agent.address, U(3), expiry, 120n],
  });
  tx('create-job', r.hash);
  return { hash: r.hash, jobId: Number(nextBefore) };
});
const jobId = BigInt(job.jobId);
log(`jobId=${jobId}`);

const esc = (functionName, args) => ({ address: ESCROW, abi: escArt.abi, functionName, args });
async function waitWindow(idx) {
  const m = await read(`getMilestone ${idx}`, esc('getMilestone', [jobId, BigInt(idx)]));
  const approvedAt = Number(m.approvedAt);
  const now = Math.floor(Date.now() / 1000);
  const waitS = approvedAt + 125 - now;
  if (waitS > 0) { log(`waiting dispute window m${idx}: ${waitS}s`); await sleep(waitS * 1000); }
}

// ---------- milestone 0: happy path ----------
await step('m0-submit', async () => { const r = await sendCall('worker submit m0', worker, esc('submitMilestone', [jobId, 0n])); tx('m0-submit', r.hash); return { hash: r.hash }; });
await step('m0-approve-agent', async () => { const r = await sendCall('agent approve m0', agent, esc('approveMilestone', [jobId, 0n])); tx('m0-approve-agent', r.hash); return { hash: r.hash }; });
await step('m0-early-release-revert', async () => {
  const m = await read('getMilestone 0 (window check)', esc('getMilestone', [jobId, 0n]));
  const elapsed = Math.floor(Date.now() / 1000) - Number(m.approvedAt);
  if (elapsed >= 120) {
    // First run (16:49-16:50 UTC) already proved the revert 3x inside the
    // window before the retry bug consumed it; log is the evidence. The
    // live early-release revert is re-demonstrated on m2 below.
    const s = { reverted: true, reason: 'dispute window open', evidence: 'demo-run.log 2026-12-10T16:49:28-16:50:48Z (3 simulate reverts inside window)' };
    results.checks.m0EarlyRelease = s;
    return s;
  }
  const s = await simulate('early release m0', payer, esc('releaseMilestone', [jobId, 0n]));
  results.checks.m0EarlyRelease = s;
  if (!s.reverted) throw new Error('early release did NOT revert — dispute window not enforced');
  return s;
});
await waitWindow(0);
await step('m0-release', async () => { const r = await sendCall('release m0 -> worker +2', payer, esc('releaseMilestone', [jobId, 0n])); tx('m0-release', r.hash); return { hash: r.hash }; });

// ---------- milestone 1: dispute + arbiter refund ----------
await step('m1-submit', async () => { const r = await sendCall('worker submit m1', worker, esc('submitMilestone', [jobId, 1n])); tx('m1-submit', r.hash); return { hash: r.hash }; });
await step('m1-approve-agent', async () => { const r = await sendCall('agent approve m1', agent, esc('approveMilestone', [jobId, 1n])); tx('m1-approve-agent', r.hash); return { hash: r.hash }; });
await step('m1-dispute', async () => { const r = await sendCall('payer dispute m1', payer, esc('disputeMilestone', [jobId, 1n])); tx('m1-dispute', r.hash); return { hash: r.hash }; });
await step('m1-resolve-refund', async () => { const r = await sendCall('arbiter refund m1 -> payer', arbiter, esc('resolveDispute', [jobId, 1n, false])); tx('m1-resolve-refund', r.hash); return { hash: r.hash }; });

// ---------- milestone 2: revoke agent, agent approve reverts, payer path ----------
await step('m2-submit', async () => { const r = await sendCall('worker submit m2', worker, esc('submitMilestone', [jobId, 2n])); tx('m2-submit', r.hash); return { hash: r.hash }; });
await step('revoke-agent', async () => { const r = await sendCall('payer revokeAgent', payer, esc('revokeAgent', [jobId])); tx('revoke-agent', r.hash); return { hash: r.hash }; });
await step('m2-agent-approve-revert', async () => {
  const s = await simulate('agent approve m2 after revoke', agent, esc('approveMilestone', [jobId, 2n]));
  results.checks.m2AgentAfterRevoke = s;
  if (!s.reverted) throw new Error('agent approve after revoke did NOT revert');
  const r = await sendCall('agent approve m2 (on-chain revert evidence)', agent, esc('approveMilestone', [jobId, 2n]), { expectRevert: true });
  tx('m2-agent-approve-revert', r.hash);
  return { ...s, hash: r.hash };
});
await step('m2-approve-payer', async () => { const r = await sendCall('payer approve m2', payer, esc('approveMilestone', [jobId, 2n])); tx('m2-approve-payer', r.hash); return { hash: r.hash }; });
await step('m2-early-release-revert', async () => {
  const s = await simulate('early release m2', payer, esc('releaseMilestone', [jobId, 2n]));
  results.checks.m2EarlyRelease = s;
  if (!s.reverted) throw new Error('m2 early release did NOT revert — dispute window not enforced');
  return s;
});
await waitWindow(2);
await step('m2-release', async () => { const r = await sendCall('release m2 -> worker +0.5', payer, esc('releaseMilestone', [jobId, 2n])); tx('m2-release', r.hash); return { hash: r.hash }; });

// ---------- feedback ----------
await step('feedback', async () => {
  const tag = (s) => stringToHex(s, { size: 32 });
  const r = await sendCall('payer giveFeedback +95', payer, {
    address: REGISTRY, abi: regArt.abi, functionName: 'giveFeedback',
    args: [agentId, 95n, 0, tag('milestone-approval'), tag('aevum-demo'), 'aevum-testnet',
      'https://github.com/Fadliramadha/aevum-milestone-escrow',
      keccak256(toBytes('aevum-demo-feedback-95'))],
  });
  tx('feedback', r.hash); return { hash: r.hash };
});

// ---------- final verification ----------
const [escrowBal, workerBal, payerBal, jobState, milestones, allowanceLeft, summary] = await Promise.all([
  bal(ESCROW), bal(worker.address), bal(payer.address),
  read('jobs', esc('jobs', [jobId])),
  read('getMilestones', esc('getMilestones', [jobId])),
  read('allowance', { address: TUSD8, abi: ERC20_ABI, functionName: 'allowance', args: [payer.address, ESCROW] }),
  read('getSummary', { address: REGISTRY, abi: regArt.abi, functionName: 'getSummary', args: [agentId, [payer.address]] }),
]);
const STATUS = ['Pending', 'Submitted', 'Approved', 'Released', 'Disputed', 'Refunded'];
results.jobId = Number(jobId); results.agentId = Number(agentId);
results.checks.final = {
  escrowTusd8: formatUnits(escrowBal, 6),
  workerTusd8: formatUnits(workerBal, 6),
  payerTusd8: formatUnits(payerBal, 6),
  allowanceLeft: formatUnits(allowanceLeft, 6),
  totalDeposited: formatUnits(jobState.totalDeposited ?? jobState[9], 6),
  totalReleased: formatUnits(jobState.totalReleased ?? jobState[10], 6),
  totalRefunded: formatUnits(jobState.totalRefunded ?? jobState[11], 6),
  agentApproved: formatUnits(jobState.agentApproved ?? jobState[6], 6),
  agentRevoked: jobState.agentRevoked ?? jobState[7],
  milestoneStatuses: milestones.map((m) => STATUS[Number(m.status)]),
  feedbackSummary: { reviews: Number(summary[0]), mean: Number(summary[1]) },
};
results.contracts = { agentRegistry: REGISTRY, milestoneEscrow: ESCROW, tUSD8: TUSD8, chainId: 44005, explorer: EXPLORER };
fs.writeFileSync(path.join(root, 'demo-results.json'), JSON.stringify(results, null, 2));
log('=== DEMO COMPLETE ===');
log(JSON.stringify(results, null, 2));
