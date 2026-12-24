#[starknet::component]
pub mod SpendingPolicyComponent{
    use starknet::ContractAddress;
    use aa_experiment::types::{SpendingPolicy, Call};
    use starknet::{get_block_timestamp, get_contract_address};
    use aa_experiment::spending_policy::extract_spending_amount;
    use starknet::storage::{
        Map, Vec,
        StoragePathEntry,
        StoragePointerReadAccess,
        StoragePointerWriteAccess,
        MutableVecTrait,
        
    };
    
    #[starknet::storage_node]
     pub struct PolicyTokenRegistry {
         pub tokens: Vec<ContractAddress>,
     }
     
    #[storage]
    pub struct Storage{
        pub spending_policies: Map<(felt252, ContractAddress), SpendingPolicy>,
        pub policy_tokens: Map<felt252, PolicyTokenRegistry>,
    }

    #[event]
    #[derive(Drop, starknet::Event)]
    pub enum Event{}

    #[generate_trait]
    pub impl SpendingImpl<TContractState, +HasComponent<TContractState>> of SpendingTrait<TContractState> {
    

        fn check_and_update_spending(ref self: ComponentState<TContractState>, session_key: felt252, calls: Span<Call>) {
            let now = get_block_timestamp();
        
            let mut i: u32 = 0;
        
            while i < calls.len() {
                let call = calls.at(i);
        
                let token = *call.to;
                let selector = *call.selector;
        
                let is_transfer = selector == selector!("transfer") || selector == selector!("transfer_from") || selector == selector!("transferFrom");
        
                let is_approval = selector == selector!("approve") || selector == selector!("increase_allowance") || selector == selector!("increaseAllowance");
        
                if is_approval {
                    let policy = self.spending_policies.entry((session_key, token)).read();
                    
                    assert!(!policy.is_configured, "Spending: allowance operations disabled");
                }
        
                if is_transfer {
                    let mut policy = self.spending_policies.entry((session_key, token)).read();
        
                    if policy.is_configured {
                        let mut already_processed = false;
                        let mut previous_index: u32 = 0;
        
                        while previous_index < i {
                            let previous_call = calls.at(previous_index);
                            let previous_selector = *previous_call.selector;
        
                            let previous_is_transfer = previous_selector == selector!("transfer") ||
                                previous_selector == selector!("transfer_from") || previous_selector == selector!("transferFrom");
        
                            if *previous_call.to == token && previous_is_transfer {
                                already_processed = true;
                                break;
                            }
                            previous_index += 1;
                        }
        
                        if !already_processed {
                            let mut transaction_total: u256 = 0;
                            let mut j: u32 = 0;
        
                            while j < calls.len() {
                                let current_call = calls.at(j);
                                let current_selector = *current_call.selector;
        
                                let current_is_transfer = current_selector == selector!("transfer") ||
                                    current_selector == selector!("transfer_from") || current_selector == selector!("transferFrom");
        
                                if (*current_call.to == token && current_is_transfer) {
                                    if current_selector == selector!("transfer_from") || current_selector == selector!("transferFrom") {
                                    let felt_aa_address: felt252 = get_contract_address().into();
                                    assert!(current_call.calldata.len() >= 4, "Spending: transfer_from calldata too short");
                                        assert!(*current_call.calldata.at(0) == felt_aa_address, "from must be self address in transfer from");
                                    }
                                    let amount = extract_spending_amount(current_call);
                                    assert!(amount <= policy.max_per_call, "Spending: exceeds per-call limit");
                                    assert!(amount <= policy.max_per_transaction - transaction_total, "Spending: exceeds transaction limit");
                                    transaction_total += amount;
                                }
                                j += 1;
                            }
        
                            if now >= policy.window_start && now - policy.window_start >= policy.window_seconds {
                                policy.spent_in_window = 0;
                                policy.window_start = now;
                            }
        
                            assert!(policy.spent_in_window <= policy.max_per_window, "Spending: invalid window state");
        
                            assert!(transaction_total <= policy.max_per_window - policy.spent_in_window, "Spending: exceeds window limit");
        
                            policy.spent_in_window += transaction_total;
        
                            self.spending_policies.entry((session_key, token)).write(policy);
                        }
                    }
                }
        
                i += 1;
            }
        }
    
        // helpers for spending_policies
        fn register_policy_token(ref self: ComponentState<TContractState>, session_key: felt252, token: ContractAddress) {
            let mut registry = self.policy_tokens.entry(session_key);
            let len = registry.tokens.len();
            let mut i: u64 = 0;
    
            while i < len {
                if registry.tokens.at(i).read() == token {
                    return;
                }
                i += 1;
            }
    
            registry.tokens.push(token);
        }
    
        fn unregister_policy_token(ref self: ComponentState<TContractState>, session_key: felt252, token: ContractAddress) {
            let mut registry = self.policy_tokens.entry(session_key);
    
            let len = registry.tokens.len();
            let mut i: u64 = 0;
    
            while i < len {
                if registry.tokens.at(i).read() == token {
                    let last_index = len - 1;
    
                    if i != last_index {
                        let last_token = registry.tokens.at(last_index).read();
                        registry.tokens.at(i).write(last_token);
                    }
    
                    let _removed = registry.tokens.pop();
                    return;
                }
                i += 1;
            }
        }
    
        fn clear_spending_policies(ref self: ComponentState<TContractState>, session_key: felt252) {
            let mut registry = self.policy_tokens.entry(session_key);
    
            while registry.tokens.len() > 0 {
                let last_index = registry.tokens.len() - 1;
                let token = registry.tokens.at(last_index).read();
    
                let empty_policy = SpendingPolicy {
                    is_configured: false,
                    max_per_call: 0,
                    max_per_transaction: 0,
                    max_per_window: 0,
                    window_seconds: 0,
                    window_start: 0,
                    spent_in_window: 0
                };
    
                self.spending_policies.entry((session_key, token)).write(empty_policy);
                let _removed = registry.tokens.pop();
            }
        }

    }
}