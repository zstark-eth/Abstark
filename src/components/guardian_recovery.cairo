#[starknet::component]
pub mod GuardianRecoveryComponent{
    use crate::components::multisig;
    use starknet::storage::{Map, Vec, MutableVecTrait, StoragePathEntry,
    StoragePointerReadAccess,
    StoragePointerWriteAccess,};
    use starknet::ContractAddress;
    use aa_experiment::types::{RecoveryProposal, RecoveryCancelled, RecoveryStatus, RecoveryExecuted, RecoveryProposed, GuardianAdded, GuardianRemoved};
    use aa_experiment::components::multisig::MultisigComponent;
    use aa_experiment::components::spending_policy::SpendingPolicyComponent;
    use aa_experiment::components::session_key::SessionKeyComponent;
    use MultisigComponent::InternalTrait;
    use SessionKeyComponent::SessionKeyTrait;
    use SpendingPolicyComponent::SpendingTrait;
    use starknet::{get_block_timestamp, get_contract_address, get_caller_address};
    use core::num::traits::Zero;
    use aa_experiment::constants::MAX_GUARDIANS;
    
    #[storage]
    pub struct Storage{
        pub guardians: Map<ContractAddress, bool>,
        pub guardians_arr: Vec<ContractAddress>,
        pub recovery_count: u64,
        pub active_recovery_id: u64,
        pub recovery_proposals: Map<u64, RecoveryProposal>,
    }

    #[event]
    #[derive(Drop, starknet::Event)]
    pub enum Event{
        RecoveryProposed: RecoveryProposed,
        RecoveryExecuted: RecoveryExecuted,
        RecoveryCancelled: RecoveryCancelled,
        GuardianRemoved: GuardianRemoved,
        GuardianAdded: GuardianAdded,
    }
    
    #[generate_trait]
    pub impl GuardianImpl<TContractState, +HasComponent<TContractState>, +Drop<TContractState>,
        impl Multisig: MultisigComponent::HasComponent<TContractState>,
        impl SessionKey: SessionKeyComponent::HasComponent<TContractState>,
        impl SpendingPolicy: SpendingPolicyComponent::HasComponent<TContractState>> of GuardianTrait<TContractState>{
        
        fn add_guardian_internal(ref self: ComponentState<TContractState>, address: ContractAddress) {
            assert!(get_caller_address() == get_contract_address(), "Only self call allowed");
            assert!(address != Zero::zero(), "Invalid address for guardian");
            assert!(!self.guardians.entry(address).read(), "Guardian is already exist");
            assert!(self.guardians_arr.len() < MAX_GUARDIANS, "Guardian limit reached: 10");
            self.guardians.entry(address).write(true);
            self.guardians_arr.push(address);
            self.emit(Event::GuardianAdded(GuardianAdded { guardian: address }));
        }

        fn remove_guardian_internal(ref self: ComponentState<TContractState>, address: ContractAddress) {
            assert!(get_caller_address() == get_contract_address(), "Only self call allowed");
            assert!(self.guardians.entry(address).read(), "Not a guardian");

            let recovery_id = self.active_recovery_id.read();
            if recovery_id != 0 {
                let recovery_proposal = self.recovery_proposals.entry(recovery_id).read();
                if (recovery_proposal.initiated_by == address) {
                    self.cancel_recovery_internal(recovery_id);
                }
            }

            let mut found: Option<u64> = Option::None;
            for i in 0..self.guardians_arr.len() {
                if self.guardians_arr.at(i).read() == address {
                    found = Option::Some(i);
                    break;
                }
            }
            let index = found.expect('Guardian not found in array');
            let last_index = self.guardians_arr.len() - 1;

            if index != last_index {
                let last_guardian = self.guardians_arr.at(last_index).read();
                self.guardians_arr.at(index).write(last_guardian);
            }

            let _removed = self.guardians_arr.pop().expect('Guardian array is empty');
            self.guardians.entry(address).write(false);

            self.emit(Event::GuardianRemoved(GuardianRemoved { guardian: address }));
        }

        fn apply_owner_replacement_internal(ref self: ComponentState<TContractState>, old_pub_key: felt252, new_pub_key: felt252) {
            let mut spending_policy = get_dep_component_mut!(ref self, SpendingPolicy);
            let mut session_key = get_dep_component_mut!(ref self, SessionKey);
            let mut multisig = get_dep_component_mut!(ref self, Multisig);
            spending_policy.clear_spending_policies(new_pub_key);
            session_key.clear_session_key(new_pub_key);
            multisig.replace_owner(old_pub_key, new_pub_key);
        }

        fn initiate_recovery_internal( ref self: ComponentState<TContractState>, old_pub_key: felt252, new_pub_key: felt252, new_threshold: u32) {
            let multisig = get_dep_component!(@self, Multisig);
            let owners_len = multisig.get_owner_count();
            assert!(new_threshold > 0 && new_threshold <= owners_len, "Invalid threshold num");
            assert!(self.guardians.entry(get_caller_address()).read(), "Only guardians call allowed");
            assert!(self.active_recovery_id.read() == 0, "Recovery must not be active");

            let now = get_block_timestamp();
            let new_count = self.recovery_count.read() + 1;

            if (old_pub_key == 0 && new_pub_key == 0) {
                // only threshold
                assert!(new_threshold != multisig.get_threshold(), "New threshold mustn't be equal to old threshold");
                self.recovery_count.write(new_count);
                let new_recovery_propolsal = RecoveryProposal {
                    old_pub_key: 0,
                    new_pub_key: 0,
                    old_threshold: multisig.get_threshold(),
                    new_threshold: new_threshold,
                    initiated_by: get_caller_address(),
                    created_at: now,
                    execute_after: now + 172800,
                    status: RecoveryStatus::Active,
                };
                self.recovery_proposals.entry(new_count).write(new_recovery_propolsal);
            } else {
                // changing pub keys
                assert!(multisig.is_owner(old_pub_key) && new_pub_key != 0, "old_pub_key doesn't exist");
                assert!(!multisig.is_owner(new_pub_key) && old_pub_key != 0, "new_pub_key mustn't exist");
                self.recovery_count.write(new_count);
                let new_recovery_propolsal = RecoveryProposal {
                    old_pub_key: old_pub_key,
                    new_pub_key: new_pub_key,
                    old_threshold: multisig.get_threshold(),
                    new_threshold: new_threshold,
                    initiated_by: get_caller_address(),
                    created_at: now,
                    execute_after: now + 172800,
                    status: RecoveryStatus::Active,
                };
                self.recovery_proposals.entry(new_count).write(new_recovery_propolsal);
            }
            self.active_recovery_id.write(new_count);
            self.emit(Event::RecoveryProposed(RecoveryProposed {
                                proposal_id: new_count,
                                initiated_by: get_caller_address(),
                                old_pub_key: old_pub_key,
                                new_pub_key: new_pub_key,
                                old_threshold: multisig.get_threshold(),
                                new_threshold: new_threshold,
                                created_at: now,
                                execute_after: now + 172800,
                            }));    
        }

        fn apply_recovery_internal(ref self: ComponentState<TContractState>, proposal_id: u64) {
            let recovery_proposal = self.recovery_proposals.entry(proposal_id).read();
            let mut multisig = get_dep_component_mut!(ref self, Multisig);
            if (recovery_proposal.old_pub_key != 0 || recovery_proposal.new_pub_key != 0) {
                assert!(recovery_proposal.old_pub_key != 0 && recovery_proposal.new_pub_key != 0, "Invalid owner keys");
                self.apply_owner_replacement_internal(recovery_proposal.old_pub_key, recovery_proposal.new_pub_key);
            }
            multisig.set_threshold(recovery_proposal.new_threshold);
        }

        fn approve_recovery_internal(ref self: ComponentState<TContractState>, proposal_id: u64) {
            assert!(get_caller_address() == get_contract_address(), "Only self call allowed");
            assert!(proposal_id != 0, "Invalid proposal id");
            assert!(self.active_recovery_id.read() == proposal_id, "Not the active recovery");
            assert!(self.recovery_proposals.entry(proposal_id).status.read() == RecoveryStatus::Active, "recovery status must be active");
            self.apply_recovery_internal(proposal_id);
            let mut recovery_proposal = self.recovery_proposals.entry(proposal_id).read();
            recovery_proposal.status = RecoveryStatus::Executed;
            self.recovery_proposals.entry(proposal_id).write(recovery_proposal);
            self.active_recovery_id.write(0);
            self.emit(Event::RecoveryExecuted(
                            RecoveryExecuted {
                                proposal_id: proposal_id,
                                old_pub_key: recovery_proposal.old_pub_key,
                                new_pub_key: recovery_proposal.new_pub_key,
                                old_threshold: recovery_proposal.old_threshold,
                                new_threshold: recovery_proposal.new_threshold,
                                executed_at: get_block_timestamp(),
                                via_timelock: false,
                            }));
        }

        fn cancel_recovery_internal(ref self: ComponentState<TContractState>, proposal_id: u64) {
            assert!(get_caller_address() == get_contract_address(), "Only self call allowed");
            assert!(proposal_id != 0, "Invalid proposal id");
            assert!(self.active_recovery_id.read() == proposal_id, "Not the active recovery");
            assert!(self.recovery_proposals.entry(proposal_id).status.read() == RecoveryStatus::Active, "recovery status must be active");
            let mut recovery_proposal = self.recovery_proposals.entry(proposal_id).read();
            recovery_proposal.status = RecoveryStatus::Cancelled;
            self.recovery_proposals.entry(proposal_id).write(recovery_proposal);
            self.active_recovery_id.write(0);
            self.emit(Event::RecoveryCancelled(RecoveryCancelled {proposal_id: proposal_id, cancelled_at: get_block_timestamp()}));
        }

        fn execute_recovery_internal(ref self: ComponentState<TContractState>, proposal_id: u64) {
            assert!(proposal_id != 0, "Invalid proposal id");
            assert!(
                proposal_id == self.active_recovery_id.read(),
                "Invalid proposal id"
            );
            let mut recovery_proposal = self.recovery_proposals.entry(proposal_id).read();
            assert!(self.recovery_proposals.entry(proposal_id).status.read() == RecoveryStatus::Active, "recovery status must be active");
            assert!(get_block_timestamp() >= self.recovery_proposals.entry(proposal_id).execute_after.read(), "Invalid time for execute");
            self.apply_recovery_internal(proposal_id);
            recovery_proposal.status = RecoveryStatus::Executed;
            self.recovery_proposals.entry(proposal_id).write(recovery_proposal);
            self.active_recovery_id.write(0);
            self.emit(Event::RecoveryExecuted(
                            RecoveryExecuted {
                                proposal_id: proposal_id,
                                old_pub_key: recovery_proposal.old_pub_key,
                                new_pub_key: recovery_proposal.new_pub_key,
                                old_threshold: recovery_proposal.old_threshold,
                                new_threshold: recovery_proposal.new_threshold,
                                executed_at: get_block_timestamp(),
                                via_timelock: true,
                 }));
        }
    }
    
}