use starknet::ClassHash;

#[starknet::interface]
    pub trait IUpgradeable<TContractState>{
        fn upgrade(ref self: TContractState, new_class_hash: ClassHash);
    }

#[starknet::component]
pub mod UpgradeableComponent {
    use starknet::{ClassHash, get_caller_address, get_contract_address, SyscallResultTrait};
  //use starknet::event::EventEmitter;
    use starknet::syscalls::replace_class_syscall;
    use core::num::traits::Zero;

    #[storage]
    pub struct Storage {}

    #[event]
    #[derive(Drop, starknet::Event)]
    pub enum Event{
        Upgraded: Upgraded,
    }

    #[derive(Drop, starknet::Event)]
    pub struct Upgraded{
        pub class_hash: ClassHash,
    }

    #[embeddable_as(UpgradeableImpl)]
    impl Upgradeable<TContractState, +HasComponent<TContractState>> of super::IUpgradeable<ComponentState<TContractState>> {
        fn upgrade(ref self: ComponentState<TContractState>, new_class_hash: ClassHash){
            assert!(get_caller_address() == get_contract_address(), "Only self call allowed");
            assert!(!new_class_hash.is_zero(), "Class hash cannot be zero");
            replace_class_syscall(new_class_hash).unwrap_syscall();
            self.emit(Event::Upgraded(Upgraded {class_hash: new_class_hash}));
        }
    }


}