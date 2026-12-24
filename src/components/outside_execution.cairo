#[starknet::component]
pub mod OutsideExecutionComponent{
    use starknet::storage::{
        Map,
        StoragePathEntry,
        StoragePointerReadAccess,
        StoragePointerWriteAccess,
    };
    use aa_experiment::constants::ANY_CALLER;
    use aa_experiment::types::OutsideExecution;
    use starknet::{get_block_timestamp, get_caller_address, ContractAddress};
    
    #[storage]
    pub struct Storage{
       pub outside_nonces: Map<felt252, bool>,
    }
    
    #[event]
    #[derive(Drop, starknet::Event)]
    pub enum Event{}

    #[generate_trait]
    pub impl OutsideExecutionImpl<TContractState, +HasComponent<TContractState>> of OutsideExecutionTrait<TContractState>{
        fn is_nonce_available_internal(self: @ComponentState<TContractState>, nonce: felt252) -> bool {
            !self.outside_nonces.entry(nonce).read()
        }
    
        fn consume_nonce(ref self: ComponentState<TContractState>, nonce: felt252) {
            assert!(!self.outside_nonces.entry(nonce).read(), "Nonce already used");
            self.outside_nonces.entry(nonce).write(true);
        }
    
        // helper for checking OutsideExecution
        fn assert_outside_execution_preconditions(self: @ComponentState<TContractState>, outside_execution: OutsideExecution) {
            let any_caller: ContractAddress = ANY_CALLER.try_into().unwrap();
            let now = get_block_timestamp();
            assert!(get_caller_address() == outside_execution.caller || outside_execution.caller == any_caller, "Invalid calling");
            assert!(outside_execution.execute_after < now, "not yet valid");
            assert!(now < outside_execution.execute_before, "expired");
            assert!(self.is_nonce_available_internal(outside_execution.nonce), "nonce already used");
        }
    } 
}