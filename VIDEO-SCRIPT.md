# Video Demo — MilestoneEscrow on Aevum Testnet (~3 menit)

> Aevum Builder Challenge #1 (DoraHacks). Rekam layar + narasi Bahasa Inggris
> (subtitle opsional Bahasa Indonesia). Semua angka di bawah pakai nilai demo
> dari README: job 150 tUSD8 (milestone 100 + 50), agent cap 150, dispute
> window 1 jam. Ganti dengan alamat/nilai asli setelah deploy ke Aevum
> testnet (chain 44005) — JANGAN pakai alamat simulasi lokal di video.

## 0:00–0:10 — Hook

**Layar:** Demo UI (`demo/index.html`) sudah terbuka, dompet MetaMask
terhubung ke Aevum Testnet; saldo tQDAY + tUSD8 terlihat.

**Narasi:** "Freelancers fear working unpaid. Payers fear paying for undone
work. This escrow fixes both — and an AI agent can approve milestones for
you, with a hard spending cap it can never exceed."

## 0:10–0:40 — Masalah (30 dtk)

**Layar:** Slide sederhana / README Architecture (3 kotak: payer → escrow →
worker; agent + arbiter di samping). Sorot 3 poin:

1. Bayar di muka = risiko payer; bayar di belakang = risiko worker.
2. Approval tanpa batas (`type(uint256).max`) = dompet bisa dikuras.
3. Agen AI tanpa batas = bisa approve apa saja.

**Narasi:** "Today you either trust a stranger, or you hand an agent a blank
cheque. MilestoneEscrow locks the exact job total up front, releases money
only per verified milestone, and scopes the agent with an address, a spend
cap, and an expiry — revocable instantly."

## 0:40–1:20 — Demo live, bagian 1: buat job + submit + approve (40 dtk)

**Layar:** Demo UI + MetaMask + explorer tab
(`https://explorer-test.qday.info`).

1. **Create job** — worker = alamat kedua, arbiter = alamat ketiga,
   milestones `100, 50` tUSD8, agent = alamat agen, cap `150`, dispute
   window `1 hour`. Tunjukkan tx approve tUSD8 exact-amount dulu, lalu
   `createJob`. Sebutkan: "exactly 150 — no unlimited allowance left."
2. **Worker submits milestone 0** — ganti akun ke worker, klik Submit,
   tunjukkan tx hash di explorer.
3. **Agent approves milestone 0** — ganti akun ke agen, klik Approve,
   tunjukkan tx. Sebutkan: "Approval moves no funds — it only starts the
   dispute window."

**Narasi:** "The payer locks exactly 150 tUSD8. The worker submits
milestone zero. The scoped agent approves it — and approval alone moves
zero funds."

## 1:20–2:00 — Demo live, bagian 2: dispute window + release (40 dtk)

**Layar:** Demo UI + explorer.

1. **Coba release lebih awal** → transaksi revert ("dispute window open").
   Tunjukkan pesan revert di layar. "The contract refuses — the window is
   still open."
2. **Tunggu window habis** (pakai window 1 jam untuk demo, atau potong ke
   momen setelah window — beri teks di layar "1 hour later (edited)").
   Klik Release → saldo worker **+100 tUSD8**. Tunjukkan saldo sebelum/
   sesudah + tx hash di explorer.

**Narasi:** "Early release reverts — the dispute window protects the payer.
After the window, anyone can release, and the worker gets paid 100 tUSD8."

## 2:00–2:35 — Demo live, bagian 3: dispute + keamanan agen (35 dtk)

**Layar:** Demo UI, milestone 1.

1. Submit milestone 1 → approve → **payer disputes** di dalam window →
   **arbiter resolves refund** → 50 tUSD8 kembali ke payer. Tunjukkan
   ketiga tx hash.
2. **Security beat** — klik `revokeAgent`, lalu coba approve sebagai agen
   lagi → revert. Sebutkan juga: "over-cap approval reverts too — the cap
   is enforced on-chain, not in the UI."

**Narasi:** "Milestone one is disputed, and the neutral arbiter refunds the
payer. And the agent? Revoked in one click — after that, it can approve
nothing."

## 2:35–3:00 — Penutup + link (25 dtk)

**Layar:** Explorer dengan kedua alamat kontrak + repo GitHub + slide
arsitektur.

**Narasi:** "MilestoneEscrow: exact-amount escrow, scoped AI agents, and a
dispute path — live on Aevum testnet. Contracts and demo linked below.
Built for the Aevum Builder Challenge #1."

**Teks di layar (end card):**

- MilestoneEscrow: `<alamat escrow>`
- AgentRegistry: `<alamat registry>`
- Explorer: https://explorer-test.qday.info
- Repo: `<URL GitHub repo>`
- Hackathon: https://dorahacks.io/hackathon/qday/detail

## Checklist sebelum rekam

- [ ] Deploy ke Aevum testnet selesai; isi kedua alamat kontrak di atas
      dan di `demo/index.html` (`escrowAddr`).
- [ ] Dompet demo terisi: tQDAY dari https://faucet.qday.info (5/24 jam),
      tUSD8 dari tab tUSD8 di faucet yang sama (1/claim/hari).
- [ ] Akun demo siap: payer, worker, arbiter, agen (4 alamat berbeda).
- [ ] Dispute window job demo = 1 jam (atau lebih pendek) supaya video
      tidak menunggu lama — beri teks "edited" saat memotong jeda.
- [ ] Rekam 1080p, suara jelas, tiap tx hash terlihat di explorer.
