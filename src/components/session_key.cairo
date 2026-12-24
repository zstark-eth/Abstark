#[starknet::component]
pub mod SessionKeyComponent{
    use aa_experiment::types::{SessionKey, SessionEntrypoint};
    use starknet::{get_block_timestamp, get_contract_address, get_caller_address};
    use core::num::traits::Zero;
    use starknet::storage::{
        Map,
        StoragePathEntry,
        StoragePointerReadAccess,
        StoragePointerWriteAccess,
    };
    use aa_experiment::components::multisig::MultisigComponent;
    use aa_experiment::components::spending_policy::SpendingPolicyComponent;
    use MultisigComponent::InternalTrait;
    use SpendingPolicyComponent::SpendingTrait;
    
    #[storage]
    pub struct Storage{
        pub session_keys: Map<felt252, SessionKey>,
        pub session_entrypoints: Map<(felt252, u32), SessionEntrypoint>,
    }
    
    #[event]
    #[derive(Drop, starknet::Event)]
    pub enum Event{}

    #[generate_trait]
    pub impl SessionKeyImpl<TContractState, +HasComponent<TContractState>, +Drop<TContractState>,
        impl Multisig: MultisigComponent::HasComponent<TContractState>,
        impl SpendingPolicy: SpendingPolicyComponent::HasComponent<TContractState>,> of SessionKeyTrait<TContractState> {
        
        fn add_session_key_internal(ref self: ComponentState<TContractState>, key: felt252, expires_at: u64, max_calls: u32, allowed_entrypoints: Array<SessionEntrypoint>,) {
            assert!(get_caller_address() == get_contract_address(), "Only self call allowed");
            assert!(get_block_timestamp() < expires_at, "expires_at must be bigger than actual block timestemp");
            assert!(expires_at % 3600 == 0, "expires_at must be a multiple of 3600");
            assert!(max_calls > 0, "max_calls must be greater than zero");
            assert!(allowed_entrypoints.len() > 0, "allowed_entrypoints must not be empty");
            let multisig = get_dep_component!(@self, Multisig);
            assert!(!multisig.is_owner(key), "owner can't get session keys");
            let new_entrypoints_len = allowed_entrypoints.len();
            let old_entrypoints_len = self.session_keys.entry(key).allowed_entrypoints_len.read();
            let mut i = 0;
    
            if (new_entrypoints_len < old_entrypoints_len) {
                for j in new_entrypoints_len..old_entrypoints_len {
                    let entrypoint_nullifier = SessionEntrypoint {
                        target_contract: Zero::zero(), selector: 0,
                    };
                    self.session_entrypoints.entry((key, j)).write(entrypoint_nullifier);
                }
            }
            for entrypoint in allowed_entrypoints {
                let session_entrypoints = SessionEntrypoint {
                    target_contract: entrypoint.target_contract, selector: entrypoint.selector,
                };
                self.session_entrypoints.entry((key, i)).write(session_entrypoints);
                i += 1;
            }
    
            let session_key = SessionKey {
                expires_at: expires_at,
                max_calls: max_calls,
                calls_used: 0,
                allowed_entrypoints_len: new_entrypoints_len,
            };
            self.session_keys.entry(key).write(session_key);
        }
    
        fn revoke_session_key_internal(ref self: ComponentState<TContractState>, key: felt252) {
            assert!(get_caller_address() == get_contract_address(), "Only self call allowed");
    
            // here we are nullifying spending_policies
            let mut spending_policy = get_dep_component_mut!(ref self, SpendingPolicy);
            spending_policy.clear_spending_policies(key);
            let entrypoint_len = self.session_keys.entry(key).allowed_entrypoints_len.read();
            for i in 0..entrypoint_len {
                let entrypoint_nullifier = SessionEntrypoint {
                    target_contract: Zero::zero(), selector: 0,
                };
                self.session_entrypoints.entry((key, i)).write(entrypoint_nullifier);
            }
            let session_key = SessionKey {
                expires_at: 0, max_calls: 0, calls_used: 0, allowed_entrypoints_len: 0,
            };
            self.session_keys.entry(key).write(session_key);
        }

        fn clear_session_key(ref self: ComponentState<TContractState>, new_pub_key: felt252){
            // nullifying session entrypoints
            let entrypoint_len = self.session_keys.entry(new_pub_key).allowed_entrypoints_len.read();
            for i in 0..entrypoint_len {
                let entrypoint_nullifier = SessionEntrypoint {
                    target_contract: Zero::zero(), selector: 0,
                };
    
                self.session_entrypoints.entry((new_pub_key, i)).write(entrypoint_nullifier);
            }
    
            // nullifying session keys
            let session_key = SessionKey {
                expires_at: 0, max_calls: 0, calls_used: 0, allowed_entrypoints_len: 0,
            };
            self.session_keys.entry(new_pub_key).write(session_key);
        }
    } 
}
