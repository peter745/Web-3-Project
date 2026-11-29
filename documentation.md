# documentation.md (study notes)

## 1. Overview

**The problem:** when two strangers trade online, someone has to go first. If the buyer pays first, the seller might never deliver. If the seller delivers first, the buyer might never pay. Normally a trusted middleman (a bank, a platform) holds the money, but you have to trust that middleman.

**The solution:** a smart contract holds the money instead. Its rules are public code that nobody can change. The buyer locks ETH in the contract. The seller is paid only after the buyer confirms delivery. If they disagree, a neutral arbiter (chosen when the deal is created) decides who gets the money. The arbiter can decide, but can never take the money for themselves.

---

## 2. Contract walkthrough

### 1. `createDeal(seller, arbiter)`
- **What it does:** creates a new deal and locks the ETH sent with the call. Returns the new deal ID (1, 2, 3...).
- **Who can call it:** anyone. The caller becomes the buyer.
- **Checks:**
  - `msg.value > 0`: a deal with no money is pointless.
  - seller and arbiter are not the zero address: ETH sent there would be lost forever.
  - seller is not the caller: you cannot sell to yourself.
  - arbiter is not the caller and not the seller: the arbiter must be neutral.
- **Event:** `DealCreated` (ID, buyer, seller, arbiter, amount).

### 2. `confirmDelivery(dealId)`
- **What it does:** marks the deal as COMPLETED, so the seller can withdraw.
- **Who can call it:** only the buyer of that deal.
- **Checks:** the deal exists. Status must be FUNDED, which stops confirming twice or after a dispute.
- **Event:** `DeliveryConfirmed`.

### 3. `openDispute(dealId, reason)`
- **What it does:** freezes the deal as DISPUTED and saves the reason.
- **Who can call it:** the buyer or the seller of that deal.
- **Checks:** the deal exists. The caller is the buyer or seller (not the arbiter, not a stranger). Status must be FUNDED. The reason must not be empty.
- **Event:** `DisputeOpened` (ID, who opened it, reason).

### 4. `resolveDispute(dealId, releaseToSeller)`
- **What it does:** the arbiter's decision. `true` sets COMPLETED (seller gets paid). `false` sets REFUNDED (buyer gets the money back). It does not move any money itself.
- **Who can call it:** only the arbiter of that deal.
- **Checks:** the deal exists. Status must be DISPUTED, so there is something to resolve and it cannot be resolved twice.
- **Event:** `DisputeResolved` (ID, `releasedToSeller`).

### 5. `claimRefund(dealId)`
- **What it does:** sends the locked ETH back to the buyer.
- **Who can call it:** only the buyer of that deal.
- **Checks:** the deal exists. Status must be REFUNDED. `paidOut` must be false (stops a double refund). The ETH transfer must succeed.
- **Event:** `RefundClaimed` (ID, buyer, amount).

### 6. `withdraw(dealId)`
- **What it does:** sends the locked ETH to the seller.
- **Who can call it:** only the seller of that deal.
- **Checks:** the deal exists. Status must be COMPLETED. `paidOut` must be false (stops a double payout). The ETH transfer must succeed.
- **Event:** `FundsWithdrawn` (ID, seller, amount).

### 7. `verifyDeal(dealId)`
- **What it does:** shows a deal's status, buyer, seller and amount. Changes nothing.
- **Who can call it:** anyone.
- **Checks:** the deal exists, otherwise it reverts with "Deal not found".
- **Event:** none (it only reads).

### `receive()`
- Runs when someone sends plain ETH to the contract without calling a function. It always reverts with "Use createDeal to send ETH", so ETH cannot get stuck by mistake.

---

## 3. State machine

```
createDeal -> FUNDED --confirmDelivery--------------> COMPLETED
                 |                                       ^
                 +--openDispute--> DISPUTED --resolveDispute(true)
                                       |
                                       +--resolveDispute(false)--> REFUNDED
```

| From | Action | Who | To |
|---|---|---|---|
| (none) | `createDeal` | buyer | FUNDED |
| FUNDED | `confirmDelivery` | buyer | COMPLETED |
| FUNDED | `openDispute` | buyer or seller | DISPUTED |
| DISPUTED | `resolveDispute(true)` | arbiter | COMPLETED |
| DISPUTED | `resolveDispute(false)` | arbiter | REFUNDED |
| COMPLETED | `withdraw` (pays once) | seller | COMPLETED (no change) |
| REFUNDED | `claimRefund` (pays once) | buyer | REFUNDED (no change) |

COMPLETED and REFUNDED are terminal: no function can move a deal out of them.

---

## 4. Solidity concepts used

| Concept | What it is | Where it is used |
|---|---|---|
| **struct** | A custom type that bundles several fields together. | `Deal` holds buyer, seller, arbiter, amount, status, paidOut, disputeReason. |
| **mapping** | A lookup table from a key to a value. | `deals` maps a deal ID to its `Deal`. Used in every function. |
| **enum** | A named list of fixed choices, stored as numbers 0, 1, 2... | `DealStatus` (FUNDED, DISPUTED, COMPLETED, REFUNDED). Set in `createDeal`, `confirmDelivery`, `openDispute`, `resolveDispute`. |
| **modifier** | A reusable check that runs before a function body. `_;` marks where the body runs. | `dealExists`, `onlyBuyer`, `onlySeller`, `onlyArbiter`. |
| **event** | A log entry saved on the blockchain that apps and people can read. | One per state change: `createDeal`, `confirmDelivery`, `openDispute`, `resolveDispute`, `claimRefund`, `withdraw`. |
| **`payable`** | Allows a function (or address) to receive ETH. | `createDeal`, `receive()`, and `payable(...)` addresses in `claimRefund` and `withdraw`. |
| **`require`** | Checks a condition. If false, cancels the whole call and shows the message. | Every function and modifier. |
| **`msg.sender`** | The address that called the function. | Becomes the buyer in `createDeal`. Checked in all role modifiers and in `openDispute`. |
| **`msg.value`** | The amount of ETH (in wei) sent with the call. | `createDeal` (must be > 0, saved as `amount`). |
| **`receive`** | Special function that runs when plain ETH is sent with no function call. | `receive()` rejects it. |
| **checks-effects-interactions** | Order for functions that send ETH: check first, update records second, send ETH last. | `claimRefund` and `withdraw`. |

---

## 5. Security notes

- **Access control:** every function that changes a deal checks who is calling. `dealExists` always runs first, then the role check (`onlyBuyer`, `onlySeller`, `onlyArbiter`, or the buyer-or-seller check in `openDispute`). The arbiter can only decide, never receive money.
- **Double payout:** the `paidOut` flag is set to true on the first payout, so a second `withdraw` or `claimRefund` reverts. COMPLETED only pays the seller and REFUNDED only pays the buyer, and nothing leaves those states, so one deal can never pay both.
- **Reentrancy:** when ETH is sent to a contract, that contract's code runs and could call back in. Because `paidOut` is set to true before the ETH is sent, a call back fails. If the transfer fails, `require(success, ...)` reverts everything, so the money is not lost.
- **Input validation:** `createDeal` rejects 0 ETH, the zero address, and a buyer/seller/arbiter overlap. `openDispute` rejects an empty reason. Unknown deal IDs are rejected by `dealExists`. Plain ETH transfers are rejected by `receive()`.
- **Known limits (outside the spec):** if the arbiter never responds, the money stays locked in DISPUTED. If the buyer or seller is a contract that refuses ETH, their payout cannot succeed. `private` data is still readable on the blockchain.

---

## 6. Test scenarios (Remix)

### Setup (do this once)
1. Open https://remix.ethereum.org.
2. In the **File explorer**, create a file `Escrow.sol` and paste the whole contract into it.
3. Go to the **Solidity compiler** tab. Pick a compiler version that starts with `0.8.` and is at least `0.8.20`. Click **Compile Escrow.sol**. You should see a green check and no warnings.
4. Go to the **Deploy & run transactions** tab. Set **Environment** to **Remix VM**. You get test accounts with 100 fake ETH each.

### Roles we use
Open the **Account** dropdown. Each account has a copy icon next to it (to copy its address).

| Role | Account |
|---|---|
| Buyer | 1st account |
| Seller | 2nd account |
| Arbiter | 3rd account |
| Stranger | 4th account |

Write down (or copy into a text file) the seller and arbiter addresses. You need them for `createDeal`.

### How to read the results
- Red buttons send ETH (`payable`), orange buttons change data, blue buttons only read.
- Click the small arrow next to a function name to see one box per input.
- Results and errors appear in the **terminal** at the bottom. Click a line to expand it and see the events (under `logs`).
- A failed call shows `revert` and the error message in the terminal. Remix may first show a "Gas estimation failed" popup. That also means it reverted. Click **Cancel**.
- `verifyDeal` shows the status as a number: `0` = FUNDED, `1` = DISPUTED, `2` = COMPLETED, `3` = REFUNDED.
- Balances are shown next to each account in the dropdown. Every transaction also costs a tiny bit of gas, so balances are never exactly round.

### Fresh deploy (before each scenario)
1. Under **Deployed Contracts**, click the trash icon to remove old copies.
2. Select the **1st account** (buyer) and click **Deploy**.
3. Expand the new contract under **Deployed Contracts**.

With a fresh deploy, the first deal always has ID `1`.

---

### Scenario 1: Happy path
1. Fresh deploy.
2. Account: **buyer**. Set **Value** to `1` and the unit to **Ether**.
3. Expand `createDeal`. Paste the seller address into `seller` and the arbiter address into `arbiter`. Click **transact**.
   - Expect: success. The `DealCreated` event in the terminal. The buyer has about 99 ETH.
4. Set **Value** back to `0`.
5. `verifyDeal` with `1`. Expect status `0` (FUNDED).
6. Account: **buyer**. `confirmDelivery` with `1`.
   - Expect: success, `DeliveryConfirmed` event.
7. `verifyDeal` with `1`. Expect status `2` (COMPLETED).
8. Account: **seller**. `withdraw` with `1`.
   - Expect: success, `FundsWithdrawn` event. The seller now has about 101 ETH.

### Scenario 2: Dispute and refund
1. Fresh deploy.
2. Account: **buyer**, **Value** `1` Ether. `createDeal` with seller and arbiter addresses. Set **Value** back to `0`.
3. `verifyDeal` with `1`. Expect status `0` (FUNDED).
4. Account: **buyer** (or seller). `openDispute` with `dealId` = `1`, `reason` = `Item never arrived`.
   - Expect: success, `DisputeOpened` event with the reason.
5. `verifyDeal` with `1`. Expect status `1` (DISPUTED).
6. Account: **arbiter**. `resolveDispute` with `dealId` = `1`, `releaseToSeller` = `false`.
   - Expect: success, `DisputeResolved` event with `releasedToSeller: false`.
7. `verifyDeal` with `1`. Expect status `3` (REFUNDED).
8. Account: **buyer**. `claimRefund` with `1`.
   - Expect: success, `RefundClaimed` event. The buyer is back to about 100 ETH (a bit less because of gas).

### Scenario 3: Unauthorized resolution
1. Fresh deploy.
2. Account: **buyer**, **Value** `1` Ether. `createDeal` with seller and arbiter addresses. Set **Value** back to `0`.
3. Account: **buyer**. `openDispute` with `1` and `Item broken`.
4. Account: **stranger**. `resolveDispute` with `1` and `true`.
   - Expect: **revert** with `Only the arbiter can do this`.
5. (Optional) Try the same with the **buyer** and the **seller**. Same revert.
6. `verifyDeal` with `1`. Status is still `1` (DISPUTED). Nothing changed.

### Scenario 4: Double refund
1. Do all steps of Scenario 2 (the buyer has claimed the refund once).
2. Account: **buyer**. `claimRefund` with `1` again.
   - Expect: **revert** with `Already paid out`. The buyer's balance does not go up.

### Scenario 5: Unknown deal
1. Fresh deploy (no deals exist yet).
2. `verifyDeal` with `99`.
   - Expect: the terminal shows the call failed with `Deal not found`.
3. (Optional) Also try `0`. Same result, because IDs start at 1.

### Scenario 6: Zero payment
1. Fresh deploy.
2. Account: **buyer**. Make sure **Value** is `0`.
3. `createDeal` with seller and arbiter addresses.
   - Expect: **revert** with `Payment must be more than 0`.
4. Look at `dealCount` (blue button). Expect `0`. No deal was created.

### Result
All 6 scenarios were run in Remix and passed.

---

## 7. Glossary

- **Address:** an account ID on Ethereum (`0x...`). It can belong to a person (wallet) or a contract.
- **Arbiter:** the neutral third party who resolves a dispute.
- **Blockchain:** a shared public record that nobody can secretly change.
- **Calldata:** read-only memory for function inputs (used for `reason`).
- **Escrow:** money held by a neutral party until a condition is met.
- **ETH / wei:** Ethereum's currency. 1 ETH = 1,000,000,000,000,000,000 (10^18) wei.
- **Event / log:** a record a contract writes during a transaction, readable from outside.
- **Gas:** the small fee paid in ETH to run a transaction.
- **Reentrancy:** an attack where a contract receiving ETH calls back into the sender before it has finished.
- **Remix VM:** a fake blockchain that runs in the Remix browser tab, with test accounts and fake ETH.
- **Revert:** cancel a call. All changes are undone and any sent ETH goes back.
- **Smart contract:** a program stored on the blockchain whose rules run exactly as written.
- **State / status:** what stage a deal is in (FUNDED, DISPUTED, COMPLETED, REFUNDED).
- **Storage:** data saved permanently in the contract (`Deal storage deal` points at it).
- **Terminal state:** a state a deal can never leave (COMPLETED, REFUNDED).
- **Transaction:** a call that changes data on the blockchain. It costs gas.
- **View function:** a function that only reads data (`verifyDeal`).
- **Zero address:** `0x000...0`, an address nobody controls. ETH sent there is lost.
