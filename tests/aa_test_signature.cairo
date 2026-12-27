use snforge_std::cheatcodes::execution_info::contract_address;

#[cfg(test)]
mod tests{
    use aa_experiment::components::session_key;
    use aa_experiment::components::upgradeable::IUpgradeableSafeDispatcherTrait;
    use openzeppelin_account::utils::signature;
    use super::contract_address;
    use openzeppelin_account::account;
    use snforge_std::start_cheat_signature;
    use snforge_std::{start_cheat_transaction_hash, cheat_caller_address, CheatSpan, start_cheat_block_timestamp, start_cheat_chain_id,
    ContractClassTrait, DeclareResultTrait, declare, start_cheat_caller_address, stop_cheat_caller_address};
    use snforge_std::signature::KeyPairTrait;
    use snforge_std::signature::SignerTrait;
    use snforge_std::signature::stark_curve::{StarkCurveKeyPairImpl, StarkCurveSignerImpl};
    use core::num::traits::Zero;
    use core::serde::Serde;
    use starknet::ClassHash;
    use snforge_std::byte_array::try_deserialize_bytearray_error;
    use starknet::SyscallResultTrait;
    use aa_experiment::interfaces::IAccountManagementDispatcher;
    use aa_experiment::interfaces::IAccountManagementDispatcherTrait;
    use aa_experiment::interfaces::IAccountDispatcher;
    use aa_experiment::interfaces::IAccountDispatcherTrait;
    use aa_experiment::interfaces::IAccountSafeDispatcher;
    use aa_experiment::interfaces::IAccountSafeDispatcherTrait;
    use aa_experiment::interfaces::ISRC5Dispatcher;
    use aa_experiment::interfaces::ISRC5DispatcherTrait;
    use aa_experiment::interfaces::IOutsideExecutionV2DispatcherTrait;
    use aa_experiment::interfaces::IOutsideExecutionV2Dispatcher;
    use aa_experiment::OutsideExecution;
    use aa_experiment::aa_v2::{
        IVersionDispatcher,
        IVersionDispatcherTrait,
    };
    //use aa_experiment::components::upgradeable::IUpgradeableDispatcher;
    //use aa_experiment::components::upgradeable::IUpgradeableDispatcherTrait;
    use aa_experiment::components::upgradeable::IUpgradeableSafeDispatcher;
    use starknet::ContractAddress;
    use aa_experiment::SessionEntrypoint;
    use aa_experiment::Call;
    use starknet::account::Call as StarknetCall;
    use aa_experiment::mock::{IMockERC20Dispatcher, IMockERC20DispatcherTrait};
    use aa_experiment::AA::hash_outside_execution_message;
    
    
    fn calculate_outside_execution_hash(address: ContractAddress, chain_id: felt252, outside_execution: OutsideExecution) -> felt252{
       hash_outside_execution_message(address, @outside_execution, chain_id)
    }

    #[test]
    fn test_checking_multisig() {
        let contract = declare("aa_experiment::AA").unwrap().contract_class();
        // put calldata of constructor, first element is len of array [1, 2, 3, 4]
        let constructor_calldata = array![4, 1, 2, 3, 4, 4];

        // deploy AA and get address
        let (contract_address, _) = contract
            .deploy(@constructor_calldata)
            .unwrap();

        // create dispatcher
        let dispatcher = IAccountManagementDispatcher {
            contract_address,
        };

        assert!(dispatcher.get_public_keys(1), "There isn't this key in multisig allow");
        assert!(dispatcher.get_public_keys(2), "There isn't this key in multisig allow");
        assert!(dispatcher.get_public_keys(3), "There isn't this key in multisig allow");
        assert!(dispatcher.get_public_keys(4), "There isn't this key in multisig allow");
        assert!(!dispatcher.get_public_keys(5), "There isn't this key in multisig allow");
        assert!(!dispatcher.get_public_keys(6), "There isn't this key in multisig allow");

        assert!(dispatcher.get_threshold() != 3, "musn't be equal");
        assert!(dispatcher.get_threshold() == 4, "must be 4");
        assert!(dispatcher.get_threshold() != 5, "musn't be equal");
    }

    #[test]
    fn test_checking_multisig_same_keys() {
        let contract = declare("aa_experiment::AA").unwrap().contract_class();

        let constructor_calldata = array![3, 1, 1, 2, 2];

        let deploy_result = contract.deploy(@constructor_calldata);

        assert!(deploy_result.is_err(), "deployment must fail");
    }

    #[test]
    fn test_validate_and_execute_together_with_session_key_and_spending_policy(){
        let contract = declare("aa_experiment::AA").unwrap().contract_class();
        let mock = declare("MockERC20").unwrap().contract_class();

        // put calldata of constructor
        let constructor_calldata = array![3, 1, 2, 3, 2];
    
        // deploy AA and get address
        let (contract_address, _) = contract.deploy(@constructor_calldata).unwrap();
        let (usdc, _) = mock.deploy(@array![]).unwrap();

        // create dispatcher
        let dispatcher = IAccountManagementDispatcher {contract_address,};
        let account = IAccountDispatcher { contract_address:  contract_address};
        let mock_dispatcher_usdc = IMockERC20Dispatcher { contract_address: usdc };
        mock_dispatcher_usdc.mint(contract_address, 100000000_u256);
    
        // creating pair where 1234567 is testing private key, not real
        let key_pair = KeyPairTrait::<felt252, felt252>::from_secret_key(1234567);
    
        //getting its public key, hash and start cheating
        let key_felt = key_pair.public_key;
        let tx_hash = 0x123456;
        let (r, s) = key_pair.sign(tx_hash).unwrap();
        let session_contract_a = SessionEntrypoint{target_contract: usdc, selector: selector!("transfer")};
        let call = Call { to: usdc, selector: selector!("transfer"), calldata: array![0x02034, 3000000, 0].span()};
        let call_1 = Call { to: usdc, selector: selector!("transfer"), calldata: array![0x02034, 3000000, 0].span()};

        let signature = array![key_felt, r, s].span();

        start_cheat_caller_address(contract_address, contract_address);
        dispatcher.add_session_key(key_felt, 36000, 4, array![session_contract_a]);
        dispatcher.set_spending_policy(key_felt, usdc, 10000000, 20000000, 30000000, 20000);
        stop_cheat_caller_address(contract_address);

        start_cheat_transaction_hash(contract_address, tx_hash);
        start_cheat_signature(contract_address, signature);
        start_cheat_caller_address(contract_address, Zero::zero());
        let validate_res = account.__validate__(array![call]);
        assert!(validate_res == starknet::VALIDATED, "not validated");
        assert!(dispatcher.get_session_key(key_felt).calls_used == 1, "calls used must be 1 after validating");
        account.__execute__(array![call_1]);
        assert!(dispatcher.get_session_key(key_felt).calls_used == 1, "calls used must be 1 after execution");

        assert!(mock_dispatcher_usdc.balance_of(0x02034) == 3000000, "Invalid recipient balance");
        assert!(mock_dispatcher_usdc.balance_of(contract_address) == 100000000 - 3000000, "Invalid recipient balance");
        let usdc_policy = dispatcher.get_spending_policy(key_felt, usdc);

        assert!(usdc_policy.spent_in_window == 3000000, "USDC spending not recorded");
    }

    #[feature("safe_dispatcher")]
    #[test]
    fn test_validate_with_rejected_execution(){
    
        let contract = declare("aa_experiment::AA").unwrap().contract_class();
        let mock = declare("MockERC20").unwrap().contract_class();

        // put calldata of constructor
        let constructor_calldata = array![3, 1, 2, 3, 2];
    
        // deploy AA and get address
        let (contract_address, _) = contract.deploy(@constructor_calldata).unwrap();
        let (usdc, _) = mock.deploy(@array![]).unwrap();

        // create dispatcher
        let dispatcher = IAccountManagementDispatcher {contract_address,};
        let account = IAccountDispatcher { contract_address:  contract_address};
        let account_safe = IAccountSafeDispatcher { contract_address:  contract_address};

        let mock_dispatcher_usdc = IMockERC20Dispatcher { contract_address: usdc };
        mock_dispatcher_usdc.mint(contract_address, 1000000_u256);
    
        // creating pair where 1234567 is testing private key, not real
        let key_pair = KeyPairTrait::<felt252, felt252>::from_secret_key(1234567);
    
        //getting its public key, hash and start cheating
        let key_felt = key_pair.public_key;
        let tx_hash = 0x123456;
        let (r, s) = key_pair.sign(tx_hash).unwrap();
        let session_contract_a = SessionEntrypoint{target_contract: usdc, selector: selector!("transfer")};
        let call = Call { to: usdc, selector: selector!("transfer"), calldata: array![0x02034, 3000000, 0].span()};
        let call_1 = Call { to: usdc, selector: selector!("transfer"), calldata: array![0x02034, 3000000, 0].span()};

        let signature = array![key_felt, r, s].span();

        start_cheat_caller_address(contract_address, contract_address);
        dispatcher.add_session_key(key_felt, 36000, 4, array![session_contract_a]);
        dispatcher.set_spending_policy(key_felt, usdc, 4000000, 8000000, 10000000, 20000);
        stop_cheat_caller_address(contract_address);

        start_cheat_transaction_hash(contract_address, tx_hash);
        start_cheat_signature(contract_address, signature);
        start_cheat_caller_address(contract_address, Zero::zero());
        let validate_res = account.__validate__(array![call]);
        assert!(validate_res == starknet::VALIDATED, "not validated");
        assert!(dispatcher.get_session_key(key_felt).calls_used == 1, "calls used must be 1 after validating");
        let execute_res = account_safe.__execute__(array![call_1]);
        
        match execute_res{
            Result::Ok(_) => {
                assert!(false, "Execution should have failed")
            },
            Result::Err(_) => {}
        }
        assert!(dispatcher.get_session_key(key_felt).calls_used == 1, "calls used must be 1 after execution");
        let usdc_policy = dispatcher.get_spending_policy(key_felt, usdc);
        assert!(usdc_policy.spent_in_window == 0, "USDC spending not recorded");
        assert!(mock_dispatcher_usdc.balance_of(contract_address) == 1000000, "balance of aa must be 1 USDC");
        assert!(mock_dispatcher_usdc.balance_of(0x02034) == 0, "balance of 0x02034 must be 0 USDC");
    }

    #[test]
    fn test_checking_src_5(){
        let contract = declare("aa_experiment::AA").unwrap().contract_class();
        let constructor_calldata = array![3, 1, 2, 3, 2];

        let (_contract_address, _) = contract.deploy(@constructor_calldata).unwrap();

        let dispatcher = ISRC5Dispatcher { contract_address: _contract_address};
        assert!(dispatcher.supports_interface(0x3f918d17e5ee77373b56385708f855659a07f75997f365cf87748628532a055), "SRC-5 must be supported");
        assert!(dispatcher.supports_interface(0x2ceccef7f994940b3962a6c67e0ba4fcd37df7d131417c604f91e03caecc1cd), "SRC-6 must be supported");
        assert!(!dispatcher.supports_interface(0x92980948032ab3843874da9483284092804eb498493849389483984bdc345), "Unknown interface must not be supported");
    }

    #[test]
    fn test_checking_multisig_with_is_valid_signature(){
        let key_pair_a =
        KeyPairTrait::<felt252, felt252>::from_secret_key(1234567);

        let key_pair_b =
        KeyPairTrait::<felt252, felt252>::from_secret_key(2987235);

        let key_felt_a = key_pair_a.public_key;
        let key_felt_b = key_pair_b.public_key;
       
        let contract = declare("aa_experiment::AA").unwrap().contract_class();
        // put calldata of constructor
        let constructor_calldata = array![2, key_felt_a, key_felt_b, 2];

        // deploy AA and get address
        let (contract_address, _) = contract.deploy(@constructor_calldata).unwrap();

        let account = IAccountDispatcher { contract_address:  contract_address};

        let tx_hash = 0x123456;
        let (r_a, s_a) = key_pair_a.sign(tx_hash).unwrap();
        let (r_b, s_b) = key_pair_b.sign(tx_hash).unwrap();
        let (r_wrong, s_wrong) = key_pair_b.sign(0x483782).unwrap();

        

        let signature = array![key_felt_a, r_a, s_a, key_felt_b, r_b, s_b];
        let is_valid_sig = account.is_valid_signature(tx_hash, signature);
        assert!(is_valid_sig == starknet::VALIDATED, "signature must be validated");
        let wrong_valid = account.is_valid_signature(tx_hash, array![key_felt_a, r_a, s_a, key_felt_a, r_a, s_a]);
        assert!(wrong_valid != starknet::VALIDATED, "wrong sig musn't be validated");
        let wrong_valid_1 = account.is_valid_signature(tx_hash, array![key_felt_a, r_a, s_a, key_felt_b, r_wrong, s_wrong]);
        assert!(wrong_valid_1 == 0, "wrong sig musn't be validated");
    }

    // test upgradeable
    #[feature("safe_dispatcher")]
    #[test]
    fn test_unauthorized_cannot_upgrade(){
        let key_pair_a = KeyPairTrait::<felt252, felt252>::from_secret_key(1234567);

        let key_pair_b = KeyPairTrait::<felt252, felt252>::from_secret_key(2987235);

        let key_felt_a = key_pair_a.public_key;
        let key_felt_b = key_pair_b.public_key;
       
        let contract = declare("aa_experiment::AA").unwrap().contract_class();
        // put calldata of constructor
        let constructor_calldata = array![2, key_felt_a, key_felt_b, 2];

        // deploy AA and get address
        let (contract_address, _) = contract.deploy(@constructor_calldata).unwrap();

        let dispatcher = IUpgradeableSafeDispatcher { contract_address:  contract_address};
        start_cheat_caller_address(contract_address, 0x1234);
        let res = dispatcher.upgrade(0);
        match res{
            Result::Ok(_) => {
                assert!(false, "must be rejected");
            },
            Result::Err(panic_data) => {
                let error = try_deserialize_bytearray_error(panic_data.span()).expect('Wrong panic format');
                assert!(error == "Only self call allowed", "Unexpected revert reason");
            }
        }
    }

    #[test]
    fn test_authorized_multisig_can_upgrade_to_v2(){
        let key_pair_a = KeyPairTrait::<felt252, felt252>::from_secret_key(1234567);
        let key_pair_b = KeyPairTrait::<felt252, felt252>::from_secret_key(2987235);
        let key_felt_a = key_pair_a.public_key;
        let key_felt_b = key_pair_b.public_key;
       
        let contract = declare("aa_experiment::AA").unwrap().contract_class();
        // put calldata of constructor
        let constructor_calldata = array![2, key_felt_a, key_felt_b, 2];

        // deploy AA and get address
        let (contract_address, _) = contract.deploy(@constructor_calldata).unwrap();
        let v2_class_hash = declare("aa_experiment::aa_v2::AA_V2").unwrap().contract_class().class_hash.clone();
        let mut calldata_val = array![];
        Serde::<ClassHash>::serialize(@v2_class_hash, ref calldata_val);
        
        let call_val = Call {
            to: contract_address,
            selector: selector!("upgrade"),
            calldata: calldata_val.span()
        };
        
        let mut calldata_exe = array![];
        Serde::<ClassHash>::serialize(@v2_class_hash, ref calldata_exe);
        
        let call_exe = Call {
            to: contract_address,
            selector: selector!("upgrade"),
            calldata: calldata_exe.span()
        };
        
        let tx_hash = 0x123456;
        let (r_a, s_a) = key_pair_a.sign(tx_hash).unwrap();
        let (r_b, s_b) = key_pair_b.sign(tx_hash).unwrap();
        
        let signature = array![key_felt_a, r_a, s_a, key_felt_b, r_b, s_b].span();
        
        start_cheat_caller_address(contract_address, 0x1234);
        let account = IAccountDispatcher {
            contract_address: contract_address
        };
        
        start_cheat_transaction_hash(contract_address, tx_hash);
        start_cheat_signature(contract_address, signature);
        
        cheat_caller_address(contract_address, Zero::zero(), CheatSpan::TargetCalls(1));
        
        let validation = account.__validate__(array![call_val]);
        
        assert!(validation == starknet::VALIDATED, "Multisig validation failed");
        
        cheat_caller_address(contract_address, Zero::zero(), CheatSpan::TargetCalls(1));
        
        account.__execute__(array![call_exe]);
        let version_dispatcher = IVersionDispatcher {
            contract_address: contract_address
        };
        
        assert!(version_dispatcher.get_version() == 2, "Upgrade to V2 failed");
        let management = IAccountManagementDispatcher {
            contract_address: contract_address
        };
        
        assert!(management.get_threshold() == 2, "Threshold wasn't preserved");
        assert!(management.get_public_keys(key_felt_a), "Owner A wasn't preserved");
        assert!(management.get_public_keys(key_felt_b), "Owner B wasn't preserved");
        
        let actual_class_hash = starknet::syscalls::get_class_hash_at_syscall(contract_address).unwrap_syscall();
        
        assert!(actual_class_hash == v2_class_hash, "Class hash wasn't replaced");
    }

    #[test]
    fn test_upgrade_preserves_all_wallet_state(){
        let key_pair_a = KeyPairTrait::<felt252, felt252>::from_secret_key(1234567);
        let key_pair_b = KeyPairTrait::<felt252, felt252>::from_secret_key(2987235);
        let key_felt_a = key_pair_a.public_key;
        let key_felt_b = key_pair_b.public_key;
       
        let contract = declare("aa_experiment::AA").unwrap().contract_class();
        // put calldata of constructor
        let constructor_calldata = array![2, key_felt_a, key_felt_b, 2];

        // deploy AA and get address
        let (contract_address, _) = contract.deploy(@constructor_calldata).unwrap();
        let mock = declare("MockERC20").unwrap().contract_class();
        let v2_class_hash = declare("aa_experiment::aa_v2::AA_V2").unwrap().contract_class().class_hash.clone();
        let mut calldata_val = array![];
        Serde::<ClassHash>::serialize(@v2_class_hash, ref calldata_val);
        let (dai, _) = mock.deploy(@array![]).unwrap();
        let dai_dispatcher = IMockERC20Dispatcher { contract_address: dai};
        dai_dispatcher.mint(contract_address, 1000000000_u256);
        
        let call_val = Call {
            to: contract_address,
            selector: selector!("upgrade"),
            calldata: calldata_val.span()
        };
        
        let mut calldata_exe = array![];
        Serde::<ClassHash>::serialize(@v2_class_hash, ref calldata_exe);
        
        let call_exe = Call {
            to: contract_address,
            selector: selector!("upgrade"),
            calldata: calldata_exe.span()
        };
        
        let tx_hash = 0x123456;
        let (r_a, s_a) = key_pair_a.sign(tx_hash).unwrap();
        let (r_b, s_b) = key_pair_b.sign(tx_hash).unwrap();
        
        let signature = array![key_felt_a, r_a, s_a, key_felt_b, r_b, s_b].span();
        
        start_cheat_caller_address(contract_address, contract_address);
        let account = IAccountDispatcher {
            contract_address: contract_address
        };
        let account_managment_dispatcher = IAccountManagementDispatcher { contract_address: contract_address };
        account_managment_dispatcher.add_guardian(0x1111);
        account_managment_dispatcher.add_guardian(0x2222);
        stop_cheat_caller_address(contract_address);

        start_cheat_caller_address(contract_address, 0x1111);
        account_managment_dispatcher.initiate_recovery(key_felt_a, 333, 1);
        
        let session_contract_a = SessionEntrypoint{target_contract: dai, selector: selector!("approve")};
        start_cheat_caller_address(contract_address, contract_address);
        account_managment_dispatcher.add_session_key(0x0001, 7200, 3, array![session_contract_a]);
        account_managment_dispatcher.set_spending_policy(0x0001, dai, 8000000, 10000000, 20000000, 10000);
        
        let outside_execution_dispatcher = IOutsideExecutionV2Dispatcher { contract_address: contract_address };
        let call_a = StarknetCall { to: dai, selector: selector!("approve"), calldata:  array![0x222, 100000000, 0].span()};
        let allowed_caller = 0x007;
        let nonce = 0x020304;
        // deploy AA and get address
        let outside_execution = OutsideExecution { caller: allowed_caller, nonce: nonce, execute_after: 1500, execute_before: 2500, calls: array![call_a].span() };
        start_cheat_caller_address(contract_address, allowed_caller);
        start_cheat_block_timestamp(contract_address, 2000);
        start_cheat_chain_id(contract_address, 'SN_SEPOLIA');
        let message_hash =  calculate_outside_execution_hash(contract_address, 'SN_SEPOLIA', outside_execution);
        let (r_a_1, s_a_1) = key_pair_a.sign(message_hash).unwrap();
        let (r_b_1, s_b_1) = key_pair_b.sign(message_hash).unwrap();
        let signature_1 = array![key_felt_a, r_a_1, s_a_1, key_felt_b, r_b_1, s_b_1].span();
        outside_execution_dispatcher.execute_from_outside_v2(outside_execution, signature_1.span());
        
        start_cheat_transaction_hash(contract_address, tx_hash);
        start_cheat_signature(contract_address, signature);
        
        cheat_caller_address(contract_address, Zero::zero(), CheatSpan::TargetCalls(1));
        
        let validation = account.__validate__(array![call_val]);
        
        assert!(validation == starknet::VALIDATED, "Multisig validation failed");
        
        cheat_caller_address(contract_address, Zero::zero(), CheatSpan::TargetCalls(1));
        
        account.__execute__(array![call_exe]);
        let version_dispatcher = IVersionDispatcher {
            contract_address: contract_address
        };
        
        assert!(version_dispatcher.get_version() == 2, "Upgrade to V2 failed");
        let management = IAccountManagementDispatcher {
            contract_address: contract_address
        };
        
        assert!(management.get_threshold() == 2, "Threshold wasn't preserved");
        assert!(management.get_public_keys(key_felt_a), "Owner A wasn't preserved");
        assert!(management.get_public_keys(key_felt_b), "Owner B wasn't preserved");
        
        let actual_class_hash = starknet::syscalls::get_class_hash_at_syscall(contract_address).unwrap_syscall();
        assert!(actual_class_hash == v2_class_hash, "Class hash wasn't replaced");

        assert!(account_managment_dispatcher.get_public_keys(key_felt_a), "must be the new owner");
        assert!(account_managment_dispatcher.get_public_keys(key_felt_b), "must be owner");
        assert!(account_managment_dispatcher.get_public_keys_arr().len() == 2, "Invalid pub keys arr len");
        
        assert!(account_managment_dispatcher.get_threshold() == 2, "Invalid threshold");
        assert!(account_managment_dispatcher.get_guardians_arr().len() == 2, "Invalid guardians arr len");
        assert!(account_managment_dispatcher.get_is_guardian(0x1111), "Invalid guardian");
        assert!(account_managment_dispatcher.get_is_guardian(0x2222), "Invalid guardian");
        assert!(account_managment_dispatcher.get_recovery_count() == 1, "Invalid recovery count");
        assert!(account_managment_dispatcher.get_active_recovery_id() == 1, "Invalid active recovery id");
        let recovery_check = account_managment_dispatcher.get_recovery_proposal(1);
        assert!(recovery_check.old_pub_key == key_felt_a, "Invalid recovery data");
        assert!(recovery_check.new_pub_key == 333, "Invalid recovery data");
        assert!(recovery_check.old_threshold == 2, "Invalid recovery data");
        assert!(recovery_check.new_threshold == 1, "Invalid recovery data");
        let session_key = account_managment_dispatcher.get_session_key(0x0001);
        assert!(session_key.expires_at == 7200, "Invalid session key data");
        assert!(session_key.max_calls == 3, "Invalid session key data");
        assert!(session_key.calls_used == 0, "Invalid session key data");
        assert!(session_key.allowed_entrypoints_len == 1, "Invalid session key data");
        assert!(account_managment_dispatcher.get_allowed_entrypoints(0x0001).len() == 1, "Allowed entrypoint len must be 1");
        assert!(*account_managment_dispatcher.get_allowed_entrypoints(0x0001).at(0).target_contract == dai, "Invalid entrypoint data");
        assert!(*account_managment_dispatcher.get_allowed_entrypoints(0x0001).at(0).selector == selector!("approve"), "Invalid entrypoint data");
        let spending_policy_check = account_managment_dispatcher.get_spending_policy(0x0001, dai);
        assert!(spending_policy_check.is_configured, "must be configured");
        assert!(spending_policy_check.max_per_call == 8000000, "Invalid spending data");
        assert!(spending_policy_check.max_per_transaction == 10000000, "Invalid spending data");
        assert!(spending_policy_check.max_per_window == 20000000, "Invalid spending data");
        assert!(spending_policy_check.window_seconds == 10000, "Invalid spending data");
        assert!(spending_policy_check.spent_in_window == 0, "Invalid spent amount");
        assert!(account_managment_dispatcher.get_policy_tokens(0x0001).len() == 1, "Allowed entrypoint len must be 1");
        assert!(*account_managment_dispatcher.get_policy_tokens(0x0001).at(0) == dai, "Invalid token in policy");
        assert!(!outside_execution_dispatcher.is_valid_outside_execution_nonce(nonce), "Nonce became available after upgrade");

        let new_account = IAccountDispatcher { contract_address: contract_address };
        let new_call_val = Call { to: dai, selector: selector!("transfer"), calldata: array![0x01ab, 10000000, 0].span() };
        let new_call_exe = Call { to: dai, selector: selector!("transfer"), calldata: array![0x01ab, 10000000, 0].span() };
        let old_balance = dai_dispatcher.balance_of(contract_address);

        let new_tx_hash = 0x143423456;
        let (r_a_2, s_a_2) = key_pair_a.sign(new_tx_hash).unwrap();
        let (r_b_2, s_b_2) = key_pair_b.sign(new_tx_hash).unwrap();
        let signature_2 = array![key_felt_a, r_a_2, s_a_2, key_felt_b, r_b_2, s_b_2].span();
        start_cheat_transaction_hash(contract_address, new_tx_hash);
        start_cheat_signature(contract_address, signature_2);
        stop_cheat_caller_address(contract_address);
        cheat_caller_address(contract_address, Zero::zero(), CheatSpan::TargetCalls(1));
        let new_validation = new_account.__validate__(array![new_call_val]); 
        assert!(new_validation == starknet::VALIDATED, "V2 account validation failed");
        cheat_caller_address(contract_address, Zero::zero(), CheatSpan::TargetCalls(1));
        new_account.__execute__(array![new_call_exe]);
        assert!(dai_dispatcher.balance_of(contract_address) == old_balance - 10000000, "Invalid balance of user");
        assert!(dai_dispatcher.balance_of(0x01ab) == 10000000, "Invalid recipient balance");
    }


    
    


}