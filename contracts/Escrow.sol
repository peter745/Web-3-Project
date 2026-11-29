// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// Escrow: a buyer locks ETH in this contract. The money is released to the
// seller after delivery, or sent back to the buyer if an arbiter decides so.
contract Escrow {
    // ---------------------------------------------------------------
    // Data
    // ---------------------------------------------------------------

    // The 4 states a deal can be in. They are numbered 0, 1, 2, 3 in this order.
    enum DealStatus { FUNDED, DISPUTED, COMPLETED, REFUNDED }

    // Everything we store about one deal.
    struct Deal {
        address buyer;
        address seller;
        address arbiter;
        uint256 amount;
        DealStatus status;
        bool paidOut;          // true once the money has been sent out (prevents double payout)
        string disputeReason;  // empty unless a dispute was opened
    }

    // Finds a deal by its ID number. "private" means other contracts cannot read it directly
    // (verifyDeal lets people look at a deal instead). It does NOT mean secret: anyone can
    // still read all blockchain data with the right tools.
    mapping(uint256 => Deal) private deals;

    // How many deals exist so far. Deal IDs start at 1.
    uint256 public dealCount;

    // ---------------------------------------------------------------
    // Events (a public log entry written on every state change)
    // ---------------------------------------------------------------

    event DealCreated(uint256 indexed dealId, address indexed buyer, address indexed seller, address arbiter, uint256 amount);
    event DeliveryConfirmed(uint256 indexed dealId);
    event DisputeOpened(uint256 indexed dealId, address indexed openedBy, string reason);
    event DisputeResolved(uint256 indexed dealId, bool releasedToSeller);
    event RefundClaimed(uint256 indexed dealId, address indexed buyer, uint256 amount);
    event FundsWithdrawn(uint256 indexed dealId, address indexed seller, uint256 amount);

    // ---------------------------------------------------------------
    // Modifiers (checks that run before a function body; "_;" is where the function runs)
    // Always put dealExists first, then the role modifier.
    // ---------------------------------------------------------------

    // Stops the call if the deal ID was never created.
    modifier dealExists(uint256 dealId) {
        require(dealId >= 1 && dealId <= dealCount, "Deal not found");
        _;
    }

    // Only the buyer of this deal may continue.
    modifier onlyBuyer(uint256 dealId) {
        require(msg.sender == deals[dealId].buyer, "Only the buyer can do this");
        _;
    }

    // Only the seller of this deal may continue.
    modifier onlySeller(uint256 dealId) {
        require(msg.sender == deals[dealId].seller, "Only the seller can do this");
        _;
    }

    // Only the arbiter of this deal may continue.
    modifier onlyArbiter(uint256 dealId) {
        require(msg.sender == deals[dealId].arbiter, "Only the arbiter can do this");
        _;
    }

    // ---------------------------------------------------------------
    // Functions
    // ---------------------------------------------------------------

    // 1. createDeal: the caller becomes the buyer and locks the ETH they send.
    // "payable" lets the function receive ETH. The amount sent is in msg.value.
    function createDeal(address seller, address arbiter) external payable returns (uint256) {
        // The deal must hold some money, otherwise it is pointless.
        require(msg.value > 0, "Payment must be more than 0");
        // The zero address is the "nobody" address. Money sent there is lost.
        require(seller != address(0), "Seller cannot be the zero address");
        require(arbiter != address(0), "Arbiter cannot be the zero address");
        // You cannot sell to yourself.
        require(seller != msg.sender, "Seller cannot be the buyer");
        // The arbiter must be a neutral third party.
        require(arbiter != msg.sender, "Arbiter cannot be the buyer");
        require(arbiter != seller, "Arbiter cannot be the seller");

        // Next ID number (the first deal gets ID 1).
        dealCount++;
        uint256 dealId = dealCount;

        // Save the deal. It starts as FUNDED and nothing has been paid out yet.
        deals[dealId] = Deal({
            buyer: msg.sender,
            seller: seller,
            arbiter: arbiter,
            amount: msg.value,
            status: DealStatus.FUNDED,
            paidOut: false,
            disputeReason: ""
        });

        emit DealCreated(dealId, msg.sender, seller, arbiter, msg.value);
        return dealId;
    }

    // 2. confirmDelivery: the buyer says the goods arrived, so the seller may be paid.
    // dealExists runs first, then onlyBuyer, so only this deal's buyer gets in.
    function confirmDelivery(uint256 dealId) external dealExists(dealId) onlyBuyer(dealId) {
        // Delivery can only be confirmed while the deal is still open (FUNDED).
        // This also blocks confirming twice or confirming after a dispute.
        require(deals[dealId].status == DealStatus.FUNDED, "Deal is not funded");

        deals[dealId].status = DealStatus.COMPLETED;

        emit DeliveryConfirmed(dealId);
    }

    // 3. openDispute: the buyer or the seller says something is wrong and gives a reason.
    // We cannot use onlyBuyer or onlySeller here, because either one may call.
    function openDispute(uint256 dealId, string calldata reason) external dealExists(dealId) {
        Deal storage deal = deals[dealId];

        // Only the two people in the deal may open a dispute (not the arbiter, not strangers).
        require(msg.sender == deal.buyer || msg.sender == deal.seller, "Only the buyer or seller can do this");
        // A dispute can only start while the deal is open (FUNDED).
        require(deal.status == DealStatus.FUNDED, "Deal is not funded");
        // A length of 0 means an empty text. We want an actual reason.
        require(bytes(reason).length > 0, "Reason cannot be empty");

        deal.status = DealStatus.DISPUTED;
        deal.disputeReason = reason;

        emit DisputeOpened(dealId, msg.sender, reason);
    }

    // 4. resolveDispute: the arbiter decides who gets the money.
    // true = pay the seller (COMPLETED), false = refund the buyer (REFUNDED).
    // This only sets the status. The money moves later (withdraw or claimRefund).
    function resolveDispute(uint256 dealId, bool releaseToSeller) external dealExists(dealId) onlyArbiter(dealId) {
        // There must be an open dispute to resolve. This also stops resolving twice.
        require(deals[dealId].status == DealStatus.DISPUTED, "Deal is not disputed");

        if (releaseToSeller) {
            deals[dealId].status = DealStatus.COMPLETED;
        } else {
            deals[dealId].status = DealStatus.REFUNDED;
        }

        emit DisputeResolved(dealId, releaseToSeller);
    }

    // 5. claimRefund: the buyer takes the money back after the arbiter chose REFUNDED.
    // The status stays REFUNDED. The paidOut flag makes sure we pay only once.
    function claimRefund(uint256 dealId) external dealExists(dealId) onlyBuyer(dealId) {
        Deal storage deal = deals[dealId];

        // CHECKS: make sure the payout is allowed.
        // Only a REFUNDED deal can be paid back to the buyer.
        require(deal.status == DealStatus.REFUNDED, "Deal is not refunded");
        // The money must not have been sent already (stops a double refund).
        require(!deal.paidOut, "Already paid out");

        // EFFECTS: update our own records BEFORE sending ETH (stops reentrancy).
        deal.paidOut = true;

        // INTERACTIONS: send the ETH last, after everything else is done.
        (bool success, ) = payable(deal.buyer).call{value: deal.amount}("");
        // If the transfer fails, revert so paidOut goes back to false and nothing is lost.
        require(success, "ETH transfer failed");

        emit RefundClaimed(dealId, deal.buyer, deal.amount);
    }

    // 6. withdraw: the seller takes the money after the deal is COMPLETED.
    // The status stays COMPLETED. The paidOut flag makes sure we pay only once.
    function withdraw(uint256 dealId) external dealExists(dealId) onlySeller(dealId) {
        Deal storage deal = deals[dealId];

        // CHECKS: make sure the payout is allowed.
        // Only a COMPLETED deal can be paid to the seller.
        require(deal.status == DealStatus.COMPLETED, "Deal is not completed");
        // The money must not have been sent already (stops a double payout).
        require(!deal.paidOut, "Already paid out");

        // EFFECTS: update our own records BEFORE sending ETH.
        // If the seller's contract tries to call withdraw again while receiving the ETH,
        // paidOut is already true, so the second call fails (this stops reentrancy).
        deal.paidOut = true;

        // INTERACTIONS: send the ETH last, after everything else is done.
        (bool success, ) = payable(deal.seller).call{value: deal.amount}("");
        // If the transfer fails, revert so paidOut goes back to false and nothing is lost.
        require(success, "ETH transfer failed");

        emit FundsWithdrawn(dealId, deal.seller, deal.amount);
    }

    // 7. verifyDeal: anyone can look at a deal. "view" means it only reads and changes nothing,
    // so calling it off-chain (like the blue button in Remix) is free. If another contract
    // calls it inside a transaction, it still costs gas.
    // dealExists makes it revert with "Deal not found" for an unknown ID.
    function verifyDeal(uint256 dealId)
        external
        view
        dealExists(dealId)
        returns (DealStatus status, address buyer, address seller, uint256 amount)
    {
        // "storage" means we point at the saved deal instead of making a copy.
        Deal storage deal = deals[dealId];
        return (deal.status, deal.buyer, deal.seller, deal.amount);
    }

    // ---------------------------------------------------------------
    // receive(): runs when someone sends plain ETH with no function call.
    // We reject it so ETH cannot get stuck in the contract by mistake.
    // ---------------------------------------------------------------
    receive() external payable {
        revert("Use createDeal to send ETH");
    }
}
