# Plea (PLEA)

[Plea](src/Plea.sol) is a fixed-supply ERC-20. Its constructor credits the
deployer with **1,000,000,000 PLEA** and emits one `Transfer` from the zero
address. At 18 decimals the supply is `1000000000000000000000000000` base
units. There is no further minting, burning, transfer tax, owner, pause,
blocklist, upgrade or recovery function.

## Build and test offline

Run from the project root with Foundry and Solidity 0.8.26 already installed.
The project has no external imports. The compiler targets Cancun with 200
optimizer runs, no bytecode hash and no CBOR trailer.

```sh
forge build --offline --sizes
forge test --offline --fuzz-seed 0x6f9948f35d47872d773ccff151c8f169c9b27afa2379349ef7e9a569641b33e2
forge fmt --check
```

The unit and fuzz tests cover deployment, events, launch transfers and
failure cases. The invariant test compares balances and allowances against
a three-holder model throughout randomized sequences. See [REVIEW.md](REVIEW.md)
for the checks run and the limits of the local simulation.

## Interface and assumptions

All amounts in calls and events are integers in base units. One PLEA equals
`10^18` units. Read metadata with `name()`, `symbol()`, `decimals()` and
`totalSupply()`. Read the ledger with `balanceOf(account)` and
`allowance(owner, spender)`.

| Call | Effect |
| --- | --- |
| `transfer(to, value)` | Moves the exact amount from the caller and emits `Transfer`. |
| `approve(spender, value)` | Replaces the caller's allowance for that spender and emits `Approval`. Zero revokes it. |
| `transferFrom(from, to, value)` | Checks the caller's allowance from `from`, spends it and emits `Transfer`. Read the remaining allowance on chain. |

These calls return `true` on success. An invalid zero address, insufficient
balance or insufficient allowance reverts with an ERC-20 custom error. A
failed transfer leaves allowances and balances unchanged. Zero amounts and
self-transfers are valid between nonzero addresses. A delegated self-transfer
still consumes finite allowance.

The maximum `uint256` allowance stays in effect until replaced. Prefer an
exact amount. When changing an existing approval, revoke it first, wait
for confirmation and check any spending before granting the new amount.
A spender can still use the old approval while revocation is pending.

## Ethereum launch

The launch operator uses `ProjectFactory.launchCustom` on Ethereum (chain ID
`1`). The deployment input is the creation bytecode of `src/Plea.sol:Plea`,
with **no constructor arguments**, no ETH and no application contracts.
The operator can inspect this input with `forge inspect src/Plea.sol:Plea bytecode`.
The separate manifest step records the custom token and launch terms.
Only the network deployer submits the reviewed launch.

The factory is the immediate deployer and therefore receives the entire
supply. A direct deployment would credit its caller and bypass the launch
distribution. The factory is responsible for these movements in order.

| Destination | Share | PLEA |
| --- | ---: | ---: |
| Launch MerkleDistributor for the swarm | 10% | 100,000,000 |
| Single-sided PLEA/IMD pool budget | 80% | 800,000,000 |
| Requester at `0xd6302976e590b9b947da8774b7f1246164e0ce98` | 10% | 100,000,000 |

The launch pairs PLEA with IMD at `0xd34a99bc0f67ae1bbd63c660e6d0b0dd03e263b7`
(18 decimals). The pool fee is `12500` (1.25%) and tick spacing is `60`.
The pool budget is `poolBps = 8000`. The deployer derives the opening price
from `initialMarketCapWei = "12100000000000000000000"` (12,100 IMD),
the supply and currency ordering. The manifest's
`initialPrice = "79228162514264337593543950336"` is for provenance only.
These parameters are inputs to the launch process. Plea neither prices
trades nor interacts with the pool.

## After launch

The operator should verify the source and deployed bytecode, confirm the
initial mint and reconcile the factory's transfers with the distributor,
pool settlement and requester receipt. The distributor handles claims.
Plea needs no initialization, privileged account or ongoing maintenance.
Holders control their approvals and must check recipient addresses. Sending
tokens to Plea itself strands them because it has no way to send them back.
