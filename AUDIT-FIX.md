# AUDIT-FIX — Aevum MilestoneEscrow + AgentRegistry

- **Tanggal:** 2026-11-21 (fix atas `AUDIT-HUNT.md`, mengikuti verdict `AUDIT-DISPROOF.md`)
- **Scope:** `src/MilestoneEscrow.sol`, `src/AgentRegistry.sol`; test regresi di `test/AuditPoC.t.sol` + 2 test yang diperbarui di `test/AuditDisproof.t.sol`
- **Aturan dipatuhi:** tidak deploy, tidak submit, tidak sentuh wallet/seed/key, tanpa mainnet, tanpa dana nyata. Tidak ada perubahan logika bisnis di luar fix keamanan — alur demo tetap `create → submit → approve → release / dispute → resolve`.
- **Hasil test:** `forge test` (Foundry 1.9.0) → **50/50 PASS** (20 baseline + 20 PoC/regresi + 10 disproof; sebelumnya 48/48). Baseline `test/MilestoneEscrow.t.sol` (16) + `test/AgentRegistry.t.sol` (4) **tidak diubah dan semuanya lolos**.

## Fix kode (wajib + hardening)

### A1 — MEDIUM — `arbiter == address(0)` → Disputed terkunci selamanya
- **Fix:** `src/MilestoneEscrow.sol:147` — `require(arbiter != address(0), "zero arbiter")` di `createJob`, sebelum deposit. Komentar menyesatkan di natspec `createJob` ("pass address(0) only if you accept no disputes") diganti dengan syarat eksplisit (`src/MilestoneEscrow.sol:113-118`).
- **Mengapa minimal:** 1 require di pintu masuk; job cacat tidak pernah dibuat, jadi tidak perlu escape hatch di `resolveDispute`/`cancelJob`. Alternatif yang lebih lemah (revert di `disputeMilestone` bila arbiter 0) ditolak sesuai disproof — membiarkan job cacat dibuat.
- **Bukti test:** `testFix_A1_ZeroArbiterRejected` (`test/AuditPoC.t.sol:175`) — PASS. `createJob` dengan arbiter 0 revert `"zero arbiter"`; job dengan arbiter valid tetap dibuat dan dispute-nya tetap bisa di-resolve arbiter (worker dibayar M1).

### A2 — MEDIUM — `agent == worker` → worker self-approve
- **Fix:** `src/MilestoneEscrow.sol:149` — `require(agent != worker, "agent cannot be worker")` di `createJob`. Natspec param `agent` diperjelas (`src/MilestoneEscrow.sol:122-124`).
- **Mengapa minimal:** 1 require, sejajar dengan `require(worker != msg.sender)` yang sudah ada — menutup inkonsistensi pemisahan peran yang sama kelasnya. `agent == payer` sengaja **tetap dibolehkan** (payer memang bisa approve langsung; tidak ada privilege baru).
- **Bukti test:** `testFix_A2_AgentIsWorkerRejected` (`test/AuditPoC.t.sol:197`) — PASS (revert `"agent cannot be worker"`); `testFix_A2_AgentIsPayerStillAllowed` (`test/AuditPoC.t.sol:207`) — PASS (job agent==payer dibuat, approve, release penuh M1 ke worker setelah window).

### A7 — MEDIUM — `arbiter` tidak divalidasi → self-arbitration
- **Fix:** `src/MilestoneEscrow.sol:154` — `require(arbiter != msg.sender && arbiter != worker && arbiter != agent, "arbiter not neutral")` di `createJob` (`msg.sender` = payer di sini).
- **Mengapa minimal:** 1 require. Urutan sengaja benar: `arbiter != address(0)` (A1, baris 147) dicek **lebih dulu**, jadi bila `agent == address(0)` (tidak ada agent), cek `arbiter != agent` otomatis terpenuhi dan tidak pernah menolak job valid — tidak ada false positive untuk job tanpa agent.
- **Bukti test:** `testFix_A7a_ArbiterIsPayerRejected`, `testFix_A7b_ArbiterIsWorkerRejected`, `testFix_A7c_ArbiterIsAgentRejected` (`test/AuditPoC.t.sol:271,279,287`) — PASS (ketiganya revert `"arbiter not neutral"`); `testFix_A7_AgentZeroWithNeutralArbiterStillAllowed` (`test/AuditPoC.t.sol:298`) — PASS (job agent==0 + arbiter netral dibuat, dispute di-resolve arbiter, worker dibayar M1 — membuktikan edge case urutan cek aman).

### A8 — LOW — `disputeWindow` raksasa → overflow, milestone Approved terkunci
- **Fix (hardening, tanpa batas parameter):** pola perbandingan aman dari overflow di `src/MilestoneEscrow.sol:238` (`releaseMilestone`) dan `:252` (`disputeMilestone`): `block.timestamp >= m.approvedAt && block.timestamp - m.approvedAt >=/< job.disputeWindow`, dengan string revert lama dipertahankan (`"dispute window open"` / `"window closed"`). Pengurangan tidak bisa overflow karena `approvedAt <= block.timestamp` (timestamp tidak pernah mundur); guard eksplisit `block.timestamp >= m.approvedAt` membuat kasus teoretis timestamp lebih awal fail-closed dengan revert string yang sama, bukan panic.
- **Mengapa minimal:** 2 baris perbandingan diganti; perilaku untuk semua window wajar identik (batas detik-yang-sama tidak berubah — `testDisputeAfterWindowClosedReverts` baseline tetap PASS). Pembatasan `disputeWindow <= 365 days` **tidak** diterapkan — itu pembatasan parameter bisnis, ditolak sesuai disproof.
- **Bukti test:** `testFix_A8_HugeDisputeWindowNoLongerBricks` (`test/AuditPoC.t.sol:314`) — PASS. Window `type(uint256).max`: release revert bersih `"dispute window open"` (bukan panic), dispute sukses, arbiter resolve bayar worker M1. Disproof lama tetap PASS: `testDisproof_A8_CenturyWindowReleasesFine`, `testDisproof_A8_WindowJustBelowOverflowThresholdDoesNotPanic`.

### A9a — INFO (hardening) — `giveFeedback` nilai tak terbatas
- **Fix:** `src/AgentRegistry.sol:77` — `require(value >= -100 && value <= 100, "value out of range")` di `giveFeedback`, menegakkan konvensi `-100..100` yang sudah tertulis di komentar struct `Feedback`.
- **Mengapa minimal:** 1 require; tidak mengubah logika reputasi (mean terfilter-trust di `getSummary` tidak disentuh). Nilai baseline yang dipakai test lama (90, 80, 10) tetap dalam rentang.
- **Bukti test:** `testFix_A9a_ValueOutOfRangeRejected` (`test/AuditPoC.t.sol:334`) — PASS (`type(int256).max/min`, 101, −101 revert; batas −100/+100 diterima, mean 0 benar); `testFix_A9b_CappedValuesCannotOverflowSummary` (`test/AuditPoC.t.sol:362`) — PASS (dua review +100 → mean 100, `getSummary` tidak revert). Disproof diperbarui: `testDisproof_A9b_SumOverflowNoLongerConstructible` (`test/AuditDisproof.t.sol:179`) — PASS (overflow tidak lagi bisa dikonstruksi; trust filter tetap bekerja).

## Dokumentasi saja (tanpa perubahan kode)

### A6 — INFO — Submitted = milik payer sampai approval
- **Dok:** natspec `cancelJob` `src/MilestoneEscrow.sol:292-298` — "Submitted milestones are still the payer's funds until approval: cancelling refunds them to the payer and the worker is paid nothing for submitted-but-unapproved work (A6, by design — the worker's protection starts at approval, not at submission)."
- **Tidak di-fix dengan kode karena:** perilaku persis seperti natspec/README yang sudah ada; menutupnya (eskalasi worker ke arbiter / approval-deadline) adalah perubahan logika bisnis, dilarang tugas ini.
- **Bukti test (perilaku tidak berubah):** `testA6_PayerClawsBackSubmittedViaCancel` (`test/AuditPoC.t.sol`, tidak diubah) dan `testDisproof_A6_CancelMatchesDocumentedNatspec` — PASS.

### A3 — INFO — window 0 = instant-release
- **Dok:** natspec param `disputeWindow` di `createJob` `src/MilestoneEscrow.sol:127-129` — "0 means instant release: the milestone becomes releasable in the same block and can no longer be disputed (A3, by design)."
- **Tidak di-fix dengan kode karena:** `require(disputeWindow >= 1 hours)` akan menghapus mode instant-release yang sah (pekerja tepercaya, demo); satu-satunya yang hilang adalah keeksplisitan.
- **Bukti test (perilaku tidak berubah):** `testA3_ZeroDisputeWindowNoDisputePossible` dan `testDisproof_A3_ZeroWindowIsSelfConsistentInstantRelease` — PASS.

### A5 — INFO — refundMilestone hanya untuk yang tidak pernah disubmit
- **Dok:** natspec `refundMilestone` `src/MilestoneEscrow.sol:276-279` — "A milestone already Submitted cannot be refunded here, even past its deadline; the only escape is cancelJob, which refunds the whole job (A5, known limitation — not a per-milestone refund)."
- **Tidak di-fix dengan kode karena:** mengizinkan refund per-milestone untuk Submitted sama saja dengan melegalkan clawback A6 per-milestone — keputusan desain, bukan fix keamanan; tidak ada dana yang hilang (escape via `cancelJob` ada).
- **Bukti test (perilaku tidak berubah):** `testA5_SubmittedPastDeadlineNoSingleRefund`, `testDisproof_A5_RefundWorksAsDocumentedForNeverSubmitted`, `testDisproof_A5_SubmittedPastDeadlineLosesNoFunds` — PASS.

### A10 — REFUTED — escrow hanya untuk token standar tanpa fee
- **Dok:** natspec header kontrak `src/MilestoneEscrow.sol:26-28` — "Assumes a standard ERC20 with no fee-on-transfer (the official tUSD8 used by the deployment). Do not deploy this escrow with a fee-on-transfer token: the deposit is trusted to arrive in full (A10)."
- **Tidak di-fix dengan kode karena:** token deployment (tUSD8 resmi `0x456569838f1d43009A91ebA4263147Afd7233483`) adalah ERC20 standar tanpa fee — temuan terbantah untuk deployment ini; cek saldo pasca-deposit hanya relevan bila escrow dipakai ulang dengan token lain.
- **Bukti test (perilaku tidak berubah):** `testA10_FeeTokenBreaksLastRelease` (mendokumentasikan limitasi dengan token lain) dan `testDisproof_A10_StandardTokenExactDepositAndFullRelease` — PASS.

### A9b/A9c — INFO — trust filter caller (bukan reputasi tahan sybil)
- **Dok:** natspec `getSummary` `src/AgentRegistry.sol:99` — review hanya dihitung bila caller memasukkan reviewer ke trusted list; review sybil/tidak tepercaya tidak terlihat oleh caller.
- **Tidak di-fix dengan kode karena:** feedback permissionless + mean terfilter-trust adalah desain EIP-8004 yang diadopsi; ketahanan sybil murni adalah limitasi desain demo, bukan vulnerabilitas (disproof). Satu-satunya perubahan kode di keluarga ini adalah A9a di atas.
- **Bukti test:** `testA9c_SybilSpamDrownsRealReview` (tidak diubah, mendokumentasikan limitasi) dan `testDisproof_A9c_SybilOnlyCountsIfCallerTrustsSybils` — PASS.

## Perubahan test (regresi)

- `test/AuditPoC.t.sol` (18 → 20 test): 7 test exploit lama diganti jadi regresi `testFix_*` yang assert perilaku baru (A1, A2 ×2, A7 ×4, A8, A9a, A9b — lihat tabel di atas). Test yang assert perilaku by-design (A3, A5, A6, A9c, A10) dan 5 CLEAN check **tidak diubah**.
- `test/AuditDisproof.t.sol` (10 test, jumlah sama): 2 test diperbarui karena mengandalkan konfigurasi lama yang kini ditolak — `testDisproof_A2A7_RoleConfusionRejectedAtCreation` (`test/AuditDisproof.t.sol:260`, dulu `...VisibleOnChainBeforeWork`: job self-dealing kini revert di creation, job valid tetap readable on-chain) dan `testDisproof_A9b_SumOverflowNoLongerConstructible` (`test/AuditDisproof.t.sol:179`, dulu `...RecoverableViaCallerFilter`: overflow tidak lagi bisa dikonstruksi). 8 test disproof lainnya tidak diubah.
- Baseline tidak dihapus dan tidak diubah: `test/MilestoneEscrow.t.sol` (16) + `test/AgentRegistry.t.sol` (4).
- Quirk Foundry 1.9.0 (dari `AUDIT-DISPROOF.md`) dihormati: test regresi baru yang memakai warp (`testFix_A2_AgentIsPayerStillAllowed`) memakai target warp absolut dari `t0` yang ditangkap sekali, bukan `block.timestamp` yang dibaca ulang setelah warp.

## Hasil full suite

```
forge test  (Foundry 1.9.0, ~/.foundry/bin/forge)
Ran 4 test suites: 50 tests passed, 0 failed, 0 skipped
  AgentRegistryTest:      4 passed
  AuditDisproof:         10 passed
  MilestoneEscrowTest:   16 passed
  AuditPoC:              20 passed
```
