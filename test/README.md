# Plea test coverage

The suite uses the real `src/Plea.sol`, Foundry cheatcodes declared in `Vm.sol`,
and the local input-bounding helper `Bound.sol`. It needs no external Solidity
dependencies, RPC, environment configuration, or files from `.imd/reads`.
All actor addresses are local test fixtures.

The original `Plea.t.sol` checks metadata, constructor mint events, launch-side
token transfers, basic approvals, errors, and two fuzz properties.
`PleaEdges.t.sol` adds 12 unit tests and eight fuzz properties, with 1,000 cases
per property. Amounts include zero, one base unit, the entire supply, one above
the available balance or allowance, and the maximum `uint256`. Approval tests
distinguish the maximum finite allowance from unlimited approval.

Failed-call checks compare the complete custom-error data and require no logs.
The edge suite also compares all balances and all owner/spender allowance pairs
among its seven tracked addresses before and after each failed call.

## Invariant properties

`PleaInvariant.t.sol` extends the existing three-actor ledger model with nine
randomized actions. Foundry targets only the handler. Each run starts with a
fresh deployment, then checks the invariant after every handler call. Expected
token reverts are checked inside the handler; unexpected outcomes fail the
test. The repository's existing `fail_on_revert = true` setting is retained.

| Discovery pass | Property and source basis | Exercise |
| --- | --- | --- |
| Conservation | The requested constructor-only supply is always `1e27`, equal to the sum of all tracked balances (`Plea.sol:9`, `24`, `62`). | Every randomized action; transfers include full balances and self-transfers. |
| State transitions | Approval replaces just one owner/spender entry; only a successful delegated transfer spends a finite allowance (`Plea.sol:35`, `44`). | Approval, spending, revocation, and failed-transfer actions, checked against independent ghost balances and limits. |
| Round trips | Sending an amount and returning it restores both balances exactly; splitting a transfer preserves its result (`Plea.sol:54`). | A round-trip handler, a split-transfer fuzz property, and pinned one-unit/full-supply examples. Intermediate balances are checked too. |
| Adversarial access | Nobody spends beyond a balance or approval; revocation blocks further spending (`Plea.sol:46`, `59`). | Direct/delegated overdrafts, allowance overspending, revocation followed by attempted spending, and a distinct unauthorized caller. |
| Token semantics | Zero-address restrictions, exact transfer/approval events, self-transfer identity, and unlimited-allowance behavior (`Plea.sol:14`, `35`, `44`, `54`). | Unit and fuzz tests plus successful and failed actions in random sequences. |

The handler never derives its expected ledger from the token's reported
balances. It updates ghosts only after successful calls. Failure checks verify
the ledger immediately, including when a handler makes more than one call.
Successful amounts deliberately include zero, one unit, and the whole available
balance; approvals include zero, one, arbitrary finite values, `max - 1`, and
`max`. There are no discarded inputs or early-return skips in the added tests.
The invariant runs 256 sequences of depth 128 (32,768 handler calls).

## Reproduce

From the repository root, with Foundry and Solidity 0.8.26 available:

```sh
forge build --offline --out test/scratch/out --cache-path test/scratch/cache
forge test --offline --out test/scratch/out --cache-path test/scratch/cache \
  --fuzz-seed 0x6f9948f35d47872d773ccff151c8f169c9b27afa2379349ef7e9a569641b33e2
forge coverage --offline --out test/scratch/coverage-out --cache-path test/scratch/coverage-cache \
  --report summary \
  --fuzz-seed 0x6f9948f35d47872d773ccff151c8f169c9b27afa2379349ef7e9a569641b33e2
```

Build products are directed into disposable scratch space. Normal `forge build`
and `forge test` also work; no configuration changes are required.

Local verification with the seed above passed all 34 tests, including all
32,768 invariant handler calls with zero unexpected reverts and zero discarded
calls. `forge build --offline` passed. `forge coverage` reported 100% for
`src/Plea.sol`: 27/27 lines, 28/28 statements, 7/7 branches, and 5/5 functions.
Coverage measures exercised code, rather than proving the absence of defects.

## Scope and findings

The supplied protected checks were reviewed, including constructor allocation,
fixed supply, exact launch transfers and holder control. The local suite tests
the token; it does not simulate the absent factory, distributor, or Uniswap
contracts from the protected integration harness. No fork block is specified.

None of the production entry points checks remaining gas, forwards gas to an
external call, or catches a failed call. The conditional WalletGas helper
requirement therefore does not apply to this implementation.

No implementation defect was found in the exercised properties. The tests do
not assert any known broken behavior as correct.
