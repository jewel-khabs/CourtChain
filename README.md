# CourtChain

**Version:** 1.0.0
**Blockchain:** Stacks
**Language:** Clarity

CourtChain is a decentralized jury governance protocol built on the Stacks blockchain. It implements a complete court lifecycle with cryptographic fairness mechanisms, STX-bonded juror registration, commit-reveal voting to prevent vote manipulation, and permanently immutable on-chain verdict documentation. Every verdict written by CourtChain is stored on the Stacks blockchain and can never be altered or deleted, providing a tamper-proof record of the proceeding.

---

## Table of Contents

- [Features](#features)
- [Technical Specifications](#technical-specifications)
- [Installation and Setup](#installation-and-setup)
- [Contract Functions](#contract-functions)
  - [Public Functions](#public-functions)
  - [Read-Only Functions](#read-only-functions)
- [Deployment Guide](#deployment-guide)
- [Security Notes](#security-notes)

---

## Features

**Juror Registration with STX Staking**
Any principal may register as a juror by locking 1 STX (1,000,000 microSTX) as a fairness bond. The stake is held in escrow by the contract and returned upon deregistration, aligning juror incentives with honest participation.

**Case Filing and Evidence Anchoring**
Plaintiffs file cases on-chain by submitting SHA-256 hashes of an external evidence bundle and a case description document. The hashes anchor the off-chain evidence to the blockchain without storing raw data on-chain, keeping costs low while preserving integrity.

**Commit-Reveal Voting**
Jurors cast votes using a two-phase commit-reveal scheme. In the commit phase, each juror submits `sha256(vote-byte || salt)` without revealing their actual vote. In the reveal phase, jurors publish the plaintext vote and salt; the contract recomputes the hash on-chain and rejects any mismatches. This guarantees that no juror can observe others' votes before casting their own, eliminating bandwagon bias and coordinated manipulation.

**Time-Bounded Voting Windows**
Each phase is enforced by a block-height deadline. The commit window and reveal window are each approximately 144 blocks (~1 day on Stacks). Submissions past the deadline are rejected, preventing indefinitely stalled cases.

**Reputation Tracking**
Every juror carries a reputation score between 0 and 100, initialized at 50. After each case is finalized, jurors who voted with the majority receive +2 reputation (capped at 100) and those who voted against the majority lose 2 reputation (floored at 0). The score is updated atomically as part of verdict finalization.

**Immutable Verdict Records**
Upon finalization, a verdict document is written to the `verdicts` map. This record includes the guilty and not-guilty vote counts, the final verdict boolean, a mirrored copy of the evidence hash, the block height at finalization, and the total juror count. The record is written once and never mutated, providing a permanent provenance primitive.

**Evidence Integrity Verification**
Any external observer can call `verify-evidence-integrity` to confirm that the evidence hash stored in a verdict matches an expected hash. This allows anyone to prove, at any time, that a specific evidence bundle was the one considered during a trial.

**Protocol Statistics**
Global counters track total cases filed, total active jurors, and total verdicts finalized. These are accessible via a single read-only call.

---

## Technical Specifications

| Parameter | Value |
|---|---|
| Blockchain | Stacks |
| Smart Contract Language | Clarity |
| Contract Version | 1.0.0 |
| Minimum Jurors per Case | 3 |
| Juror Registration Stake | 1,000,000 microSTX (1 STX) |
| Commit Phase Window | 144 blocks (~24 hours) |
| Reveal Phase Window | 144 blocks (~24 hours) |
| Maximum Jurors per Finalization Call | 20 |
| Juror Reputation Range | 0 to 100 |
| Initial Juror Reputation | 50 |
| Reputation Increment (majority vote) | +2 |
| Reputation Decrement (minority vote) | -2 |
| Vote Commitment Algorithm | SHA-256 |
| Evidence Anchoring Algorithm | SHA-256 |

**Case Status Codes**

| Code | Constant | Description |
|---|---|---|
| `u0` | `STATUS-OPEN` | Accepting juror assignments |
| `u1` | `STATUS-COMMIT` | Jurors submit blind vote commitments |
| `u2` | `STATUS-REVEAL` | Jurors reveal votes for on-chain verification |
| `u3` | `STATUS-CLOSED` | Verdict recorded; case permanently closed |

**Error Codes**

| Code | Constant | Meaning |
|---|---|---|
| `u100` | `ERR-NOT-AUTHORIZED` | Caller does not have permission for this action |
| `u101` | `ERR-ALREADY-REGISTERED` | Principal is already a registered juror |
| `u102` | `ERR-NOT-REGISTERED` | Principal is not a registered juror |
| `u103` | `ERR-CASE-NOT-FOUND` | No case exists for the given case-id |
| `u104` | `ERR-INVALID-STATUS` | Case is not in the required status for this operation |
| `u105` | `ERR-ALREADY-ASSIGNED` | Juror is already assigned to this case |
| `u106` | `ERR-NOT-ASSIGNED` | Juror is not assigned to this case |
| `u107` | `ERR-ALREADY-COMMITTED` | Juror has already submitted a commitment for this case |
| `u108` | `ERR-NOT-COMMITTED` | Juror has not submitted a commitment for this case |
| `u109` | `ERR-ALREADY-REVEALED` | Juror has already revealed their vote for this case |
| `u110` | `ERR-HASH-MISMATCH` | Revealed vote does not match the stored commitment |
| `u111` | `ERR-MIN-JURORS-NOT-MET` | Not enough jurors have participated to proceed |
| `u112` | `ERR-SELF-CASE` | A party cannot act against themselves in a case |
| `u113` | `ERR-DEADLINE-PASSED` | The phase deadline has already passed |

**On-Chain Data Structures**

- `jurors` map — stores each registered juror's status, reputation, stake amount, cases served, and cases where they voted with the majority.
- `cases` map — stores full case metadata including parties, evidence hashes, lifecycle status, juror and vote counts, and block-height deadlines.
- `case-jurors` map — tracks per-juror assignment state (assigned, committed, revealed) for each case.
- `vote-commits` map — stores each juror's 32-byte SHA-256 commitment hash per case.
- `vote-reveals` map — stores each juror's revealed vote (bool) and salt (buff 32) after the reveal phase.
- `verdicts` map — permanently stores the finalized verdict record for each closed case.

---

## Installation and Setup

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v1.7.0 or later
- [Node.js](https://nodejs.org/) v18 or later (for test scripting, optional)
- A Stacks wallet with STX for deployment on testnet or mainnet

### Install Clarinet

```bash
# macOS via Homebrew
brew install clarinet

# Or via cargo (requires Rust)
cargo install clarinet
```

Verify the installation:

```bash
clarinet --version
```

### Clone the Repository

```bash
git clone https://github.com/your-org/courtchain.git
cd courtchain
```

### Initialize the Clarinet Project

If you are setting up from scratch rather than cloning an existing project:

```bash
clarinet new courtchain
cd courtchain
```

Place the contract source in `contracts/courtchain.clar` and register it in `Clarinet.toml`:

```toml
[contracts.courtchain]
path = "contracts/courtchain.clar"
clarity_version = 2
epoch = "2.5"
```

### Run the Local Development Console

```bash
clarinet console
```

This launches an interactive Clarity REPL with the contract deployed to a local simulated chain. You can call any function directly:

```clarity
(contract-call? .courtchain register-juror)
```

### Run Automated Tests

Place your test files in the `tests/` directory. Clarinet supports both Clarinet-native unit tests (written in Clarity) and integration tests written in TypeScript using Vitest.

```bash
# Run all tests
clarinet test

# Run with verbose output
clarinet test --reporter verbose
```

### Check Contract Syntax

```bash
clarinet check
```

This validates all contracts in the project for syntax and type errors without deploying.

---

## Contract Functions

### Public Functions

All public functions return a `response` type: `(ok ...)` on success or `(err uint)` on failure.

---

#### `register-juror`

```clarity
(define-public (register-juror))
```

**Description:** Registers the transaction sender as a juror. Transfers 1 STX (1,000,000 microSTX) from the caller to the contract as a stake. The juror's reputation is initialized to 50. Fails if the caller is already registered.

**Parameters:** None

**Returns:** `(ok true)` on success.

**Errors:** `ERR-ALREADY-REGISTERED (u101)`

---

#### `deregister-juror`

```clarity
(define-public (deregister-juror))
```

**Description:** Deregisters the transaction sender as a juror and returns their staked STX. Sets the juror's registered flag to false and their stake to zero. Callers who are currently assigned to active cases should complete those cases before deregistering to avoid abandoning ongoing proceedings.

**Parameters:** None

**Returns:** `(ok true)` on success.

**Errors:** `ERR-NOT-REGISTERED (u102)`

---

#### `file-case`

```clarity
(define-public (file-case
    (defendant        principal)
    (evidence-hash    (buff 32))
    (description-hash (buff 32))
))
```

**Description:** Files a new case on-chain. The caller becomes the plaintiff. Both the evidence bundle and the case description are anchored via their SHA-256 hashes. Returns the newly assigned case ID. A plaintiff cannot name themselves as the defendant.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `defendant` | `principal` | The Stacks address of the defendant |
| `evidence-hash` | `(buff 32)` | SHA-256 hash of the external evidence bundle |
| `description-hash` | `(buff 32)` | SHA-256 hash of the case description document |

**Returns:** `(ok uint)` where the uint is the new case ID.

**Errors:** `ERR-SELF-CASE (u112)`

---

#### `join-case`

```clarity
(define-public (join-case (case-id uint)))
```

**Description:** Allows a registered juror to volunteer for an open case. The plaintiff and defendant are excluded from serving as jurors on their own case. A juror may only join each case once. The case must be in `STATUS-OPEN`.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `case-id` | `uint` | The ID of the case to join |

**Returns:** `(ok true)` on success.

**Errors:** `ERR-NOT-REGISTERED (u102)`, `ERR-CASE-NOT-FOUND (u103)`, `ERR-INVALID-STATUS (u104)`, `ERR-ALREADY-ASSIGNED (u105)`, `ERR-SELF-CASE (u112)`

---

#### `start-commit-phase`

```clarity
(define-public (start-commit-phase (case-id uint)))
```

**Description:** Advances a case from `STATUS-OPEN` to `STATUS-COMMIT`. Can only be called by the plaintiff or the contract owner. Requires that at least `MIN-JURORS` (3) jurors have joined the case. Sets the commit deadline to the current block height plus `COMMIT-WINDOW` (144 blocks).

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `case-id` | `uint` | The ID of the case to advance |

**Returns:** `(ok true)` on success.

**Errors:** `ERR-NOT-AUTHORIZED (u100)`, `ERR-CASE-NOT-FOUND (u103)`, `ERR-INVALID-STATUS (u104)`, `ERR-MIN-JURORS-NOT-MET (u111)`

---

#### `commit-vote`

```clarity
(define-public (commit-vote (case-id uint) (commit-hash (buff 32))))
```

**Description:** Submits a cryptographic vote commitment during the commit phase. The juror computes `sha256(vote-byte || salt)` off-chain and submits only the resulting hash. The actual vote remains hidden on-chain until the reveal phase. The submission must occur before the commit deadline.

**How to compute the commitment off-chain:**

- Encode the vote as a single byte: `0x01` for guilty, `0x00` for not guilty.
- Choose a cryptographically random 32-byte salt.
- Compute `sha256(vote-byte || salt)` using any standard SHA-256 implementation.
- Submit the resulting 32-byte hash via this function.
- Retain the vote and salt locally for use in `reveal-vote`.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `case-id` | `uint` | The ID of the case |
| `commit-hash` | `(buff 32)` | SHA-256 hash of the encoded vote concatenated with the salt |

**Returns:** `(ok true)` on success.

**Errors:** `ERR-CASE-NOT-FOUND (u103)`, `ERR-INVALID-STATUS (u104)`, `ERR-NOT-ASSIGNED (u106)`, `ERR-ALREADY-COMMITTED (u107)`, `ERR-DEADLINE-PASSED (u113)`

---

#### `start-reveal-phase`

```clarity
(define-public (start-reveal-phase (case-id uint)))
```

**Description:** Advances a case from `STATUS-COMMIT` to `STATUS-REVEAL`. Can only be called by the plaintiff or the contract owner. Requires that at least `MIN-JURORS` (3) commitments have been submitted. Sets the reveal deadline to the current block height plus `REVEAL-WINDOW` (144 blocks).

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `case-id` | `uint` | The ID of the case to advance |

**Returns:** `(ok true)` on success.

**Errors:** `ERR-NOT-AUTHORIZED (u100)`, `ERR-CASE-NOT-FOUND (u103)`, `ERR-INVALID-STATUS (u104)`, `ERR-MIN-JURORS-NOT-MET (u111)`

---

#### `reveal-vote`

```clarity
(define-public (reveal-vote (case-id uint) (vote bool) (salt (buff 32))))
```

**Description:** Reveals a juror's plaintext vote during the reveal phase. The contract recomputes `sha256(vote-byte || salt)` using the provided values and asserts that the result matches the commitment stored during the commit phase. If the hashes do not match, the transaction is rejected. This cryptographically proves that the vote was not changed between the commit and reveal phases. The revelation must occur before the reveal deadline.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `case-id` | `uint` | The ID of the case |
| `vote` | `bool` | `true` for guilty, `false` for not guilty |
| `salt` | `(buff 32)` | The same 32-byte salt used when computing the commitment |

**Returns:** `(ok true)` on success.

**Errors:** `ERR-CASE-NOT-FOUND (u103)`, `ERR-INVALID-STATUS (u104)`, `ERR-NOT-ASSIGNED (u106)`, `ERR-NOT-COMMITTED (u108)`, `ERR-ALREADY-REVEALED (u109)`, `ERR-HASH-MISMATCH (u110)`, `ERR-DEADLINE-PASSED (u113)`

---

#### `finalize-verdict`

```clarity
(define-public (finalize-verdict (case-id uint) (juror-list (list 20 principal))))
```

**Description:** Tallies all revealed votes, writes an immutable verdict record to the `verdicts` map, closes the case, and updates the reputation of each participating juror. The caller supplies the list of juror principals whose votes should be tallied (maximum 20). The verdict is determined by simple majority: if guilty votes exceed not-guilty votes, the verdict is `true` (guilty); otherwise it is `false` (not guilty). The verdict record is stored permanently and cannot be overwritten.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `case-id` | `uint` | The ID of the case to finalize |
| `juror-list` | `(list 20 principal)` | Ordered list of juror principals who participated |

**Returns:** `(ok bool)` where the bool is the final verdict (`true` = guilty, `false` = not guilty).

**Errors:** `ERR-CASE-NOT-FOUND (u103)`, `ERR-INVALID-STATUS (u104)`, `ERR-MIN-JURORS-NOT-MET (u111)`

---

### Read-Only Functions

Read-only functions do not modify state and can be called without a transaction.

---

#### `get-case`

```clarity
(define-read-only (get-case (case-id uint)))
```

Returns the full metadata record for a case, or `none` if the case does not exist. Includes parties, evidence hashes, status, juror and vote counts, creation block, and phase deadlines.

---

#### `get-verdict`

```clarity
(define-read-only (get-verdict (case-id uint)))
```

Returns the immutable verdict record for a finalized case, or `none` if the case has not been finalized. Includes vote counts, the final verdict boolean, the anchored evidence hash, the finalization block height, and the total juror count.

---

#### `get-juror-info`

```clarity
(define-read-only (get-juror-info (juror principal)))
```

Returns the full juror profile for a given principal, or `none` if the principal has never registered. Includes registration status, reputation score, staked amount, total cases served, and total cases where the juror voted with the majority.

---

#### `get-juror-assignment`

```clarity
(define-read-only (get-juror-assignment (case-id uint) (juror principal)))
```

Returns the assignment state of a specific juror on a specific case, or `none` if the juror is not assigned. Includes flags for whether the juror is assigned, has committed, and has revealed.

---

#### `get-vote-commit`

```clarity
(define-read-only (get-vote-commit (case-id uint) (juror principal)))
```

Returns the stored commitment hash for a juror on a case, or `none` if no commitment has been submitted. The hash is visible on-chain during and after the commit phase but reveals nothing about the underlying vote until the juror calls `reveal-vote`.

---

#### `get-vote-reveal`

```clarity
(define-read-only (get-vote-reveal (case-id uint) (juror principal)))
```

Returns the revealed vote and salt for a juror on a case, or `none` if the juror has not yet revealed. The vote (`bool`) and salt (`(buff 32)`) are visible on-chain after the reveal phase.

---

#### `is-registered-juror`

```clarity
(define-read-only (is-registered-juror (juror principal)))
```

Returns `true` if the given principal is currently a registered and active juror, `false` otherwise.

---

#### `get-protocol-stats`

```clarity
(define-read-only (get-protocol-stats))
```

Returns a tuple containing protocol-wide statistics:

```clarity
{
  total-cases:    uint,   ;; all cases ever filed
  total-jurors:   uint,   ;; currently active registered jurors
  total-verdicts: uint    ;; all verdicts ever finalized
}
```

---

#### `verify-evidence-integrity`

```clarity
(define-read-only (verify-evidence-integrity (case-id uint) (expected-hash (buff 32))))
```

Checks whether the evidence hash anchored in a verdict matches a provided expected hash. Returns `(ok true)` if they match, `(ok false)` if they do not, or `(err u103)` if no verdict exists for the given case ID. This function allows anyone to independently verify that the evidence considered during a trial corresponds to a known document without trusting any third party.

---

#### `get-case-status`

```clarity
(define-read-only (get-case-status (case-id uint)))
```

Returns `(some uint)` with the numeric status code for the given case, or `none` if the case does not exist. See the status code table in the Technical Specifications section.

---

## Deployment Guide

### Deploy to Testnet

1. Configure your deployer wallet. Add your mnemonic or private key to `~/.stacks-cli/config.json` or use the Hiro Wallet browser extension.

2. Ensure your testnet wallet has sufficient STX for deployment fees. Testnet STX can be requested from the [Stacks Testnet Faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

3. Deploy using Clarinet:

```bash
clarinet deployments apply --testnet
```

Or generate the deployment plan first to review it:

```bash
clarinet deployments generate --testnet
```

4. Confirm the deployment by checking the transaction on the [Stacks Testnet Explorer](https://explorer.hiro.so/?chain=testnet).

### Deploy to Mainnet

1. Verify the contract thoroughly on testnet before proceeding to mainnet deployment.

2. Ensure the deployer wallet holds sufficient real STX to cover the deployment transaction fee and the initial juror stake if the deployer intends to register as a juror.

3. Deploy using Clarinet:

```bash
clarinet deployments apply --mainnet
```

4. Record the deployed contract address. The contract will be accessible at:

```
<deployer-address>.courtchain
```

5. Confirm the deployment on the [Stacks Mainnet Explorer](https://explorer.hiro.so/).

### Post-Deployment Verification

After deployment, verify the contract is functioning correctly by calling a read-only function:

```bash
# Using the Stacks CLI
stacks-cli call-read-only-fn \
  --contract-address <deployer-address> \
  --contract-name courtchain \
  --function-name get-protocol-stats \
  --network testnet
```

The expected response for a freshly deployed contract is:

```clarity
(ok (tuple (total-cases u0) (total-jurors u0) (total-verdicts u0)))
```

---

## Security Notes

**Commit-Reveal Integrity**
The commit-reveal scheme is the primary fairness mechanism. The security of each individual vote depends entirely on the secrecy of the salt chosen by the juror during the commit phase. Jurors must use a cryptographically random salt of at least 32 bytes and must never reuse salts across cases. If a salt is leaked before the reveal phase, an observer could brute-force the vote by trying both possible vote bytes against the commitment hash.

**On-Chain Salt Exposure**
After a juror calls `reveal-vote`, both the vote and the salt are permanently stored on-chain in the `vote-reveals` map and are publicly readable. This is expected behavior; the salt's secrecy is only required during the commit phase. Jurors should be informed that their votes and salts become fully public after revelation.

**CONTRACT-OWNER Privileges**
The `CONTRACT-OWNER` is set to the `tx-sender` at the time of contract deployment and is fixed for the lifetime of the contract. The owner has the ability to advance cases to the commit phase and reveal phase alongside the plaintiff. Deployments that require full decentralization should review whether owner privileges are acceptable or should be removed.

**Plaintiff Control of Phase Transitions**
The plaintiff can advance a case from open to commit phase and from commit to reveal phase. This gives the plaintiff some degree of timing control. A plaintiff could delay starting the reveal phase if the commit results look unfavorable, though they cannot alter submitted commitments or prevent jurors from revealing after the phase begins.

**Juror Deregistration During Active Cases**
The contract does not prevent a juror from deregistering while assigned to an active case. If a juror deregisters after joining a case but before committing or revealing, they will be unable to participate and the case may stall if it cannot reach the minimum juror threshold. Applications built on this contract should monitor for juror deregistration events and take remedial action.

**Maximum Juror List in `finalize-verdict`**
The `finalize-verdict` function accepts a caller-supplied list of up to 20 juror principals for tallying. If the caller omits a juror from this list, that juror's vote will not be counted in the tally and their reputation will not be updated. The caller is trusted to supply a complete and accurate list. Frontends or orchestration scripts should construct this list by querying all assigned jurors before calling finalize.

**Verdict Immutability**
Once `finalize-verdict` is called, the entry in the `verdicts` map is written and can never be overwritten or deleted by any function in this contract. Clarity's design prevents map entries from being removed without an explicit `map-delete` call; no such call exists in this contract for verdicts. This guarantees permanent on-chain provenance.

**No Slashing Mechanism**
The current version does not slash the juror's stake for misbehavior such as failing to reveal a committed vote. The stake is returned in full upon deregistration regardless of participation quality. Future versions may introduce slashing conditions for jurors who commit but do not reveal within the deadline.

**SHA-256 for Evidence Anchoring**
Evidence and description hashes use SHA-256. The contract stores these hashes but has no way to enforce that the off-chain documents they represent actually exist or are accessible. Deployers should establish off-chain conventions for publishing evidence documents to decentralized storage (such as IPFS or Gaia) so that hashes can be independently verified using `verify-evidence-integrity`.

**Block Height Timing**
Deadlines are measured in Stacks block heights. Stacks block times are not perfectly uniform and can vary depending on Bitcoin block times. The configured windows of 144 blocks approximate 24 hours but should not be relied upon for precise real-world timing in time-sensitive applications.
