use starknet::{ContractAddress, get_block_timestamp, get_caller_address, get_contract_address};
pub mod components;
pub(crate) mod constants;
pub mod interfaces;
pub mod mock;
pub mod outside_execution_hash;
pub mod spending_policy;
pub mod types;
pub use interfaces::{IAccount, IAccountManagement, IDeployable, IOutsideExecutionV2, ISRC5};

pub use types::{
    Call, GuardianAdded, GuardianRemoved, OutsideExecution, RecoveryCancelled, RecoveryExecuted,
    RecoveryProposal, RecoveryProposed, RecoveryStatus, SessionEntrypoint, SessionKey,
    SpendingPolicy,
};

#[starknet::contract(account)]
pub mod AA {
    use core::ecdsa::check_ecdsa_signature;
    use core::num::traits::Zero;
    use starknet::account::Call as StarknetCall;
    use starknet::storage::{StoragePathEntry, StoragePointerReadAccess, StoragePointerWriteAccess, VecTrait,};
    use starknet::{SyscallResultTrait, get_tx_info};
    use super::components::guardian_recovery::GuardianRecoveryComponent;
    use super::components::multisig::MultisigComponent;
    use super::components::spending_policy::SpendingPolicyComponent;
    use super::components::upgradeable::UpgradeableComponent;
    use super::components::session_key::SessionKeyComponent;
    use super::components::outside_execution::OutsideExecutionComponent;
    use MultisigComponent::InternalTrait;
    use SpendingPolicyComponent::SpendingTrait;
    use SessionKeyComponent::SessionKeyTrait;
    use GuardianRecoveryComponent::GuardianTrait;
    use super::constants::{
        DEPLOY_ACCOUNT_V3, QUERY_VERSION_OFFSET, SNIP9_V2_INTERFACE_ID,
        SRC5_INTERFACE_ID, SRC6_INTERFACE_ID,
    };
    use super::{
        Call, ContractAddress, OutsideExecution,  SessionEntrypoint,
        SessionKey, SpendingPolicy, get_block_timestamp, get_caller_address, get_contract_address,
        outside_execution_hash, RecoveryProposal
    };
    
    component!(path: UpgradeableComponent, storage: upgradeable, event: UpgradeableEvent);
    component!(path: MultisigComponent, storage: multisig, event: MultisigEvent);
    component!(path: GuardianRecoveryComponent, storage: guardian_recovery, event: GuardianRecoveryEvent);
    component!(path: SessionKeyComponent, storage: session_key, event: SessionKeyEvent);
    component!(path: SpendingPolicyComponent, storage: spending_policy, event: SpendingPolicyEvent);
    component!(path: OutsideExecutionComponent, storage: outside_execution, event: OutsideExecutionEvent);
    

    #[storage]
    struct Storage {
        #[substorage(v0)]
        upgradeable: UpgradeableComponent::Storage,
        #[substorage(v0)]
        multisig: MultisigComponent::Storage,
        #[substorage(v0)]
        guardian_recovery: GuardianRecoveryComponent::Storage,
        #[substorage(v0)]
        pub spending_policy: SpendingPolicyComponent::Storage,
        #[substorage(v0)]
        pub session_key: SessionKeyComponent::Storage,
        #[substorage(v0)]
        outside_execution: OutsideExecutionComponent::Storage,
    }

    #[event]
    #[derive(Drop, starknet::Event)]
    pub enum Event {
        UpgradeableEvent: UpgradeableComponent::Event,
        #[flat]
        MultisigEvent: MultisigComponent::Event,
        #[flat]
        GuardianRecoveryEvent: GuardianRecoveryComponent::Event,
        #[flat]
        SpendingPolicyEvent: SpendingPolicyComponent::Event,
        #[flat]
        SessionKeyEvent: SessionKeyComponent::Event,
        #[flat]
        OutsideExecutionEvent: OutsideExecutionComponent::Event,
    }

    #[constructor]
    fn constructor(ref self: ContractState, pub_keys: Array<felt252>, threshold: u32) {
        self.multisig.initialize_owners(pub_keys, threshold);
    }

    pub fn is_nonce_available(self: @ContractState, nonce: felt252) -> bool {
        self.outside_execution.is_nonce_available_internal(nonce)
    }

    // hashing fn helpers
    pub fn hash_outside_calls(calls: Span<StarknetCall>) -> felt252 {
        outside_execution_hash::hash_outside_calls(calls)
    }

    pub fn hash_outside_execution_struct(outside_execution: @OutsideExecution) -> felt252 {
        outside_execution_hash::hash_outside_execution_struct(outside_execution)
    }

    pub fn hash_outside_execution_domain(chain_id: felt252) -> felt252 {
        outside_execution_hash::hash_outside_execution_domain(chain_id)
    }

    pub fn hash_outside_execution_message(account_address: ContractAddress, outside_execution: @OutsideExecution, chain_id: felt252,) -> felt252 {
        outside_execution_hash::hash_outside_execution_message(
            account_address, outside_execution, chain_id,
        )
    }

    #[abi(embed_v0)]
    impl Account of super::IAccount<ContractState> {
        fn __validate__(ref self: ContractState, calls: Array<Call>) -> felt252 {
            assert!(starknet::get_caller_address() == Zero::zero(), "Only protocol call allowed");
            let tx_info = starknet::get_tx_info().unbox();
            let tx_hash = tx_info.transaction_hash;
            let signature = tx_info.signature;

            let valid_count = self.multisig.count_valid_signatures(tx_hash, signature);

            // multisig
            if (valid_count >= self.multisig.get_threshold()) {
                return starknet::VALIDATED;
            }

            assert!(calls.len() > 0, "Empty calls array");
            assert!(signature.len() == 3, "Invalid signature length");

            //session_key
            let key_felt = *signature.at(0);
            assert!(!self.multisig.is_owner(key_felt), "owner key can't be used as session key");
            let r = *signature.at(1);
            let s = *signature.at(2);
            let mut session_key: SessionKey = self.session_key.session_keys.entry(key_felt).read();

            assert!(session_key.expires_at > get_block_timestamp(), "Session key expired");
            assert!(session_key.max_calls > session_key.calls_used, "max_calls expired");

            let this_contract = get_contract_address();
            let len = session_key.allowed_entrypoints_len;
            for call in calls.span() {
                let mut is_allowed = false;
                let mut i = 0;
                assert!(*call.to != this_contract, "session keys can't manage itself");

                while (i < len) {
                    if (self.session_key.session_entrypoints.entry((key_felt, i)).selector.read() == *call.selector &&
                    self.session_key.session_entrypoints.entry((key_felt, i)).target_contract.read() == *call.to) {
                        is_allowed = true;
                        break;
                    } else {
                        i += 1;
                    }
                }
                assert!(is_allowed == true, "entrypoint isn't allowed");
            }

            let is_valid_crypto = check_ecdsa_signature(tx_hash, key_felt, r, s);
            assert!(is_valid_crypto, "Invalid session key signature");

            session_key.calls_used += 1;
            self.session_key.session_keys.entry(key_felt).write(session_key);

            return starknet::VALIDATED;
        }

        fn __execute__(ref self: ContractState, calls: Array<Call>) -> Array<Span<felt252>> {
            assert!(starknet::get_caller_address() == Zero::zero(), "Only protocol call allowed");
            let tx_info = starknet::get_tx_info().unbox();
            let version = tx_info.version;
            assert!(version != 0, "Unsupported transaction version");
            let signature = tx_info.signature;
            if (signature.len() == 3) {
                let key_felt = *signature.at(0);
                let is_owner = self.multisig.is_owner(key_felt);
                if (!is_owner) {
                    self.spending_policy.check_and_update_spending(key_felt, calls.span());
                }
            }
            let mut results: Array<Span<felt252>> = ArrayTrait::new();

            for call in calls {
                let res = starknet::syscalls::call_contract_syscall(
                    call.to, call.selector, call.calldata,
                )
                    .unwrap_syscall();
                results.append(res);
            }
            return results;
        }

        fn is_valid_signature(self: @ContractState, hash: felt252, signature: Array<felt252>) -> felt252 {
            let sig_span: Span<felt252> = signature.span();
            let valid_count = self.multisig.count_valid_signatures(hash, sig_span);
            if (valid_count >= self.multisig.get_threshold()) {
                return starknet::VALIDATED;
            }
            0
        }
    }

    #[abi(embed_v0)]
    impl Deployable of super::IDeployable<ContractState> {
        fn __validate_deploy__(
            self: @ContractState,
            class_hash: felt252,
            contract_address_salt: felt252,
            pub_keys: Array<felt252>,
            threshold: u32,
        ) -> felt252 {
            let tx_info = get_tx_info().unbox();
            assert!(get_caller_address() == Zero::zero(), "Only protocol call allowed");
            assert!(
                tx_info.version == DEPLOY_ACCOUNT_V3 || tx_info.version == DEPLOY_ACCOUNT_V3
                    + QUERY_VERSION_OFFSET,
                "DeployAccount: unsupported transaction version"
            );
            let tx_hash = tx_info.transaction_hash;
            let signature = tx_info.signature;
            let valid_count = self.multisig.count_valid_signatures(tx_hash, signature);
            assert!(
                valid_count >= self.multisig.get_threshold(), "DeployAccount: invalid signature"
            );
            return starknet::VALIDATED;
        }
    }

    #[abi(embed_v0)]
    impl AccountManagement of super::IAccountManagement<ContractState> {
        fn add_guardian(ref self: ContractState, address: ContractAddress) {
            self.guardian_recovery.add_guardian_internal(address);
        }

        fn remove_guardian(ref self: ContractState, address: ContractAddress) {
            self.guardian_recovery.remove_guardian_internal(address);
        }

        fn initiate_recovery(
            ref self: ContractState, old_pub_key: felt252, new_pub_key: felt252, new_threshold: u32,
        ) {
            self.guardian_recovery.initiate_recovery_internal(old_pub_key, new_pub_key, new_threshold);
        }

        fn approve_recovery(ref self: ContractState, proposal_id: u64) {
            self.guardian_recovery.approve_recovery_internal(proposal_id);
        }

        fn cancel_recovery(ref self: ContractState, proposal_id: u64) {
            self.guardian_recovery.cancel_recovery_internal(proposal_id);
        }

        fn execute_recovery(ref self: ContractState, proposal_id: u64) {
            self.guardian_recovery.execute_recovery_internal(proposal_id);
        }

        fn get_active_recovery_id(self: @ContractState) -> u64 {
            self.guardian_recovery.active_recovery_id.read()
        }

        fn get_recovery_proposal(self: @ContractState, proposal_id: u64) -> RecoveryProposal {
            assert!(proposal_id != 0, "Invalid proposal id");
            assert!(
                proposal_id <= self.guardian_recovery.recovery_count.read(),
                "proposal id must be less or equal to recovery count"
            );
            self.guardian_recovery.recovery_proposals.entry(proposal_id).read()
        }

        fn get_guardians_arr(self: @ContractState) -> Array<ContractAddress> {
            let mut arr = ArrayTrait::new();
            let len = self.guardian_recovery.guardians_arr.len();
            for i in 0..len {
                arr.append(self.guardian_recovery.guardians_arr.at(i).read());
            }
            return arr;
        }

        fn get_is_guardian(self: @ContractState, address: ContractAddress) -> bool {
            self.guardian_recovery.guardians.entry(address).read()
        }

        fn get_recovery_count(self: @ContractState) -> u64 {
            self.guardian_recovery.recovery_count.read()
        }

        fn add_session_key(
            ref self: ContractState,
            key: felt252,
            expires_at: u64,
            max_calls: u32,
            allowed_entrypoints: Array<SessionEntrypoint>,
        ) {
            assert!(get_caller_address() == get_contract_address(), "Only self call allowed");

            self.session_key.add_session_key_internal(key, expires_at, max_calls, allowed_entrypoints);
        }

        fn revoke_session_key(ref self: ContractState, key: felt252) {
            assert!(get_caller_address() == get_contract_address(), "Only self call allowed");

            self.session_key.revoke_session_key_internal(key);
        }

        fn get_session_key(self: @ContractState, key: felt252) -> SessionKey {
            self.session_key.session_keys.entry(key).read()
        }

        fn get_allowed_entrypoints(self: @ContractState, key: felt252) -> Array<SessionEntrypoint> {
            let mut my_array = ArrayTrait::new();
            let len = self.session_key.session_keys.entry(key).allowed_entrypoints_len.read();
            let mut i = 0;
            while i < len {
                my_array.append(self.session_key.session_entrypoints.entry((key, i)).read());
                i += 1;
            }
            return my_array;
        }

        fn get_threshold(self: @ContractState) -> u32 {
            self.multisig.get_threshold()
        }

        fn get_public_keys(self: @ContractState, key: felt252) -> bool {
            self.multisig.is_owner(key)
        }

        fn get_public_keys_arr(self: @ContractState) -> Array<felt252> {
            let mut result: Array<felt252> = ArrayTrait::new();
            let len = self.multisig.pub_keys_vec.len();

            let mut i: u64 = 0;
            while i < len {
                let val = self.multisig.pub_keys_vec.at(i).read();
                result.append(val);
                i += 1;
            }

            result
        }

        fn set_spending_policy(ref self: ContractState, session_key: felt252, token: ContractAddress, max_per_call: u256,
            max_per_transaction: u256, max_per_window: u256, window_seconds: u64,) {
            assert!(get_caller_address() == get_contract_address(), "Only self call allowed");
            let session_key_info = self.session_key.session_keys.entry(session_key).read();
            assert!(session_key_info.expires_at > get_block_timestamp(), "Session key expired");
            assert!(
                session_key_info.max_calls > session_key_info.calls_used, "Session key already used"
            );
            assert!(token != Zero::zero(), "Invalid token address");
            assert!(window_seconds > 0, "window seconds must be greater zero");
            self.spending_policy.register_policy_token(session_key, token);
            let new_spending_policy = SpendingPolicy {
                is_configured: true,
                max_per_call: max_per_call,
                max_per_transaction: max_per_transaction,
                max_per_window: max_per_window,
                window_seconds: window_seconds,
                window_start: get_block_timestamp(),
                spent_in_window: 0,
            };
            self.spending_policy.spending_policies.entry((session_key, token)).write(new_spending_policy);
        }

        fn get_spending_policy(
            self: @ContractState, session_key: felt252, token: ContractAddress,
        ) -> SpendingPolicy {
            self.spending_policy.spending_policies.entry((session_key, token)).read()
        }

        fn get_policy_tokens(self: @ContractState, session_key: felt252) -> Array<ContractAddress> {
            let registry = self.spending_policy.policy_tokens.entry(session_key);
            let len = registry.tokens.len();

            let mut result: Array<ContractAddress> = ArrayTrait::new();
            let mut i: u64 = 0;

            while i < len {
                result.append(registry.tokens.at(i).read());
                i += 1;
            }

            result
        }

        fn remove_spending_policy(
            ref self: ContractState, session_key: felt252, token: ContractAddress,
        ) {
            assert!(get_caller_address() == get_contract_address(), "Only self call allowed");
            let new_spending_policy = SpendingPolicy {
                is_configured: false,
                max_per_call: 0,
                max_per_transaction: 0,
                max_per_window: 0,
                window_seconds: 0,
                window_start: 0,
                spent_in_window: 0,
            };
            self.spending_policy.spending_policies.entry((session_key, token)).write(new_spending_policy);
            self.spending_policy.unregister_policy_token(session_key, token);
        }
    }

    #[abi(embed_v0)]
    impl SRC5Impl of super::ISRC5<ContractState> {
        fn supports_interface(self: @ContractState, interface_id: felt252) -> bool {
            interface_id == SRC5_INTERFACE_ID
                || interface_id == SRC6_INTERFACE_ID
                || interface_id == SNIP9_V2_INTERFACE_ID
        }
    }

    #[abi(embed_v0)]
    impl OutsideExecutionV2 of super::IOutsideExecutionV2<ContractState> {
        fn is_valid_outside_execution_nonce(self: @ContractState, nonce: felt252) -> bool {
            is_nonce_available(self, nonce)
        }

        fn execute_from_outside_v2(
            ref self: ContractState, outside_execution: OutsideExecution, signature: Span<felt252>,
        ) -> Array<Span<felt252>> {
            let tx_info = get_tx_info().unbox();
            self.outside_execution.assert_outside_execution_preconditions(outside_execution);
            let message_hash = hash_outside_execution_message(
                get_contract_address(), @outside_execution, tx_info.chain_id,
            );
            let valid_count = self.multisig.count_valid_signatures(message_hash, signature);
            assert!(
                valid_count >= self.multisig.get_threshold(), "OutsideExecution: invalid signature"
            );
            self.outside_execution.consume_nonce(outside_execution.nonce);
            let mut arr: Array<Span<felt252>> = ArrayTrait::new();
            for call in outside_execution.calls {
                let res = starknet::syscalls::call_contract_syscall(
                    *call.to, *call.selector, *call.calldata,
                )
                    .unwrap_syscall();
                arr.append(res);
            }
            return arr;
        }
    }

    #[abi(embed_v0)]
    impl UpgradeableImpl = UpgradeableComponent::UpgradeableImpl<ContractState>;
    impl MultisigInternalImpl = MultisigComponent::InternalImpl<ContractState>;
    impl SpendingLibImpl = SpendingPolicyComponent::SpendingImpl<ContractState>;
    impl SessionLibImpl = SessionKeyComponent::SessionKeyImpl<ContractState>;
    impl GuardianLibImpl = GuardianRecoveryComponent::GuardianImpl<ContractState>;
    impl OutsideExecutionLibImpl = OutsideExecutionComponent::OutsideExecutionImpl<ContractState>;
    
}
