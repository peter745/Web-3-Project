# Decentralized Escrow System

A smart contract that acts as a neutral middleman for a payment in ETH. A buyer locks ETH in the contract when they create a deal. The money stays locked until the buyer confirms delivery, and then the seller can withdraw it. If the buyer or seller disagrees, a neutral arbiter decides whether the money goes to the seller or back to the buyer. All rules are enforced by code, and every step is recorded with an event.

## Roles
- **Buyer:** creates the deal and sends the ETH, confirms delivery, can open a dispute, claims a refund.
- **Seller:** can open a dispute, withdraws the payment once the deal is completed.
- **Arbiter:** a neutral third party chosen by the buyer. Resolves a dispute (pay the seller or refund the buyer).

## Project structure
```
README.md            this file
documentation.md     study notes and test steps
contracts/Escrow.sol the smart contract
```

## More
- [documentation.md]: how the contract works, Solidity concepts, security notes, tests, glossary