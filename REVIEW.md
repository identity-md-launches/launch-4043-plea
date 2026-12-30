# Plea implementation review

This self-review covers [Plea.sol](src/Plea.sol) and its offline tests.
I found no unresolved implementation defect. Independent review and the
network's launch checks remain separate release steps.

## Checks and disposition

| Risk | Review result |
| --- | --- |
| Incorrect issuance or later dilution | The constructor credits only `msg.sender` and emits a single mint event. Supply is constant. The compiled ABI has nine ERC-20 functions, with no initializer, mint entry point, fallback or admin calls. |
| Unauthorized debits | Direct transfers debit the caller. Delegated transfers use the exact owner and caller pair. Tests reject allowance reuse, excess spending and attempts by the deployer to spend a holder's tokens. |
| Partial updates or self-transfer inflation | A failed transfer rolls back allowance writes. Both transfer methods debit before crediting, including when the two accounts coincide. A stateful model checks every account and allowance pair after each action. |
| Short delivery or reentrancy | Both transfer methods share the same exact-value ledger operation. No transfer taxes, hooks or external calls occur. The launch test models full-budget allocation, a distributor payout and transfers in both directions with a pool manager address. |
| Allowance replacement | A spender can use an existing grant before its replacement is confirmed. Maximum approvals persist. The README documents revocation and finite approvals for holders. |

## Local validation

- A fresh copy containing only `foundry.toml`, `src/` and `test/` built with
  `forge build --offline` and passed `forge fmt --check`. Creation and runtime
  bytecode matched the working build.
- All 14 tests passed with the verifier seed in the README. The invariant
  suite ran 128 sequences of 64 calls with zero reverts. The second run,
  `forge test --offline --fuzz-seed 0x41b805a091 --fuzz-runs 10000`, passed
  with 10,000 inputs per fuzz test.
- `forge build --sizes` reported 1,574 bytes of creation code and 1,466
  bytes of runtime code for Plea. Both have no library links. Scanning
  instructions while skipping PUSH data found no CALL, STATICCALL, CALLCODE,
  DELEGATECALL or SELFDESTRUCT.
- `slither .` reported zero findings across 102 detectors on Plea. The
  high-only and high/medium checks also passed.

## Launch boundary

The supplied protected suites depend on the network's launch harness,
manifest inputs and Uniswap v4 contracts. I reviewed their requirements
and tested the PLEA transfers locally using stand-in accounts. The actual
factory launch, pool initialization, liquidity settlement and swaps still
require the network's protected run with the final manifest. No fork,
deployment or transaction broadcast was performed.
