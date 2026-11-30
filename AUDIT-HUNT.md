# AUDIT-HUNT — Aevum MilestoneEscrow + AgentRegistry

- **Tanggal:** 2026-11-21 (hunt, bukan self-audit MAP)
- **Scope:** `~/workspace/hackathons/aevum/src/` — `MilestoneEscrow.sol`, `AgentRegistry.sol`, `MockTUSD8.sol` (test-only); `script/Deploy.s.sol`
- **Metode:** threat model penyerang + PoC Forge lokal. Lensa: pashov `solidity-auditor`, pashov `x-ray`, bountyforge `bug-bounty` (7-Question Gate: buktikan harm nyata atau gugur) + `web3-audit` (10 kelas bug). REA tidak dipakai — `~/workspace/custom-skills/rea/` belum ada saat hunt jalan.
- **Aturan dipatuhi:** tidak deploy, tidak submit, tidak sentuh wallet/seed/key, tanpa mainnet, tanpa dana nyata. `src/` TIDAK diubah sama sekali.
- **Hasil test:** `forge test` → **38/38 PASS** (20 baseline + 18 PoC baru di `test/AuditPoC.t.sol`).
- **Arti PASS di file PoC:** test exploit yang PASS = jalur exploit **TERBUKTI bekerja** (temuan bertahan). Test `testClean_*` yang PASS = serangan **GAGAL** (perilaku bersih terbukti).

## Threat model

| Aktor | Bisa merugikan siapa | Caranya |
|---|---|---|
| Payer (jahat/ceroboh) | Worker | Cancel setelah worker submit (A6); jadi arbiter sendiri (A7a); set window 0 (A3) atau raksasa (A8) |
| Worker (jahat) | Payer | Self-approve bila dijadikan agent (A2); jadi arbiter sendiri (A7b) |
| Agent (jahat) | Payer | Approve tanpa kerja bila cap longgar — dibatasi cap+expiry+revoke (terverifikasi bersih); jadi arbiter (A7c) |
| Arbiter (jahat) | Payer atau worker | Putusan sepihak — by-design satu arbiter, tidak ada banding |
| Siapa saja | Pemilik reputasi | Spam feedback + overflow `getSummary` (A9); tidak bisa menyentuh dana (C5) |
| Siapa saja | — (dana) | `releaseMilestone` publik tapi pull-only ke `worker` tetap; tidak ada jalur curi dana yang ditemukan |

Aliran aset: tUSD8 payer → escrow (satu `transferFrom` exact) → worker (release / arbiter bayar) atau payer (refund / arbiter refund / cancel). **Agent tidak pernah memegang dana** — terverifikasi (C5 + baseline `testAgentCannotMoveFundsOrChangeJob`).

## Temuan yang BERTAHAN (PoC PASS = exploit terbukti)

### A1 — HIGH — `arbiter == address(0)`: dana Disputed terkunci selamanya
- **Lokasi:** `src/MilestoneEscrow.sol:141-148` (`createJob`, tanpa `require(arbiter != address(0))`) + `:232-234` (`resolveDispute`, `msg.sender == job.arbiter`).
- **Jalur:** payer buat job dengan `arbiter = 0` (komentar kode malah menyarankan "pass address(0) only if you accept no disputes" — tapi tidak ada yang melarang `disputeMilestone` dipanggil) → worker submit → payer approve → payer dispute → status `Disputed`. `resolveDispute` butuh `msg.sender == 0`, mustahil di chain nyata (tidak ada private key untuk address 0). `cancelJob` hanya refund Pending/Submitted. `releaseMilestone` butuh status Approved. **Tidak ada jalan keluar.**
- **PoC:** `testA1_ArbiterZeroLocksDisputedFunds` — PASS. Semua resolve dari payer/worker/agent/stranger revert `"only arbiter"`; setelah `cancelJob`, saldo escrow tetap M1 (100 tUSD8), status tetap `Disputed`, release/refund revert.
- **Dampak:** kehilangan permanen dana milestone yang didispute. Pemicu realistis: payer salah konfigurasi mengikuti komentar kode.
- **Fix kandidat:** `require(arbiter != address(0))` di `createJob` (paling bersih), atau `disputeMilestone` revert bila `arbiter == 0`.

### A2 — MEDIUM — `agent == worker`: worker self-approve milestone sendiri
- **Lokasi:** `src/MilestoneEscrow.sol:141-148` (`createJob`, tanpa `require(agent != worker)`) + `:196-214` (`approveMilestone`, cabang agent).
- **Jalur:** payer set `agent = worker` (misconfig / worker meyakinkan payer) → worker submit → worker approve sebagai agent (dalam cap) → warp lewati window → release. **Payer tidak pernah menyetujui apa pun.**
- **PoC:** `testA2_WorkerAsOwnAgentSelfApproves` — PASS. Worker dibayar M1 (100 tUSD8) tanpa satu pun aksi payer.
- **Dampak:** meruntuhkan klaim "least privilege by construction" dan model perlindungan dua pihak. Syarat: payer harus set agent = worker, jadi ini misconfig — tapi kontrak tidak mencegahnya padahal mencegah `payer == worker`.
- **Fix kandidat:** `require(agent != worker)` di `createJob`.

### A6 (BARU) — MEDIUM — payer clawback kerja Submitted via `cancelJob`, worker tanpa recourse
- **Lokasi:** `src/MilestoneEscrow.sol:266-285` (`cancelJob` me-refund Pending **dan** Submitted) + tidak adanya approval-deadline / eskalasi worker ke arbiter.
- **Jalur:** worker submit tepat waktu → payer diam saja (tidak approve) → payer `cancelJob` → **semua dana kembali ke payer**, worker dibayar 0 untuk kerja yang sudah disubmit. Tidak ada jalur bagi worker untuk minta arbiter memutuskan; dispute hanya bisa diajukan payer *setelah* approval.
- **PoC:** `testA6_PayerClawsBackSubmittedViaCancel` — PASS. Payer kembali ke 1.000 tUSD8 penuh, worker 0, escrow 0.
- **Dampak:** perlindungan worker hanya mulai *setelah* approval; sebelum itu payer bisa ambil kerja gratis. Ini lubang logika bisnis terbesar dari sisi worker.
- **Fix kandidat:** (a) `cancelJob` hanya refund Pending, Submitted harus lewat arbiter; atau (b) approval-deadline — bila payer tidak approve/dispute dalam X setelah submit, worker bisa eskalasi ke arbiter; atau (c) dokumentasikan eksplisit bahwa Submitted = masih milik payer (by-design, bukan bug) — tapi itu melemahkan klaim "both sides need protection" di natspec.

### A7 (BARU) — MEDIUM — `arbiter` tidak divalidasi: self-arbitration
- **Lokasi:** `src/MilestoneEscrow.sol:141-148` (`createJob`, tanpa cek `arbiter` terhadap payer/worker/agent).
- **Jalur:** (a) `arbiter == payer`: payer approve → dispute → resolve refund ke diri sendiri. (b) `arbiter == worker`: payer dispute → worker resolve bayar diri sendiri. (c) `arbiter == agent`: agent approve → payer dispute → agent-arbiter overrule dispute, bayar worker.
- **PoC:** `testA7a_ArbiterIsPayerSelfArbitrates`, `testA7b_ArbiterIsWorkerPaysSelf`, `testA7c_ArbiterIsAgentColludesWithWorker` — ketiganya PASS, masing-masing membuktikan pembayaran/refund sepihak.
- **Dampak:** netralitas arbiter — satu-satunya penengah sengketa — bisa dihapus oleh satu parameter. Syarat: misconfig saat create (payer yang memilih arbiter).
- **Fix kandidat:** `require(arbiter != payer && arbiter != worker && arbiter != agent)` di `createJob`. (Catatan: `agent == payer` tidak berbahaya — payer sudah bisa approve langsung; tidak perlu dilarang.)

### A8 (BARU) — MEDIUM — `disputeWindow` raksasa: overflow kunci milestone Approved permanen
- **Lokasi:** `src/MilestoneEscrow.sol:217` (`releaseMilestone`, `approvedAt + disputeWindow`) dan `:230` (`disputeMilestone`, perbandingan yang sama). Solidity 0.8 checked-arithmetic → overflow = panic revert.
- **Jalur:** payer set `disputeWindow = type(uint256).max` (atau cukup besar hingga `approvedAt + window` overflow) → approve → `releaseMilestone` panic-revert selamanya, `disputeMilestone` panic-revert selamanya → status tidak pernah bisa jadi Disputed → `resolveDispute` tidak terjangkau → `cancelJob` tidak menyentuh Approved. **M1 terkunci permanen.**
- **PoC:** `testA8_HugeDisputeWindowBricksApprovedMilestone` — PASS. Release dan dispute keduanya revert (panic); setelah cancel, saldo escrow tetap M1, status tetap Approved.
- **Dampak:** kehilangan permanen; tidak ada escape. Likelihood rendah (butuh nilai absurd) tapi impact maksimal dan tanpa validasi sama sekali.
- **Fix kandidat:** batasi `disputeWindow` (mis. `<= 365 days`) di `createJob`, dan/atau bandingkan dengan pola aman `block.timestamp - approvedAt >= window` (tidak overflow karena `block.timestamp >= approvedAt` selalu benar).

### A3 — LOW — `disputeWindow == 0`: approval langsung releasable, praktis tidak bisa didispute
- **Lokasi:** `src/MilestoneEscrow.sol:217,230` (tanpa batas bawah window).
- **Jalur:** window 0 → `dispute` butuh `ts < approvedAt + 0`, mustahil setelah approval → `release` sukses di blok yang sama.
- **PoC:** `testA3_ZeroDisputeWindowNoDisputePossible` — PASS. Dispute revert `"window closed"`, release di blok sama sukses, worker dibayar M1.
- **Dampak:** perlindungan dispute hilang diam-diam. Parameter diketahui payer; kemungkinan by-design untuk "instant release", tapi nol detik sebaiknya eksplisit, bukan default diam.
- **Fix kandidat:** `require(disputeWindow >= 1 hours)` (atau minimum lain) di `createJob`, atau dokumentasikan 0 = instant-release eksplisit.

### A5 — LOW — Submitted lewat deadline tidak bisa `refundMilestone`, hanya via `cancelJob` (all-or-nothing)
- **Lokasi:** `src/MilestoneEscrow.sol:247-258` (`refundMilestone` hanya status Pending).
- **Jalur:** worker submit tepat waktu, payer tidak pernah approve, deadline lewat → `refundMilestone` revert `"not pending"`. Satu-satunya jalan: `cancelJob`, yang me-refund **semua** Pending+Submitted — termasuk milestone lain yang masih hidup.
- **PoC:** `testA5_SubmittedPastDeadlineNoSingleRefund` — PASS. Refund tunggal revert; cancel mengembalikan penuh tapi membunuh M2 yang masih live.
- **Dampak:** dana tidak hilang (escape ada), tapi granularity hilang. Terkait A6: escape-nya adalah mekanisme yang sama dengan lubang A6.
- **Fix kandidat:** izinkan refund per-milestone untuk Submitted yang deadline-nya lewat + approval window habis, atau terima sebagai limitasi desain dan dokumentasikan.

### A9 (BARU, keluarga A4) — LOW — `AgentRegistry.giveFeedback`: nilai tak terbatas → reputasi rusak + `getSummary` DoS permanen
- **Lokasi:** `src/AgentRegistry.sol:66-93` (`giveFeedback`, tanpa validasi `value`) + `:104-126` (`getSummary`, `sum += value` tanpa batas).
- **Jalur:** (a) satu review `value = type(int256).max` langsung jadi mean reputasi. (b) dua review besar → `sum` overflow int256 → `getSummary` revert **selamanya** (feedback tidak bisa dihapus). (c) 10 alamat fresh tanpa stake bisa menenggelamkan 1 review asli +100 menjadi mean −81.
- **PoC:** `testA9a_UnboundedValueSkewsMean`, `testA9b_SumOverflowDoSGetSummary`, `testA9c_SybilSpamDrownsRealReview` — ketiganya PASS.
- **Dampak:** reputasi saja, **tanpa dana** — registry demo / ERC-8004-aligned, bobot off-chain belum jelas. DoS-nya permanen tapi hanya mematikan satu view untuk satu agent.
- **Fix kandidat:** validasi `value` ke rentang (mis. −100..100) di `giveFeedback`; hitung mean dengan overflow-safe (atau simpan sum terpisah). Sybil murni (tanpa stake/client-history) adalah limitasi desain demo — dokumentasikan, jangan klaim sebagai reputasi tahan sybil.

### A10 (BARU) — INFO — tanpa cek saldo pasca-deposit: asumsi token standar
- **Lokasi:** `src/MilestoneEscrow.sol:169-173` (`createJob` percaya `transferFrom` berhasil tanpa cek `balanceOf` setelahnya).
- **Jalur:** bila token ternyata fee-on-transfer (10%): deposit 150 tiba sebagai 135 → release pertama (100) sukses → release terakhir (50) revert `"insufficient balance"` dan 35 tUSD8 tersangkut selamanya dalam status Approved.
- **PoC:** `testA10_FeeTokenBreaksLastRelease` — PASS (dengan `FeeToken` lokal di file PoC).
- **Dampak:** INFO saja — tUSD8 resmi Aevum adalah ERC20 standar 6 desimal tanpa fee (terverifikasi di MAP). Hanya relevan bila escrow dipakai ulang dengan token lain.
- **Fix kandidat:** `require(token.balanceOf(address(this)) >= totalBefore + total)` setelah deposit, atau dokumentasikan "hanya token standar tanpa fee".

## Yang dicek dan BERSIH (PoC serangan gagal / terverifikasi)

| Cek | Bukti |
|---|---|
| Reentrancy di `releaseMilestone` | `testClean_ReentrancyOnReleaseBlocked` PASS — `EvilToken` yang re-enter mid-transfer: hook jalan (`attacked == true`), inner call revert (guard `_locked` + status sudah Released), worker dibayar tepat 1x, escrow sisa M2. CEI + guard terbukti. |
| Token return-`false` diam-diam | `testClean_FalseReturningTokenRejected` PASS — `createJob` revert `"deposit failed"` karena `require()` atas return value. |
| Double-resolve / double-release | `testClean_DoubleResolveReverts` PASS (resolve ke-2 revert `"not disputed"`, bayar 1x); baseline `testCannotDoubleRelease` PASS. Status machine satu arah per milestone. |
| `payer == worker`, zero worker | `testClean_PayerWorkerAndZeroWorkerRejected` PASS — keduanya revert di `createJob`. |
| Worker tidak punya jalur uang | `testClean_WorkerHasNoMoneyPaths` PASS — dispute/resolve/refund/cancel/revoke semua revert untuk worker. Agent juga tidak bisa pindah dana (baseline `testAgentCannotMoveFundsOrChangeJob`). |
| Batas dispute/release di detik yang sama | Terverifikasi di MAP + baseline `testDisputeAfterWindowClosedReverts`: release butuh `ts >= approvedAt+window`, dispute butuh `ts < approvedAt+window` — konsisten, tidak ada celah batas. |
| `cancelJob` tidak clawback Approved/Disputed | Baseline `testCancelRefundsPendingOnly` PASS — M1 Approved tetap bisa release setelah cancel. (Sisi gelapnya adalah A6: Submitted justru bisa di-clawback.) |
| Agent cap / expiry / revoke | Baseline PASS: cap ditegakkan, expiry ditegakkan, revoke memblokir. |
| `getSummary` division-by-zero | MAP-bersih: `count > 0` dijamin early return. |
| Deploy script | Bersih: tUSD8 resmi `0x456569838f1d43009A91ebA4263147Afd7233483`, override via env, tanpa key di repo. |
| `MockTUSD8.mint()` publik | Test-only, tidak dipakai Deploy — bukan temuan (sudah dicatat di MAP). |

## Yang TIDAK ditemukan (dicari, tidak ada)

- **Pencurian dana oleh pihak luar:** tidak ada jalur — semua transfer keluar hanya ke `worker`/`payer` yang tercatat di job, dan hanya lewat status yang benar.
- **Double-spend / accounting desync:** `totalReleased`/`totalRefunded` konsisten dengan status; tidak ada mint/burn internal.
- **Front-running yang merugikan:** `releaseMilestone` publik tapi pull-only ke worker tetap — frontrun tidak mengubah penerima/jumlah.
- **Signature replay / permit:** tidak ada tanda tangan di kontrak — tidak ada permukaan ini.
- **Overflow yang fail-open:** `total += amounts[i]` dan `agentApproved + amount` overflow akan revert (checked arithmetic) — fail-closed, bukan fail-open. (Ditinjau dari kode; bukan PoC.)
- **Deadline submit:** `submitMilestone` menolak submit lewat deadline; deadline 0 = tanpa deadline (by-design).
- **`setAgentURI` / `register`:** tanpa validasi URI dan identitas sybil tanpa batas — limitasi demo yang sama dengan keluarga A4/A9, tidak ada dana yang dipertaruhkan, dicatat di sini bukan sebagai temuan baru.

## Ringkasan severity

| ID | Severity | Status | File:line |
|---|---|---|---|
| A1 arbiter 0 → dispute terkunci selamanya | HIGH | BERTAHAN | `MilestoneEscrow.sol:141-148,232` |
| A2 agent == worker → self-approve | MEDIUM | BERTAHAN | `MilestoneEscrow.sol:141-148,196` |
| A6 cancel clawback Submitted (worker tanpa recourse) | MEDIUM | BERTAHAN (baru) | `MilestoneEscrow.sol:266-285` |
| A7 arbiter == payer/worker/agent → self-arbitration | MEDIUM | BERTAHAN (baru) | `MilestoneEscrow.sol:141-148,232` |
| A8 window raksasa → overflow, Approved terkunci | MEDIUM | BERTAHAN (baru) | `MilestoneEscrow.sol:217,230` |
| A3 window 0 → tidak bisa dispute | LOW | BERTAHAN | `MilestoneEscrow.sol:217,230` |
| A5 Submitted lewat deadline: refund hanya via cancel total | LOW | BERTAHAN | `MilestoneEscrow.sol:247-258` |
| A9 feedback tak terbatas → mean rusak + `getSummary` DoS | LOW | BERTAHAN (baru) | `AgentRegistry.sol:66-93,104-126` |
| A10 fee-on-transfer → release terakhir gagal | INFO | BERTAHAN (baru) | `MilestoneEscrow.sol:169-173` |
| — | — | GUGUR: tidak ada kandidat A1–A5 yang gugur | Semua A1–A5 terkonfirmasi lewat PoC |

**Tidak ada kandidat yang GUGUR** — A1, A2, A3, A5 semuanya terkonfirmasi oleh PoC; A4 (keluarga feedback) terkonfirmasi dan meluas menjadi A9 (termasuk DoS overflow). 5 temuan baru (A6–A10) ditambahkan.

## Artefak

- PoC: `~/workspace/hackathons/aevum/test/AuditPoC.t.sol` (18 test, 38/38 total dengan baseline; `src/` tidak diubah)
- Laporan ini: `~/workspace/hackathons/aevum/AUDIT-HUNT.md`
- MAP asal (jangan laporkan ulang yang bersih di sana): `~/workspace/hackathons/SELF-AUDIT-2026-11-21.md` §3

## Rekomendasi fix (urutan prioritas, semua kecil — `require` di `createJob` + 1 perubahan perilaku)

1. `createJob`: `require(arbiter != address(0))` — menutup A1.
2. `createJob`: `require(agent != worker)` — menutup A2.
3. `createJob`: `require(arbiter != payer && arbiter != worker && arbiter != agent)` — menutup A7.
4. `createJob`: batasi `disputeWindow` (mis. `1 hours <= window <= 365 days`) — menutup A3 + A8; atau bandingkan via `block.timestamp - approvedAt >= window`.
5. `cancelJob` / eskalasi worker (A6 + A5): putuskan desain — Submitted tidak ikut di-refund cancel, atau tambah approval-deadline + eskalasi worker ke arbiter.
6. `giveFeedback`: validasi `value` ke −100..100 (A9).
7. Opsional: cek saldo pasca-deposit (A10) bila escrow akan dipakai dengan token selain tUSD8 resmi.
