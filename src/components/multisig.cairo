#[starknet::component]
pub mod MultisigComponent {
    use starknet::storage::VecTrait;
use starknet::storage::{Map, Vec};
    use core::ecdsa::check_ecdsa_signature;
    use starknet::storage::{
        StoragePathEntry,
        StoragePointerReadAccess,
        StoragePointerWriteAccess,
        MutableVecTrait
    };

    #[event]
    #[derive(Drop, starknet::Event)]
    pub enum Event{
        OwnerAdded: OwnerAdded,
        OwnerRemoved: OwnerRemoved
    }

    #[derive(Drop, starknet::Event)]
    pub struct OwnerAdded{
        pub pub_key: felt252,
    }

    #[derive(Drop, starknet::Event)]
    pub struct OwnerRemoved {
        pub pub_key: felt252,
    }

    #[storage]
    pub struct Storage {
        pub public_keys: Map<felt252, bool>,
        pub pub_keys_vec: Vec<felt252>,
        pub threshold: u32,
    }

    #[generate_trait]
    pub impl InternalImpl<TContractState, +HasComponent<TContractState>> of InternalTrait<TContractState> {
        fn count_valid_signatures(self: @ComponentState<TContractState>, hash: felt252, signature: Span<felt252>) -> u32 {
            assert!(signature.len() % 3 == 0, "signature len must be a multiple of 3");
            let mut valid_count = 0;
            let mut i = 0;

            // Track already verified owners to prevent duplicate signature exploits
            let mut seen: Array<felt252> = ArrayTrait::new();

            while (i + 3 <= signature.len()) {
                let pub_key = *signature[i];
                let sig_r = *signature[i + 1];
                let sig_s = *signature[i + 2];

                // Increment index early to prevent infinite loops on skipped iterations
                i += 3;

                // Verify if the extracted pub_key is a registered owner
                if !self.public_keys.entry(pub_key).read() {
                    continue;
                }

                // Check if this owner has already submitted a signature in this call
                let mut already_seen = false;
                let mut j: u32 = 0;
                while j < seen.len() {
                    if *seen.at(j) == pub_key {
                        already_seen = true;
                        break;
                    }
                    j += 1;
                };

                if already_seen {
                    continue;
                }

                // Validate ECDSA signature and increment counter if valid
                let is_valid = check_ecdsa_signature(hash, pub_key, sig_r, sig_s);
                if is_valid {
                    seen.append(pub_key);
                    valid_count += 1;
                }
            }

            return valid_count;
        }

        fn initialize_owners(ref self: ComponentState<TContractState>, pub_keys: Array<felt252>, threshold: u32) {
            assert!(pub_keys.len() >= threshold && threshold > 0, "Invalid threshold or public keys length");
            for pub_key in pub_keys {
                assert!(pub_key != 0, "Public key cannot be zero");
                assert!(!self.public_keys.entry(pub_key).read(), "this pub key already added");
                self.public_keys.entry(pub_key).write(true);
                self.pub_keys_vec.push(pub_key);
            }
            self.threshold.write(threshold);
        }

        fn replace_owner(ref self: ComponentState<TContractState>, old_key: felt252, new_key: felt252){
            assert!(new_key != 0, "Invalid new key");
            assert!(self.is_owner(old_key), "Invalid key");
            assert!(!self.is_owner(new_key), "Invalid new key");
            let mut found: Option<u64> = Option::None;
            for i in 0..self.pub_keys_vec.len() {
                if self.pub_keys_vec.at(i).read() == old_key {
                    found = Option::Some(i);
                    break;
                }
            }
            let index = found.expect('Owner not found in array');
            let last_index = self.pub_keys_vec.len() - 1;

            if index != last_index {
                let last_owner = self.pub_keys_vec.at(last_index).read();
                self.pub_keys_vec.at(index).write(last_owner);
            }
            let _removed = self.pub_keys_vec.pop().expect('Owner array is empty');
            self.public_keys.entry(old_key).write(false);
            self.public_keys.entry(new_key).write(true);
            self.emit(Event::OwnerRemoved(OwnerRemoved{pub_key: old_key}));
            self.emit(Event::OwnerAdded(OwnerAdded{pub_key: new_key}));
        }

        fn is_owner(self: @ComponentState<TContractState>, pub_key: felt252) -> bool {
            self.public_keys.entry(pub_key).read()
        }

        fn set_threshold(ref self: ComponentState<TContractState>, new_threshold: u32){
            let owners: u32 = self.pub_keys_vec.len().try_into().unwrap();
            assert!(new_threshold > 0, "new threshold can't be zero");
            assert!(new_threshold <= owners, "Invalid threshold");
            self.threshold.write(new_threshold);
        }

        fn get_threshold(self: @ComponentState<TContractState>) -> u32 {
            self.threshold.read()
        }

        fn get_owner_count(self: @ComponentState<TContractState>) -> u32{
            let res: u32 = self.pub_keys_vec.len().try_into().unwrap();
            return res;
        }


    }

}