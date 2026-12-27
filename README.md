Starknet AA Experiment
An experimental Starknet Account Abstraction (AA) wallet written in Cairo. The project explores a modular account architecture with Stark-curve ECDSA multisignature authentication, guardian-based recovery, session keys, token spending policies, SNIP-9 Outside Execution V2, and class upgradeability.
Project status: The current Cairo implementation builds successfully and the local Starknet Foundry suite contains 91 tests. The current componentized and upgradeable implementation has not been deployed to Sepolia. An older version of the wallet was previously deployed to Sepolia and successfully executed an Invoke V3 transaction; that deployment is historical and does not represent the current source code. The project has not undergone an independent security audit. Do not use it to store significant funds or in production.

Features
Account contract and multisignature authentication
The root account contract is AA. It implements the Starknet account entrypoints and related interfaces, including:
- __validate__ and __execute__;
- __validate_deploy__;
- is_valid_signature;
- account and management interfaces;
- SRC-5 interface detection and SNIP-9 Outside Execution V2 support.
The multisignature implementation provides:
- Multiple owner public keys and a configurable threshold.
- Stark-curve ECDSA signature verification.
- Signature calldata in the format [public_key, r, s, ...], with one three-element tuple per signer.
- Duplicate-signer protection: the same owner cannot increase the valid signature count by submitting the same signature more than once in one operation.
- Unknown owners and invalid signatures are not counted.
- A u32 threshold.
The account validation path checks that __validate__ is called by the protocol and validates the required owner signatures. __execute__ also checks the protocol caller and rejects transaction version 0, because legacy INVOKE v0 does not go through account validation.
Guardian recovery and owner management
Guardian Recovery provides an on-chain recovery proposal flow:
- Owners manage the guardian list through wallet-authorized self-calls.
- A registered guardian can initiate a recovery proposal.
- The recovery timelock is 48 hours (172800 seconds).
- Owners can approve a proposal through the wallet's multisig threshold or cancel it through the threshold.
- Once the timelock has elapsed, an active proposal can be executed.
- A recovery can replace an owner and/or change the wallet threshold.
- A threshold-only recovery is represented by old_pub_key = 0 and new_pub_key = 0.
- The wallet supports up to 10 guardians; the wallet itself may also be configured as a guardian.
- Removing the guardian who initiated the active recovery cancels that recovery. Removing a different guardian does not automatically cancel it.
- Owner changes are performed through the recovery flow; there are no unrestricted direct owner-add/remove entrypoints.
- When an owner is replaced, session-key and spending-policy state associated with the replacement key is cleared so that a new owner does not inherit stale configuration under that key.
The recovery proposal, its status, timestamps, initiator, and execution data are stored on-chain. The component emits events for guardian changes and recovery lifecycle operations.
Session keys
A session key is configured with:
- expires_at — expiration timestamp;
- max_calls — maximum number of permitted account transactions;
- calls_used — number of account transactions already used;
- an allowlist of target_contract + selector pairs.
Additional rules:
- A session key cannot be the same key as an owner key.
- Its expiration must be in the future and aligned to a whole-hour boundary.
- The allowed-entrypoint list cannot be empty.
- The AA wallet itself cannot be an allowed target, preventing session keys from directly invoking wallet management entrypoints through the allowlist.
- On successful validation, calls_used is incremented once per account transaction, not once per call in a batch.
- Revoking a session key clears its validity period, call limit, whitelist, and associated spending-policy configuration.
The allowlist checks the target address and selector. It does not interpret arbitrary calldata or prove what a target contract might do internally.
Spending policies
A spending policy is configured for a session_key + token pair and contains:
- max_per_call — maximum amount for an individual supported transfer call;
- max_per_transaction — maximum combined amount transferred for that token within one account transaction;
- max_per_window — maximum amount within the configured time window;
- window_seconds — duration of the window.
The implementation inspects direct calls in the account's call array and supports these token selectors:

Transfers
- transfer
- transfer_from
- transferFrom
Allowance operations
- approve
- increase_allowance
- increaseAllowance
When a policy is configured for the relevant session key and token, allowance operations are blocked. For transfer_from / transferFrom, the from address must be the AA wallet's own address. Multiple transfers of the same token in one account transaction are aggregated for the transaction limit.

The time window is a fixed window, not a rolling window: it resets when window_seconds have elapsed since window_start. A token registry tracks configured policies so they can be enumerated and cleared when required.

Spending policies only inspect supported direct calls in the account's call array. They do not track token movements performed internally by a router, DEX, or another called contract.
SNIP-9 Outside Execution V2
The execute_from_outside_v2 entrypoint supports:
- a specific permitted caller or ANY_CALLER;
- a nonce that cannot be reused;
- execute_after and execute_before time bounds;
- one or more external calls;
- multisignature authorization;
- hashing of calls, the Outside Execution structure, and the Starknet domain, including the chain ID and account address.
The nonce is consumed before external calls are executed. This prevents replay of the same Outside Execution payload with the same nonce, including the same-nonce re-entry scenario covered by tests. This nonce protection is not a universal reentrancy guard for every possible call path.
Upgradeability
The wallet includes an UpgradeableComponent that allows the account class to be replaced without changing the account address.

The upgrade authorization flow is:
1. An owner-authorized account transaction is submitted.
2. __validate__ checks the multisignature threshold.
3. __execute__ performs a self-call to the wallet's upgrade entrypoint.
4. upgrade verifies that get_caller_address() is the wallet's own address and then calls replace_class_syscall.
A direct external call to upgrade is rejected. The upgrade function also rejects a zero class hash.

The test-only AA_V2 contract is a near-identical copy of AA with an additional get_version() entrypoint. It is kept in src/aa_v2.cairo and included only in the test target. It is used to exercise an actual V1-to-V2 class replacement in local tests; it is not the production account implementation.

The local upgrade tests cover:
- rejection of an unauthorized direct upgrade call;
- successful multisig-authorized self-call upgrade;
- activation of the V2 class hash while preserving the wallet address;
- preservation of state across all six components;
- a subsequent owner-signed account transaction executed by V2, including an ERC-20 transfer and balance checks.
Upgrade limitations:
- The target class must be declared before its class hash can be used for an upgrade.
- replace_class_syscall replaces the class code; it does not change the contract address.
- The new class's constructor is not executed during class replacement.
- The new class must preserve a storage layout compatible with the old class. Renaming storage paths, changing stored types, or changing the layout of stored structs/enums can make existing state unreadable or misinterpreted.
- A successful local upgrade test is not proof that every future class version will be storage-compatible.
- The V1-to-V2 upgrade has been exercised locally with Starknet Foundry. A production upgrade of the old Sepolia deployment has not been performed.
Component architecture
The root AA contract composes six components:
Component	Responsibility
UpgradeableComponent	Multisig-authorized class upgrade through a self-call
MultisigComponent	Owner registry, threshold, and signature counting
GuardianRecoveryComponent	Guardian registry and owner/threshold recovery proposals
SpendingPolicyComponent	Per-session-key token spending limits and accounting
SessionKeyComponent	Session-key configuration, allowlist, and usage tracking
OutsideExecutionComponent	Outside Execution nonce tracking and precondition checks
Each component has its own storage substructure and event type, composed into the root account's storage and event enum. Both AA and the test-only AA_V2 use the same component storage types and the same root storage declarations.

The shared Cairo types include:
- Call — internal account call representation;
- OutsideExecution — caller, nonce, time bounds, and calls;
- SessionKey — session-key configuration and usage counter;
- SessionEntrypoint — target contract and permitted selector;
- SpendingPolicy — spending limits and time-window state;
- recovery proposal and status types;
- guardian and recovery event types.
Supported interfaces
The account reports support for SRC-5, SRC-6, and the SNIP-9 Outside Execution V2 interface through supports_interface.
Project structure
The following is the relevant Cairo and tooling layout. Some helper modules may be added as the implementation evolves.
.
├── src/
│   ├── lib.cairo
│   ├── aa_v2.cairo                 # Test-target-only V2 implementation
│   ├── components/
│   │   ├── upgradeable.cairo
│   │   ├── multisig.cairo
│   │   ├── guardian_recovery.cairo
│   │   ├── spending_policy.cairo
│   │   ├── session_key.cairo
│   │   └── outside_execution.cairo
│   ├── constants.cairo
│   ├── interfaces.cairo
│   ├── outside_execution_hash.cairo
│   ├── spending_policy.cairo      # Shared spending helpers, where applicable
│   ├── types.cairo
│   └── mock.cairo
│   └── components.cairo                 # MockERC20 and ReentrancyProbe# MockERC20 and ReentrancyProbe
├── tests/
│   ├── aa_test_signature.cairo
│   ├── aa_test_guardians.cairo
│   ├── aa_test_outside_execution.cairo
│   ├── aa_test_session_keys.cairo
│   └── aa_test_spending_policies.cairo
├── deployment/
│   ├── src/
│   │   ├── deploy-aa.ts
│   │   ├── generate-sepolia-keys.ts
│   │   ├── interact-aa.ts
│   │   ├── interact-aa-sepolia.ts
│   │   ├── multisig-deploy-signer.ts
│   │   └── test-insufficient-multisig.ts
│   ├── package.json
│   ├── package-lock.json
│   ├── .env                       # Local Devnet configuration; do not commit
│   ├── .env.sepolia               # Sepolia configuration; do not commit
│   └── sepolia-owner-keys.json    # Private keys; do not commit
├── Scarb.toml
├── Scarb.lock
└── README.md
MockERC20 is a simplified test ERC-20 with mint, approve, transfer, and transfer_from. It does not have production-grade access control for mint, so it is intended for testing only. ReentrancyProbe attempts to call Outside Execution again and records whether the re-entry attempt was rejected.
Build and test the Cairo project
Requirements
Versions declared in Scarb.toml:
Component	Version
Scarb / Cairo	2.22.0
starknet	2.22.0
openzeppelin_account	3.0.0
Starknet Foundry (snforge_std)	0.65.0
assert_macros	2.20.0
Commands
Run these commands from the project root:
scarb build
scarb test
The test script in Scarb.toml runs snforge test. You can also invoke Foundry directly:
snforge test
The current suite contains 91 Cairo tests. The suite covers account deployment and configuration, signature validation, multisig thresholds and duplicate signers, guardian management and recovery, session-key restrictions and usage, spending policies and supported token selectors, batched calls, Outside Execution V2, nonce replay and time restrictions, failed-call rollback, re-entry attempts, upgrade authorization, V1-to-V2 state preservation, and account execution after upgrade.

Test keys, addresses, and amounts used in Cairo tests are local test data. They are not the private keys used for the historical Sepolia deployment.
Starknet.js TypeScript tooling
The scripts are located in deployment/src. This TypeScript tooling was written with the assistance of AI (ChatGPT), based on the project's requirements. It is separate from the Cairo account contract and was originally organized for Devnet and Sepolia workflows.
File	Purpose	Network / use
deploy-aa.ts	Declare, address calculation, prefunding, and DeployAccount V3; supports preflight, declare-only, and execute modes	Devnet / Sepolia
generate-sepolia-keys.ts	Generates two owner keypairs and saves the key file locally	Local Sepolia preparation
interact-aa.ts	Invoke V3 interaction and balance checks	Devnet only
interact-aa-sepolia.ts	Verifies the deployed AA, estimates fees, sends Invoke V3, and checks the result	Sepolia only
multisig-deploy-signer.ts	Custom Starknet.js Signer for DeployAccount V3 and Invoke V3 multisignature signing	Shared
test-insufficient-multisig.ts	Negative test: one signature must be rejected when the threshold is two	Devnet
MultiSigDeploySigner calculates the transaction hash using Starknet.js, signs it with each owner's private key, and returns the signature array expected by the Cairo contract: [public_key, r, s] for each owner.

The TypeScript scripts have not been fully revalidated against every change in the current componentized contract. Before using them for a fresh deployment, verify the generated Sierra/CASM artifacts, ABI, constructor calldata, class hash, and signature format against the current source.
Install TypeScript dependencies
cd deployment
npm ci
Unless stated otherwise, run the TypeScript commands below from the deployment/ directory.
Environment configuration
The scripts load Devnet configuration from deployment/.env and Sepolia configuration from deployment/.env.sepolia. Files containing real values must remain local and must not be committed to Git.
Devnet — .env example
NETWORK=devnet
RPC_URL=http://127.0.0.1:5050
FEE_TOKEN_ADDRESS=<DEVNET_FEE_TOKEN_ADDRESS>
ACCOUNT_SALT=<ACCOUNT_SALT>
THRESHOLD=2
PREFUND_AMOUNT_BASE_UNITS=<TARGET_AA_BALANCE_IN_BASE_UNITS>
FUNDER_ADDRESS=<FUNDER_ADDRESS>
FUNDER_PRIVATE_KEY=<FUNDER_PRIVATE_KEY>
OWNER_PRIVATE_KEYS=<OWNER_1_PRIVATE_KEY>,<OWNER_2_PRIVATE_KEY>

# Used by the interaction scripts after deployment:
AA_ADDRESS=<DEPLOYED_AA_ADDRESS>
RECIPIENT_ADDRESS=<RECIPIENT_ADDRESS>
TRANSFER_AMOUNT_BASE_UNITS=<TRANSFER_AMOUNT_IN_BASE_UNITS>
The Devnet scripts check that the RPC endpoint is local. In the original configuration, the local Devnet uses the SN_SEPOLIA chain ID; verify the chain ID expected by the script and local node before running it.
Sepolia — .env.sepolia example
NETWORK=sepolia
RPC_URL=https://<SEPOLIA_RPC_ENDPOINT>
FEE_TOKEN_ADDRESS=0x04718f5a0fc34cc1af16a1cdee98ffb20c31f5cd61d6ab07201858f4287c938d
ACCOUNT_SALT=<ACCOUNT_SALT>
THRESHOLD=2
PREFUND_AMOUNT_BASE_UNITS=<TARGET_AA_BALANCE_IN_BASE_UNITS>

# Set these after deployment:
AA_ADDRESS=<DEPLOYED_AA_ADDRESS>
EXPECTED_CLASS_HASH=<EXPECTED_CLASS_HASH>
RECIPIENT_ADDRESS=<RECIPIENT_ADDRESS>
TRANSFER_AMOUNT_BASE_UNITS=<TRANSFER_AMOUNT_IN_BASE_UNITS>
For Sepolia, the original deploy-aa.ts configuration loads the funder account from the local sncast account store, using network alpha-sepolia and account name sepolia_funder. The account must exist, be deployed, and have enough STRK to cover Declare, prefunding, and DeployAccount.

Sepolia owner keys are loaded from deployment/sepolia-owner-keys.json. This file is created by a separate script and contains private keys; never share it or commit it.

PREFUND_AMOUNT_BASE_UNITS is treated as the target total balance of the future AA, not as an unconditional transfer amount on every run. The deployment script transfers only the difference needed to reach the target.
Generate Sepolia owner keys
From the deployment/ directory:
npx tsx src/generate-sepolia-keys.ts
The original script creates two Starknet keypairs with threshold: 2, refuses to overwrite an existing key file, and sets file permissions to 0600. Run it from deployment/ because the output path is relative to the current working directory.
Deployment tooling
The following workflows describe the existing TypeScript scripts. Because the current Cairo implementation has evolved since the historical Sepolia deployment, treat these as tooling instructions rather than confirmation that a current deployment has been completed.

Build the Cairo artifacts before deployment:
# From the project root
scarb build

# Then move into the deployment directory
cd deployment
npm ci
Devnet
1. Fill in deployment/.env.
2. Run the initial preflight:
   npx tsx src/deploy-aa.ts devnet preflight
3. If the class has not been declared yet, run the separate Declare step:
   npx tsx src/deploy-aa.ts devnet declare-only
4. Run preflight again to check the full deployment path after Declare:
   npx tsx src/deploy-aa.ts devnet preflight
5. Execute prefunding if needed and DeployAccount V3:
   npx tsx src/deploy-aa.ts devnet execute
Sepolia
1. Generate the owner keys and prepare the local sncast account named sepolia_funder.
2. Fill in deployment/.env.sepolia.
3. Run the initial preflight:
   npx tsx src/deploy-aa.ts sepolia preflight
4. If the class has not yet been declared, run:
   npx tsx src/deploy-aa.ts sepolia declare-only
   npx tsx src/deploy-aa.ts sepolia preflight
5. Execute the deployment:
   npx tsx src/deploy-aa.ts sepolia execute
The original deploy-aa.ts checks the network, chain ID, future account address, uniqueness of owner keys, class declaration status, fee estimates, and balances. It refuses to deploy if the future account address is already occupied. Reconfirm these checks against the current artifacts before using the script.
Interacting with the account
Devnet
interact-aa.ts is intended for local Devnet. It creates an Invoke V3 transaction using the multisig signer, sends a fee-token transfer, and compares balances before and after:
npx tsx src/interact-aa.ts
It requires NETWORK=devnet, a local RPC_URL, AA_ADDRESS, RECIPIENT_ADDRESS, FEE_TOKEN_ADDRESS, OWNER_PRIVATE_KEYS, and TRANSFER_AMOUNT_BASE_UNITS in .env.
Sepolia
interact-aa-sepolia.ts has two modes. Start with preflight:
npx tsx src/interact-aa-sepolia.ts preflight
After a successful preflight, submit the real transaction:
npx tsx src/interact-aa-sepolia.ts execute
The original script checks the Sepolia chain ID, AA address and class hash, threshold, owner keys, and their correspondence with on-chain storage. It then estimates Invoke V3 with account validation enabled, checks that enough STRK is available, submits the transfer, and waits for successful execution. Finally, it compares the sender and recipient balances.

execute submits a real transaction and spends both the transfer amount and the network fee. Do not run it again if a transaction hash has already been returned but the script fails while waiting for the receipt. Check the status of the already-submitted transaction first.
Insufficient multisig signature check
test-insufficient-multisig.ts deliberately uses only the first owner's key when threshold = 2. It expects the transaction to be rejected and also checks that the recipient's balance and the account nonce remain unchanged:
npx tsx src/test-insufficient-multisig.ts
This script is intended for Devnet and requires NETWORK=devnet, the account address, token address, recipient, transfer amount, and OWNER_PRIVATE_KEYS in .env.
Historical Sepolia deployment
The following public identifiers belong to the older Sepolia test account, deployed before the current componentized and upgradeable implementation was completed. They are retained as deployment history only. Do not assume that this account runs the current source code or that it has been upgraded to the current implementation. A fresh deployment and any production upgrade require a separate, deliberate verification process.
Parameter	Historical value
Network	Starknet Sepolia
Chain ID	0x534e5f5345504f4c4941 (SN_SEPOLIA)
AA address	0x0467fc3e71f788a1f4aa66dc8775ebf940d17751a6ce20a4db0276ba408b6bc0
Class hash	0x785579bac74bda878d0344f1a4ee7a43cf14b5e4568243cc0e9356546dff2fe
Compiled class hash	0x6667a8a521cf9181352baa2d7af17ce02d815206af38baff8f4bc1f0e568b38
Threshold	2 of 2
Funder / first transfer recipient	0x071ac17dec098cd3e19c27a152ca43942b7cd14594b5929bbfad507a71b5669a
Owner 1 public key	0x16a643af95f3b765461b10a356312c31debf290c5febb0e44bfab484e5bca8e
Owner 2 public key	0x798b1544595f0e7a9af11da73eb7de75fc4051308c375a172e93b3fee75a75d
STRK token	0x04718f5a0fc34cc1af16a1cdee98ffb20c31f5cd61d6ab07201858f4287c938d
Historical deployment transactions:
- Declare: 0x40c805c3c277647558c5b1700caa616b5ee925dbc84a4b724770eace4cf89b7
- DeployAccount V3: 0x43519d830d296351bafc3689193c8889d020f45e1cb0483cff7bfbf507ecff5
- Prefund: 0x97a71c70276a5a9088b5375e9fe0065675e8227a18864095857e39292adb1
The first successful Invoke V3 transaction transferred 0.1 STRK to the funder address:

0x5807305495925f794d262f1565a7aa7f688d33a610502177b556849275a7b46

The interaction script confirmed successful execution and an exact 0.1 STRK increase in the recipient's balance. This is evidence for the older deployed version only.
Limitations and security notes
1. No independent security audit has been performed. Passing 91 local tests and completing a successful transaction on an older Sepolia deployment do not prove that the current implementation is free of vulnerabilities.
2. Current deployment status: the current componentized and upgradeable implementation has only been exercised locally with Starknet Foundry. It has not been deployed to Sepolia or independently audited.
3. Spending-policy scope: policies inspect supported direct token calls in the account's call array. They do not track internal token movements performed inside routers, DEXs, or other called contracts.
4. Allowance limitations: a configured policy blocks new approve and increase_allowance / increaseAllowance calls for the relevant session key and token, but it does not automatically revoke an allowance granted earlier.
5. Session allowlist scope: the whitelist checks the target address and selector pair. It does not analyze calldata semantics or the internal behavior of the target contract.
6. transfer_from restriction: when a policy is active, from must be the AA wallet's own address.
7. Fixed spending window: window_seconds describes a fixed window measured from window_start; it is not a rolling-window limit.
8. Outside Execution: nonce protection prevents replay of the same nonce and the tested same-nonce re-entry case. It is not a universal reentrancy guard.
9. Guardian privilege: a guardian can initiate recovery that may replace an owner or change the threshold after the defined approval/timelock process. Guardian addresses and recovery procedures must be protected carefully.
10. Upgrade compatibility: a new class must preserve the existing storage layout. Constructor logic does not run during class replacement. A local upgrade test cannot guarantee compatibility with arbitrary future layouts.
11. Post-quantum signatures are not implemented. Current owner authentication uses Stark-curve ECDSA. Falcon, SLH-DSA, hybrid signatures, or other post-quantum schemes remain research topics and must not be assumed to be supported.
12. Mock contracts are test-only. In particular, MockERC20.mint has no production-grade access control.
13. TypeScript deployment scripts: these scripts were written for earlier project stages and must be revalidated against the current artifacts before a new deployment.
License
No license was specified in the materials provided for this project. Before publishing the repository publicly, add a LICENSE file and choose a license that matches your intentions.