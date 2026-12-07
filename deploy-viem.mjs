// Deploy AgentRegistry + MilestoneEscrow to QDay Aevum testnet (chain 44005)
// via viem. Workaround for forge script failing against rpc-test.qday.info
// from this VM (rustls TLS close_notify / chain-id timeout, seen 19 & 30 Nov;
// cast and curl reach the RPC fine).
//
// Usage:
//   node deploy-viem.mjs --check    local validation only, no network, no send
//   node deploy-viem.mjs            deploy (needs tQDAY gas on deployer)
//
// Reads PRIVATE_KEY + TUSD8_ADDRESS from ./.env (mode 600, gitignored).
// Testnet key only. NEVER put a mainnet key in .env.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createPublicClient, createWalletClient, http, defineChain } from 'viem';
import { privateKeyToAccount } from 'viem/accounts';

const root = path.dirname(fileURLToPath(import.meta.url));
const checkOnly = process.argv.includes('--check');

function loadEnv() {
  const envPath = path.join(root, '.env');
  if (!fs.existsSync(envPath)) throw new Error('.env missing — deployer key not set up');
  const env = {};
  for (const line of fs.readFileSync(envPath, 'utf8').split('\n')) {
    const m = line.match(/^([A-Z_]+)=(.+)$/);
    if (m) env[m[1]] = m[2].trim();
  }
  if (!env.PRIVATE_KEY) throw new Error('PRIVATE_KEY missing in .env');
  return env;
}

function loadArtifact(rel) {
  const p = path.join(root, 'out', rel);
  if (!fs.existsSync(p)) throw new Error(`artifact missing: out/${rel} — run forge build first`);
  const a = JSON.parse(fs.readFileSync(p, 'utf8'));
  if (!a.bytecode?.object || a.bytecode.object === '0x') throw new Error(`empty bytecode in out/${rel}`);
  return { abi: a.abi, bytecode: a.bytecode.object };
}

const env = loadEnv();
const tusd8 = env.TUSD8_ADDRESS || '0x456569838f1d43009A91ebA4263147Afd7233483';
const account = privateKeyToAccount(env.PRIVATE_KEY);
const registryArt = loadArtifact('AgentRegistry.sol/AgentRegistry.json');
const escrowArt = loadArtifact('MilestoneEscrow.sol/MilestoneEscrow.json');

console.log('deployer:      ', account.address);
console.log('tUSD8:         ', tusd8);
console.log('registry bytes:', (registryArt.bytecode.length - 2) / 2);
console.log('escrow bytes:  ', (escrowArt.bytecode.length - 2) / 2);

if (checkOnly) {
  console.log('CHECK OK — artifacts + env valid. No network call made, nothing sent.');
  process.exit(0);
}

const aevum = defineChain({
  id: 44005,
  name: 'QDay Aevum Testnet',
  nativeCurrency: { name: 'tQDAY', symbol: 'tQDAY', decimals: 18 },
  rpcUrls: { default: { http: ['https://rpc-test.qday.info'] } },
  blockExplorers: { default: { name: 'QDay Explorer', url: 'https://explorer-test.qday.info' } },
});

const publicClient = createPublicClient({ chain: aevum, transport: http() });
const walletClient = createWalletClient({ account, chain: aevum, transport: http() });

const chainId = await publicClient.getChainId();
if (chainId !== 44005) throw new Error(`wrong chain: RPC reports ${chainId}, expected 44005`);
const balance = await publicClient.getBalance({ address: account.address });
console.log('chainId:       ', chainId);
console.log('tQDAY balance: ', balance.toString(), 'wei');
if (balance === 0n) throw new Error('deployer has 0 tQDAY — claim faucet first (faucet.qday.info)');

async function deploy(name, art, args) {
  const hash = await walletClient.deployContract({ abi: art.abi, bytecode: art.bytecode, args });
  console.log(`${name} tx:`, hash);
  const receipt = await publicClient.waitForTransactionReceipt({ hash });
  if (receipt.status !== 'success') throw new Error(`${name} deploy reverted: ${hash}`);
  console.log(`${name}:`, receipt.contractAddress);
  return { address: receipt.contractAddress, tx: hash };
}

const registry = await deploy('AgentRegistry', registryArt, []);
const escrow = await deploy('MilestoneEscrow', escrowArt, [tusd8]);

const out = {
  chainId: 44005,
  chainName: 'QDay Aevum Testnet',
  rpcUrl: 'https://rpc-test.qday.info',
  explorer: 'https://explorer-test.qday.info',
  tUSD8: tusd8,
  deployer: account.address,
  agentRegistry: registry.address,
  agentRegistryTx: registry.tx,
  milestoneEscrow: escrow.address,
  milestoneEscrowTx: escrow.tx,
};
fs.mkdirSync(path.join(root, 'deployments'), { recursive: true });
fs.writeFileSync(path.join(root, 'deployments/aevum-testnet.json'), JSON.stringify(out, null, 2) + '\n');
console.log('wrote deployments/aevum-testnet.json');
console.log('NOTE: explorer contract verification is not working yet (per Starter Kit docs) — deploy stands without --verify.');
