;; title: CourtChain
;; version: 1.0.0
;; summary: Jury governance with cryptographic fairness and immutable verdict documentation
;; description: A decentralized court system on Stacks featuring commit-reveal voting for
;;              juror fairness, STX staking for juror registration, case lifecycle management,
;;              reputation tracking, and permanently recorded on-chain verdicts.

;; ============================================================
;; Constants
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED        (err u100))
(define-constant ERR-ALREADY-REGISTERED    (err u101))
(define-constant ERR-NOT-REGISTERED        (err u102))
(define-constant ERR-CASE-NOT-FOUND        (err u103))
(define-constant ERR-INVALID-STATUS        (err u104))
(define-constant ERR-ALREADY-ASSIGNED      (err u105))
(define-constant ERR-NOT-ASSIGNED          (err u106))
(define-constant ERR-ALREADY-COMMITTED     (err u107))
(define-constant ERR-NOT-COMMITTED         (err u108))
(define-constant ERR-ALREADY-REVEALED      (err u109))
(define-constant ERR-HASH-MISMATCH         (err u110))
(define-constant ERR-MIN-JURORS-NOT-MET    (err u111))
(define-constant ERR-SELF-CASE             (err u112))
(define-constant ERR-DEADLINE-PASSED       (err u113))

;; Case lifecycle status codes
(define-constant STATUS-OPEN   u0)   ;; accepting juror assignments
(define-constant STATUS-COMMIT u1)   ;; jurors submit blind vote commitments
(define-constant STATUS-REVEAL u2)   ;; jurors reveal votes for verification
(define-constant STATUS-CLOSED u3)   ;; verdict recorded, case immutably closed

;; Governance parameters
(define-constant MIN-JURORS    u3)          ;; minimum jurors required per case
(define-constant JUROR-STAKE   u1000000)    ;; 1 STX in microSTX to register as juror
(define-constant COMMIT-WINDOW u144)        ;; ~1 day in Stacks blocks for commit phase
(define-constant REVEAL-WINDOW u144)        ;; ~1 day in Stacks blocks for reveal phase

;; ============================================================
;; Data Variables
;; ============================================================

(define-data-var case-nonce      uint u0)
(define-data-var total-cases     uint u0)
(define-data-var total-jurors    uint u0)
(define-data-var total-verdicts  uint u0)

;; ============================================================
;; Data Maps
;; ============================================================

;; Registered jurors with reputation and stake tracking
(define-map jurors
  principal
  {
    registered:     bool,
    reputation:     uint,   ;; score 0-100; starts at 50
    stake:          uint,   ;; microSTX locked as collateral
    cases-served:   uint,
    cases-accurate: uint    ;; cases where juror voted with majority
  }
)

;; Case records containing all lifecycle metadata
(define-map cases
  uint  ;; case-id
  {
    plaintiff:        principal,
    defendant:        principal,
    evidence-hash:    (buff 32),   ;; SHA-256 of the external evidence bundle
    description-hash: (buff 32),   ;; SHA-256 of the case description document
    status:           uint,
    juror-count:      uint,
    commit-count:     uint,
    reveal-count:     uint,
    created-at:       uint,        ;; block height at filing
    commit-deadline:  uint,        ;; block height deadline for commits
    reveal-deadline:  uint         ;; block height deadline for reveals
  }
)

;; Juror assignment state per case
(define-map case-jurors
  { case-id: uint, juror: principal }
  { assigned: bool, commit-submitted: bool, vote-revealed: bool }
)

;; Cryptographic vote commitments: sha256(vote-byte || salt)
(define-map vote-commits
  { case-id: uint, juror: principal }
  { commit-hash: (buff 32) }
)

;; Revealed votes (visible only after the reveal phase)
(define-map vote-reveals
  { case-id: uint, juror: principal }
  { vote: bool, salt: (buff 32) }   ;; vote: true = guilty, false = not-guilty
)

;; Immutable verdict records - written once, never mutated
(define-map verdicts
  uint  ;; case-id
  {
    guilty-votes:     uint,
    not-guilty-votes: uint,
    verdict:          bool,        ;; true = guilty, false = not-guilty
    evidence-hash:    (buff 32),   ;; mirrored from case for standalone verification
    finalized-at:     uint,        ;; block height of finalization
    total-jurors:     uint
  }
)

;; ============================================================
;; Private Helpers
;; ============================================================

;; Derive the expected commitment hash from a plaintext vote and salt.
;; Jurors compute this off-chain and submit the result during commit phase.
(define-private (compute-commit-hash (vote bool) (salt (buff 32)))
  (sha256 (concat (if vote 0x01 0x00) salt))
)

;; Check whether a principal is an active registered juror
(define-private (is-juror-registered (juror principal))
  (match (map-get? jurors juror)
    entry (get registered entry)
    false
  )
)

;; Adjust juror reputation after a verdict is reached.
;; Voting with the majority increases reputation; against decreases it.
(define-private (update-juror-reputation (juror principal) (voted-with-majority bool))
  (match (map-get? jurors juror)
    entry
    (let (
      (cur-rep (get reputation entry))
      (new-rep (if voted-with-majority
        (if (< cur-rep u98) (+ cur-rep u2) u100)
        (if (> cur-rep u2)  (- cur-rep u2) u0)
      ))
    )
    (map-set jurors juror (merge entry {
      reputation:     new-rep,
      cases-served:   (+ (get cases-served entry) u1),
      cases-accurate: (if voted-with-majority
        (+ (get cases-accurate entry) u1)
        (get cases-accurate entry))
    }))
    )
    false
  )
)

;; Fold helper: accumulate guilty / not-guilty vote counts from revealed votes
(define-private (tally-vote
    (juror principal)
    (acc { case-id: uint, guilty: uint, not-guilty: uint })
  )
  (match (map-get? vote-reveals { case-id: (get case-id acc), juror: juror })
    r (if (get vote r)
        (merge acc { guilty: (+ (get guilty acc) u1) })
        (merge acc { not-guilty: (+ (get not-guilty acc) u1) })
      )
    acc
  )
)

;; Fold helper: update each juror's reputation relative to the majority verdict
(define-private (update-reputation
    (juror principal)
    (acc { case-id: uint, majority-verdict: bool })
  )
  (match (map-get? vote-reveals { case-id: (get case-id acc), juror: juror })
    r (begin
        (update-juror-reputation juror (is-eq (get vote r) (get majority-verdict acc)))
        acc
      )
    acc
  )
)

;; ============================================================
;; Public Functions
;; ============================================================

;; Register as a juror by locking 1 STX as a fairness bond.
;; Reputation starts at a neutral 50/100.
(define-public (register-juror)
  (let ((caller tx-sender))
  (asserts! (is-none (map-get? jurors caller)) ERR-ALREADY-REGISTERED)
  (try! (stx-transfer? JUROR-STAKE caller (as-contract tx-sender)))
  (map-set jurors caller {
    registered:     true,
    reputation:     u50,
    stake:          JUROR-STAKE,
    cases-served:   u0,
    cases-accurate: u0
  })
  (var-set total-jurors (+ (var-get total-jurors) u1))
  (ok true)
  )
)

;; Deregister and reclaim the staked STX.
;; Note: callers assigned to active cases should complete them first.
(define-public (deregister-juror)
  (let (
    (caller    tx-sender)
    (juror-data (unwrap! (map-get? jurors caller) ERR-NOT-REGISTERED))
  )
  (asserts! (get registered juror-data) ERR-NOT-REGISTERED)
  (try! (as-contract (stx-transfer? (get stake juror-data) tx-sender caller)))
  (map-set jurors caller (merge juror-data { registered: false, stake: u0 }))
  (var-set total-jurors (- (var-get total-jurors) u1))
  (ok true)
  )
)

;; File a new case on-chain. Returns the new case-id.
;; Both evidence and description are stored as SHA-256 hashes for integrity anchoring.
(define-public (file-case
    (defendant        principal)
    (evidence-hash    (buff 32))
    (description-hash (buff 32))
  )
  (let (
    (caller  tx-sender)
    (case-id (+ (var-get case-nonce) u1))
  )
  (asserts! (not (is-eq caller defendant)) ERR-SELF-CASE)
  (var-set case-nonce case-id)
  (var-set total-cases (+ (var-get total-cases) u1))
  (map-set cases case-id {
    plaintiff:        caller,
    defendant:        defendant,
    evidence-hash:    evidence-hash,
    description-hash: description-hash,
    status:           STATUS-OPEN,
    juror-count:      u0,
    commit-count:     u0,
    reveal-count:     u0,
    created-at:       stacks-block-height,
    commit-deadline:  u0,
    reveal-deadline:  u0
  })
  (ok case-id)
  )
)

;; A registered juror volunteers to serve on an open case.
;; Plaintiffs and defendants are excluded from serving.
(define-public (join-case (case-id uint))
  (let (
    (caller         tx-sender)
    (case-data      (unwrap! (map-get? cases case-id) ERR-CASE-NOT-FOUND))
    (assignment-key { case-id: case-id, juror: caller })
  )
  (asserts! (is-juror-registered caller) ERR-NOT-REGISTERED)
  (asserts! (is-eq (get status case-data) STATUS-OPEN) ERR-INVALID-STATUS)
  (asserts! (not (is-eq caller (get plaintiff case-data))) ERR-SELF-CASE)
  (asserts! (not (is-eq caller (get defendant case-data))) ERR-SELF-CASE)
  (asserts! (is-none (map-get? case-jurors assignment-key)) ERR-ALREADY-ASSIGNED)
  (map-set case-jurors assignment-key {
    assigned:         true,
    commit-submitted: false,
    vote-revealed:    false
  })
  (map-set cases case-id (merge case-data {
    juror-count: (+ (get juror-count case-data) u1)
  }))
  (ok true)
  )
)

;; Plaintiff or contract owner advances the case to commit phase.
;; Requires at least MIN-JURORS to be assigned.
(define-public (start-commit-phase (case-id uint))
  (let (
    (caller    tx-sender)
    (case-data (unwrap! (map-get? cases case-id) ERR-CASE-NOT-FOUND))
  )
  (asserts! (or (is-eq caller CONTRACT-OWNER)
                (is-eq caller (get plaintiff case-data))) ERR-NOT-AUTHORIZED)
  (asserts! (is-eq (get status case-data) STATUS-OPEN) ERR-INVALID-STATUS)
  (asserts! (>= (get juror-count case-data) MIN-JURORS) ERR-MIN-JURORS-NOT-MET)
  (map-set cases case-id (merge case-data {
    status:          STATUS-COMMIT,
    commit-deadline: (+ stacks-block-height COMMIT-WINDOW)
  }))
  (ok true)
  )
)

;; Juror submits a cryptographic commitment: sha256(vote-byte || salt).
;; The actual vote remains hidden until the reveal phase, preventing
;; vote manipulation based on others' choices (the "fairness mechanism").
(define-public (commit-vote (case-id uint) (commit-hash (buff 32)))
  (let (
    (caller         tx-sender)
    (case-data      (unwrap! (map-get? cases case-id) ERR-CASE-NOT-FOUND))
    (assignment-key { case-id: case-id, juror: caller })
    (assignment     (unwrap! (map-get? case-jurors assignment-key) ERR-NOT-ASSIGNED))
  )
  (asserts! (is-eq (get status case-data) STATUS-COMMIT) ERR-INVALID-STATUS)
  (asserts! (get assigned assignment) ERR-NOT-ASSIGNED)
  (asserts! (not (get commit-submitted assignment)) ERR-ALREADY-COMMITTED)
  (asserts! (<= stacks-block-height (get commit-deadline case-data)) ERR-DEADLINE-PASSED)
  (map-set vote-commits assignment-key { commit-hash: commit-hash })
  (map-set case-jurors assignment-key (merge assignment { commit-submitted: true }))
  (map-set cases case-id (merge case-data {
    commit-count: (+ (get commit-count case-data) u1)
  }))
  (ok true)
  )
)

;; Advance to reveal phase after sufficient commits are collected.
;; Plaintiff or owner may trigger once MIN-JURORS have committed.
(define-public (start-reveal-phase (case-id uint))
  (let (
    (caller    tx-sender)
    (case-data (unwrap! (map-get? cases case-id) ERR-CASE-NOT-FOUND))
  )
  (asserts! (or (is-eq caller CONTRACT-OWNER)
                (is-eq caller (get plaintiff case-data))) ERR-NOT-AUTHORIZED)
  (asserts! (is-eq (get status case-data) STATUS-COMMIT) ERR-INVALID-STATUS)
  (asserts! (>= (get commit-count case-data) MIN-JURORS) ERR-MIN-JURORS-NOT-MET)
  (map-set cases case-id (merge case-data {
    status:          STATUS-REVEAL,
    reveal-deadline: (+ stacks-block-height REVEAL-WINDOW)
  }))
  (ok true)
  )
)

;; Juror reveals their plaintext vote and salt.
;; The contract recomputes sha256(vote-byte || salt) and asserts it matches
;; the stored commitment, cryptographically proving the vote was not altered.
(define-public (reveal-vote (case-id uint) (vote bool) (salt (buff 32)))
  (let (
    (caller         tx-sender)
    (case-data      (unwrap! (map-get? cases case-id) ERR-CASE-NOT-FOUND))
    (assignment-key { case-id: case-id, juror: caller })
    (assignment     (unwrap! (map-get? case-jurors assignment-key) ERR-NOT-ASSIGNED))
    (commit-entry   (unwrap! (map-get? vote-commits assignment-key) ERR-NOT-COMMITTED))
    (expected-hash  (compute-commit-hash vote salt))
  )
  (asserts! (is-eq (get status case-data) STATUS-REVEAL) ERR-INVALID-STATUS)
  (asserts! (get assigned assignment) ERR-NOT-ASSIGNED)
  (asserts! (get commit-submitted assignment) ERR-NOT-COMMITTED)
  (asserts! (not (get vote-revealed assignment)) ERR-ALREADY-REVEALED)
  (asserts! (<= stacks-block-height (get reveal-deadline case-data)) ERR-DEADLINE-PASSED)
  (asserts! (is-eq expected-hash (get commit-hash commit-entry)) ERR-HASH-MISMATCH)
  (map-set vote-reveals assignment-key { vote: vote, salt: salt })
  (map-set case-jurors assignment-key (merge assignment { vote-revealed: true }))
  (map-set cases case-id (merge case-data {
    reveal-count: (+ (get reveal-count case-data) u1)
  }))
  (ok true)
  )
)

;; Tally all revealed votes, record an immutable verdict, and update reputations.
;; The caller supplies the list of jurors who participated (max 20).
;; Verdicts are stored permanently and can never be overwritten.
(define-public (finalize-verdict (case-id uint) (juror-list (list 20 principal)))
  (let (
    (case-data (unwrap! (map-get? cases case-id) ERR-CASE-NOT-FOUND))
  )
  (asserts! (is-eq (get status case-data) STATUS-REVEAL) ERR-INVALID-STATUS)
  (asserts! (>= (get reveal-count case-data) MIN-JURORS) ERR-MIN-JURORS-NOT-MET)
  (let (
    (vote-tally      (fold tally-vote juror-list { case-id: case-id, guilty: u0, not-guilty: u0 }))
    (guilty-votes    (get guilty vote-tally))
    (not-guilty-votes (get not-guilty vote-tally))
    (verdict         (> guilty-votes not-guilty-votes))
  )
  ;; Write the immutable verdict document
  (map-set verdicts case-id {
    guilty-votes:     guilty-votes,
    not-guilty-votes: not-guilty-votes,
    verdict:          verdict,
    evidence-hash:    (get evidence-hash case-data),
    finalized-at:     stacks-block-height,
    total-jurors:     (get reveal-count case-data)
  })
  (map-set cases case-id (merge case-data { status: STATUS-CLOSED }))
  (var-set total-verdicts (+ (var-get total-verdicts) u1))
  ;; Adjust each juror's reputation based on alignment with the majority
  (fold update-reputation juror-list { case-id: case-id, majority-verdict: verdict })
  (ok verdict)
  )
  )
)

;; ============================================================
;; Read-Only Functions
;; ============================================================

;; Retrieve full case metadata
(define-read-only (get-case (case-id uint))
  (map-get? cases case-id)
)

;; Retrieve the immutable verdict record for a closed case
(define-read-only (get-verdict (case-id uint))
  (map-get? verdicts case-id)
)

;; Retrieve juror profile, reputation, and stake information
(define-read-only (get-juror-info (juror principal))
  (map-get? jurors juror)
)

;; Retrieve a juror's assignment state on a specific case
(define-read-only (get-juror-assignment (case-id uint) (juror principal))
  (map-get? case-jurors { case-id: case-id, juror: juror })
)

;; Retrieve a juror's vote commitment hash (visible during and after commit phase)
(define-read-only (get-vote-commit (case-id uint) (juror principal))
  (map-get? vote-commits { case-id: case-id, juror: juror })
)

;; Retrieve a juror's revealed vote (visible after reveal phase)
(define-read-only (get-vote-reveal (case-id uint) (juror principal))
  (map-get? vote-reveals { case-id: case-id, juror: juror })
)

;; Check whether a principal is a currently active registered juror
(define-read-only (is-registered-juror (juror principal))
  (is-juror-registered juror)
)

;; Protocol-wide statistics
(define-read-only (get-protocol-stats)
  {
    total-cases:    (var-get total-cases),
    total-jurors:   (var-get total-jurors),
    total-verdicts: (var-get total-verdicts)
  }
)

;; Verify the integrity of a verdict's evidence hash.
;; Allows anyone to confirm the evidence anchored to a verdict matches
;; an expected hash, serving as an immutable provenance primitive.
(define-read-only (verify-evidence-integrity (case-id uint) (expected-hash (buff 32)))
  (match (map-get? verdicts case-id)
    v (ok (is-eq (get evidence-hash v) expected-hash))
    (err u103)
  )
)

;; Returns the numeric status code for a case
(define-read-only (get-case-status (case-id uint))
  (match (map-get? cases case-id)
    c (some (get status c))
    none
  )
)
