# AUDIT-DISPROOF — Aevum MilestoneEscrow + AgentRegistry

- **Tanggal:** 2026-11-21 (disproof atas `AUDIT-HUNT.md` hari yang sama)
- **Scope:** sama dengan hunt — `src/MilestoneEscrow.sol`, `src/AgentRegistry.sol`, `script/Deploy.s.sol`
- **Metode:** serang tiap klaim hunt: (1) apakah jalur exploit benar-benar terjadi, (2) apakah prekondisinya realistis, (3) apakah PoC membuktikan dampak yang diklaim, (4) apakah ada mitigasi di kode/dokumen yang terlewat, (5) apakah severity tepat. Counter-PoC di `test/AuditDisproof.t.sol` (baru, `src/` dan test lama TIDAK diubah).
- **Aturan yang dipakai:** ini build hackathon DEMO di testnet, tapi "cuma demo" TIDAK dipakai sebagai alasan gugur otomatis. Yang dipakai sebagai alasan gugur/turun: perilaku **disengaja dan terdokumentasi** (natspec/README), prekondisi **tidak realistis**, dampak **tidak ada / bisa pulih**, atau **mitigasi yang sudah ada** di kode/desain. Perubahan logika bisnis di luar fix keamanan dilarang — jadi temuan level desain yang perilakunya memang didokumentasikan verdict-nya DOWNGRADED ke Info/dokumentasi, bukan confirmed.

## Ringkasan verdict

| ID | Hunt | Verdict disproof | Severity final |
|---|---|---|---|
| A1 arbiter 0 → Disputed terkunci | HIGH | DOWNGRADED (mekanisme benar, severity turun) | MEDIUM |
| A2 agent == worker → self-approve | MEDIUM | CONFIRMED | MEDIUM |
| A6 cancel clawback Submitted | MEDIUM | DOWNGRADED (perilaku terdokumentasi) | INFO (dokumentasi) |
| A7 arbiter == payer/worker/agent | MEDIUM | CONFIRMED | MEDIUM |
| A8 window raksasa → overflow | MEDIUM | DOWNGRADED (preconditions absurd) | LOW |
| A3 window 0 → tidak bisa dispute | LOW | DOWNGRADED (pilihan payer, instant-release) | INFO (dokumentasi) |
| A5 Submitted lewat deadline, refund hanya via cancel | LOW | DOWNGRADED (scope terdokumentasi, tanpa kehilangan dana) | INFO (dokumentasi) |
| A9 feedback tak terbatas → mean rusak + getSummary DoS | LOW | DOWNGRADED (DoS permanen TERBANTAH; sybil by-design) | INFO (hardening opsional) |
| A10 fee-on-transfer → release terakhir gagal | INFO | REFUTED (tidak berlaku untuk deployment ini) | — (catatan dokumentasi) |

**Yang lolos ke fix kode: A1, A2, A7** (ketiganya satu `require` di `createJob`) **+ A8 sebagai hardening murah opsional** (pola perbandingan aman, tanpa mengubah perilaku untuk window wajar).

## A1 — DOWNGRADED HIGH → MEDIUM — arbiter == address(0): Disputed terkunci

**Serangan yang dicoba.** (a) Apakah ada jalan keluar yang terlewat? Tidak — dicek ulang: `resolveDispute` butuh `msg.sender == 0` (mustahil), `cancelJob` hanya menyentuh Pending/Submitted, `releaseMilestone` butuh Approved. PoC hunt `testA1_ArbiterZeroLocksDisputedFunds` benar: M1 terkunci permanen. Mekanisme **tidak terbantah**. (b) Apakah komentar kode membenarkan 0? Justru sebaliknya — komentar `createJob` ("pass address(0) only if you accept no disputes") **menyesatkan**: `disputeMilestone` tetap bisa dipanggil walau arbiter 0, jadi premis "no disputes" di komentar itu palsu. Ini cacat nyata, bukan perilaku yang didokumentasikan dengan benar.

**Yang membuat severity turun.** Tidak ada penyerang eksternal yang bisa memicu ini: arbiter dipilih payer di `createJob`, dan penguncian butuh rangkaian tiga langkah payer sendiri — set arbiter 0, approve, lalu dispute. Payer adalah korban bersama (dananya sendiri yang terkunci), bukan pihak yang diuntungkan. Korban tak bersalah memang ada (worker yang sudah kerja dan tidak dibayar), tapi pemicunya tetap miskonfigurasi payer sendiri, bukan aksi adversarial. Dalam kalibrasi audit standar, "permanent loss yang butuh privileged misconfiguration + self-harm, tanpa attacker yang diuntungkan" = MEDIUM, bukan HIGH.

**Fix kandidat (minimal, 1 baris):** `require(arbiter != address(0), "zero arbiter")` di `createJob`. Alternatif yang lebih lemah (revert di `disputeMilestone` bila arbiter 0) tidak disarankan — membiarkan job cacat dibuat.

## A2 — CONFIRMED MEDIUM — agent == worker: worker self-approve

**Serangan yang dicoba dan gagal membantah.** (a) "Payer yang memilih agent, jadi ini pilihan payer, bukan bug." Gagal sebagai bantahan: kontrak sendiri sudah menegakkan pemisahan peran yang analog — `require(worker != msg.sender, "payer cannot be worker")` (`MilestoneEscrow.sol`, `createJob`) — tapi tidak menegakkan `agent != worker`, padahal keduanya adalah pemisahan peran yang sama kelasnya. Inkonsistensi internal ini yang membuat temuan bertahan. (b) "Cap/expiry/revoke membatasi." Tidak membantah: cap bisa diset sebesar total job, expiry 30 hari, dan revoke butuh payer sadar dulu. PoC hunt membuktikan worker dibayar M1 tanpa satu pun aksi payer. (c) "Worker bisa meyakinkan payer" — justru itu skenario realistisnya (social engineering: "pakai alamat agent saya biar approve otomatis"), dan natspec mengklaim "least privilege by construction" — klaim yang diruntuhkan konfigurasi ini.

**Mitigasi yang ada (membatasi severity, bukan menggugurkan):** counter-PoC `testDisproof_A2A7_RoleConfusionVisibleOnChainBeforeWork` membuktikan konfigurasi `agent == worker` terbaca on-chain lewat `jobs(jobId)` sebelum worker mengerjakan apa pun — jadi ini cacat yang *terdeteksi*, bukan tersembunyi. Itu alasan severity tetap MEDIUM, bukan naik.

**Fix kandidat (minimal, 1 baris):** `require(agent != worker, "agent cannot be worker")` di `createJob`. `agent == payer` tetap dibiarkan (tidak berbahaya — payer sudah bisa approve langsung), sesuai catatan hunt.

## A6 — DOWNGRADED MEDIUM → INFO (dokumentasi) — cancelJob clawback Submitted

**Bantahan berhasil: perilaku ini didokumentasikan secara eksplisit, bukan penyimpangan.** Natspec `cancelJob` (`MilestoneEscrow.sol`):

> "Cancel the job. Refunds every milestone still Pending or Submitted. Approved/Disputed milestones must resolve normally, so an approval can never be silently clawed back."

README juga mendokumentasikannya ("cancelJob (refunds Pending/Submitted only; Approved milestones must resolve normally)"). PoC hunt `testA6_PayerClawsBackSubmittedViaCancel` membuktikan perilaku **yang persis tertulis** — bukan deviasi. Counter-PoC `testDisproof_A6_CancelMatchesDocumentedNatspec` menegaskan sisi lain natspec yang sama: setelah cancel, milestone Approved TIDAK ikut ter-refund dan tetap bisa release (worker dibayar M1). Batas perlindungan worker adalah event approval, dan itu dinyatakan eksplisit di natspec.

**Kenapa bukan confirmed:** tidak ada klaim keamanan yang dilanggar. Kontrak tidak pernah menjanjikan pembayaran untuk kerja yang belum di-approve; dana Submitted secara desain masih milik payer sampai approval. Celah "worker tanpa recourse" adalah **limitasi desain**, bukan vulnerabilitas — dan menutupnya (arbiter-eskalasi worker / approval-deadline) adalah **perubahan logika bisnis**, yang dilarang tugas ini. Hunt sendiri mengakui opsi (c): dokumentasikan bahwa Submitted = masih milik payer.

**Tindakan (tanpa perubahan kode):** dokumentasikan eksplisit di README + natspec bahwa kerja Submitted belum dibayar dan masih milik payer sampai approval, supaya worker tahu aturannya sebelum submit. Bila nanti diputuskan mengubah desain (eskalasi worker ke arbiter), itu keputusan produk, bukan fix keamanan.

## A7 — CONFIRMED MEDIUM — arbiter tidak divalidasi: self-arbitration

**Serangan yang dicoba dan gagal membantah.** (a) "README mendokumentasikan asumsi trust arbiter ('pick a neutral arbiter per job')." Benar sebagai dokumentasi asumsi — tapi asumsi yang **tidak ditegakkan sama sekali** oleh kontrak, padahal penegakannya 1 baris. Natspec `createJob` menyebut arbiter sebagai "Neutral resolver for disputes"; `arbiter == payer/worker/agent` melanggar klaim netralitas itu secara langsung. Dokumentasi asumsi tidak sama dengan perilaku yang disengaja — bandingkan dengan A6, di mana natspec secara eksplisit menjelaskan perilaku yang dipersoalkan. (b) "Payer yang memilih arbiter." Sama seperti A2: pemicu adalah miskonfigurasi payer, tapi korban adalah pihak lain (worker dirugikan di A7a/A7c, payer dirugikan di A7b), dan PoC hunt membuktikan ketiganya (refund sepihak payer, bayar-diri worker, agent-arbiter menganulir dispute payer). (c) "Tidak ada jalan keluar yang terlewat" — tidak ada; `resolveDispute` adalah satu-satunya penengah dan ia yang disusupi.

**Mitigasi yang ada (membatasi severity):** sama seperti A2 — counter-PoC `testDisproof_A2A7_RoleConfusionVisibleOnChainBeforeWork` membuktikan arbiter yang tidak netral terbaca on-chain sebelum worker bekerja, jadi counterparty bisa menolak job itu. Severity tetap MEDIUM.

**Fix kandidat (minimal, 1 baris):** `require(arbiter != payer && arbiter != worker && arbiter != agent)` di `createJob`. (Bila `agent == 0`, syarat `arbiter != agent` sudah tercakup oleh fix A1.)

## A8 — DOWNGRADED MEDIUM → LOW — disputeWindow raksasa: overflow kunci Approved

**Bantahan berhasil: preconditions absurd, terkuantifikasi.** Counter-PoC `testDisproof_A8_CenturyWindowReleasesFine` membuktikan window ~100 tahun (36.500 hari) release normal. Counter-PoC `testDisproof_A8_WindowJustBelowOverflowThresholdDoesNotPanic` mematok ambang persisnya: overflow hanya terjadi bila `window > type(uint256).max - approvedAt`. Dengan `approvedAt` ≈ 1,8 miliar (2027), pita rentannya hanya selebar ~1,8 miliar dari 2^256 — caller harus memilih window dalam ~57 tahun dari nilai maksimum uint256. Tidak ada input yang masuk akal, sengaja maupun tidak, yang sampai ke sana; "window besar" yang realistis (hari/minggu/bulan/tahun, bahkan seabad) tidak pernah overflow.

**Dampak bila terpicu tetap nyata** (M1 terkunci permanen — PoC hunt benar), tapi likelihood-nya praktis nol dan satu-satunya aktor yang bisa memicunya adalah payer yang merugikan dirinya sendiri (dananya sendiri ikut terkunci; ini griefing dengan biaya sendiri, bukan pencurian). MEDIUM terlalu tinggi untuk "impact maksimal × likelihood nyaris nol dengan input absurd".

**Fix kandidat (murah, opsional, tanpa ubah perilaku wajar):** ganti pola perbandingan di `releaseMilestone`/`disputeMilestone` menjadi `block.timestamp - approvedAt >= window` / `< window` — aman dari overflow karena `block.timestamp >= approvedAt` selalu benar. Pembatasan `disputeWindow <= 365 days` di `createJob` TIDAK direkomendasikan tanpa keputusan produk (itu pembatasan parameter bisnis).

## A3 — DOWNGRADED LOW → INFO (dokumentasi) — disputeWindow == 0

**Bantahan berhasil: tidak ada korban pihak ketiga, tidak ada perilaku tersembunyi.** Window 0 berarti persis apa yang tertulis di parameter: 0 detik antara approval dan release. Counter-PoC `testDisproof_A3_ZeroWindowIsSelfConsistentInstantRelease` membuktikan alirannya konsisten-sendiri: release di blok yang sama sukses, worker dibayar M1, tidak ada dana terkunci, M2 tetap hidup dan bisa di-cancel/refund penuh. Satu-satunya pihak yang "dirugikan" adalah payer sendiri — ia melepaskan hak disputenya sendiri, atas pilihannya sendiri, lewat parameter yang ia set dan yang terbaca on-chain. Worker justru diuntungkan (bayar instan). Tidak ada inkonsistensi internal seperti di A1 (komentar menyesatkan) atau A2/A7 (klaim netralitas/least-privilege dilanggar).

**Kenapa bukan fix kode:** `require(disputeWindow >= 1 hours)` akan menghapus mode instant-release yang sah (pekerja tepercaya, demo) — itu perubahan logika bisnis, di luar lingkup tugas ini. Yang hilang hanyalah keeksplisitan: tidak ada yang menyatakan 0 = instant-release.

**Tindakan (tanpa perubahan kode):** dokumentasikan di natspec `createJob` + README bahwa `disputeWindow == 0` berarti instant-release tanpa kemungkinan dispute.

## A5 — DOWNGRADED LOW → INFO (dokumentasi) — Submitted lewat deadline: refund hanya via cancel total

**Bantahan berhasil: scope terdokumentasi + tidak ada kehilangan dana.** Natspec `refundMilestone` (`MilestoneEscrow.sol`): "Refund a single milestone the worker never submitted in time." — scope-nya eksplisit hanya untuk milestone yang *tidak pernah* disubmit. Counter-PoC `testDisproof_A5_RefundWorksAsDocumentedForNeverSubmitted` membuktikan jalur yang didokumentasikan itu bekerja (refund M1 setelah deadline, M2 tetap Pending dan hidup). Counter-PoC `testDisproof_A5_SubmittedPastDeadlineLosesNoFunds` membuktikan kasus Submitted tidak kehilangan dana apa pun — escape via `cancelJob` mengembalikan penuh. Yang hilang hanyalah **granularitas** (all-or-nothing), bukan dana, bukan akses, bukan keamanan.

**Kenapa bukan fix kode:** mengizinkan refund per-milestone untuk Submitted yang deadline-nya lewat sama saja dengan melegalkan clawback A6 per-milestone — keputusan desain, bukan fix keamanan. Hunt sendiri mengakui "dana tidak hilang (escape ada)".

**Tindakan (tanpa perubahan kode):** dokumentasikan bahwa Submitted yang melewati deadline hanya bisa di-refund lewat `cancelJob` (seluruh job), sebagai limitasi yang diketahui.

## A9 — DOWNGRADED LOW → INFO (hardening opsional) — AgentRegistry: feedback tak terbatas

Tiga sub-klaim, tiga verdict berbeda:

**A9b — "permanent getSummary DoS" — TERBANTAH.** Klaim hunt: dua review besar → `sum` overflow → `getSummary` revert "selamanya (feedback tidak bisa dihapus)". Yang terlewat hunt: `getSummary` **terfilter oleh caller** — hanya review dari `clientAddresses` yang diberikan caller yang dijumlahkan (`AgentRegistry.sol:104-126`). Counter-PoC `testDisproof_A9b_SumOverflowRecoverableViaCallerFilter` membuktikan: summary yang menyertakan kedua penyerang memang revert (PoC hunt direplikasi), tapi caller yang sama, agent yang sama, feedback yang sama — cukup dengan **menghapus penyerang dari daftar trusted** — mendapat summary yang benar (count 1, mean 100). "Permanen" hanya berlaku bila caller bersikeras mempercayai penyerang. Ini bukan DoS permanen; ini filter trust yang bekerja sesuai desain EIP-8004.

**A9c — sybil spam — TERBANTAH sebagai vulnerabilitas.** Counter-PoC `testDisproof_A9c_SybilOnlyCountsIfCallerTrustsSybils`: 10 alamat fresh memberi -100, tapi caller yang hanya mempercayai reviewer asli tetap mendapat mean +100 — review sybil tidak terlihat sama sekali. Feedback permissionless + mean terfilter-trust adalah desain EIP-8004 yang diadopsi registry ini; ketahanan sybil murni memang limitasi desain demo yang sudah diakui hunt sendiri ("dokumentasikan, jangan klaim sebagai reputasi tahan sybil"). Bukan temuan keamanan.

**A9a — satu review `type(int256).max` menggeser mean — tersisa sebagai catatan hardening minor.** Mekanismenya benar, tapi hanya berdampak pada caller yang mempercayai reviewer itu, dan hanya pada reputasi (tanpa dana). Nilai di luar konvensi yang didokumentasikan di komentar struct ("e.g. -100..100") tidak ditegakkan. Fix opsional yang murah dan tidak mengubah logika bisnis (konvensi sudah tertulis): `require(value >= -100 && value <= 100)` di `giveFeedback`. Ini satu-satunya bagian A9 yang layak dipertimbangkan sebagai perubahan kode, dan sifatnya hardening, bukan penutup lubang dana.

## A10 — REFUTED (tidak berlaku untuk deployment ini) — fee-on-transfer

**Bantahan berhasil: token yang dipakai bukan fee-token, dan itu terverifikasi.** Deploy memakai tUSD8 resmi `0x456569838f1d43009A91ebA4263147Afd7233483` (`script/Deploy.s.sol`, konstanta `DEFAULT_TUSD8`), ERC20 standar 6 desimal tanpa fee (terverifikasi di MAP). PoC hunt membuktikan skenario itu **dengan token lain** (`FeeToken` lokal di file PoC) — bukan dengan token deployment. Counter-PoC `testDisproof_A10_StandardTokenExactDepositAndFullRelease` membuktikan dengan token standar (MockTUSD8, cerminan tUSD8 resmi): deposit tiba persis 150, kedua milestone release penuh, escrow 0, tidak ada yang tersangkut.

**Tindakan (tanpa perubahan kode):** satu baris dokumentasi di natspec `MilestoneEscrow` bahwa escrow mengasumsikan token ERC20 standar tanpa fee-on-transfer; jangan deploy ulang dengan fee-token. Cek saldo pasca-deposit hanya relevan bila escrow dipakai ulang dengan token lain.

## Yang dicoba dibantah tapi BERTAHAN (ringkasan serangan yang gagal)

- **A1:** dicari escape hatch (resolve/cancel/release/refund) — tidak ada. Komentar kode justru menyesatkan, bukan membenarkan.
- **A2:** argumen "pilihan payer" gagal karena kontrak sendiri menegakkan `payer != worker` tapi tidak `agent != worker`; cap/expiry/revoke tidak mencegah self-approve dalam cap.
- **A7:** argumen "asumsi trust terdokumentasi di README" gagal karena asumsi tanpa penegakan, dan natspec mengklaim arbiter "neutral" — konfigurasi self-arbitration melanggar klaim itu secara langsung.

## Artefak & hasil test

- Counter-PoC: `~/workspace/hackathons/aevum/test/AuditDisproof.t.sol` — 10 test baru (D-A8 ×2, D-A3, D-A5 ×2, D-A6, D-A9b, D-A9c, D-A10, D-A2/A7).
- `forge test` → **48/48 PASS** (20 baseline + 18 PoC hunt + 10 disproof). `src/` dan test lama TIDAK diubah.
- Catatan harness: saat menulis D-A10, ditemukan quirk Foundry 1.9.0 — `block.timestamp` yang dibaca di dalam test contract bisa basi setelah `vm.warp` (direproduksi dengan test minimal tanpa kontrak apa pun; pola warp relatif yang sama lolos di PoC A10 tapi gagal di test saya). Solusi: target warp absolut dari `t0` yang ditangkap sekali (lihat komentar di D-A10). Ini quirk test-harness, bukan perilaku kontrak.

## Rekomendasi fix final (urutan prioritas, semua minimal)

1. `createJob`: `require(arbiter != address(0))` — menutup A1 (MEDIUM).
2. `createJob`: `require(agent != worker)` — menutup A2 (MEDIUM).
3. `createJob`: `require(arbiter != payer && arbiter != worker && arbiter != agent)` — menutup A7 (MEDIUM).
4. Opsional hardening: pola perbandingan aman `block.timestamp - approvedAt >= window` di `releaseMilestone`/`disputeMilestone` — menutup A8 (LOW) tanpa mengubah perilaku window wajar.
5. Opsional hardening: `require(value >= -100 && value <= 100)` di `giveFeedback` — A9a (INFO).
6. Dokumentasi saja (tanpa perubahan kode): A6 (Submitted = milik payer sampai approval), A3 (window 0 = instant-release), A5 (Submitted lewat deadline hanya via cancelJob), A9b/A9c (trust filter caller; bukan reputasi tahan sybil), A10 (hanya token standar tanpa fee).
