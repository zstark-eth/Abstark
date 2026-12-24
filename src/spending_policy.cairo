use super::types::Call;

pub fn extract_spending_amount(call: @Call) -> u256 {
    let selector = *call.selector;

    let amount_index = if selector == selector!("transfer") {
        1
    } else {
        assert!(
            selector == selector!("transfer_from") || selector == selector!("transferFrom"),
            "Unsupported spending selector",
        );
        2
    };

    let calldata = call.calldata;

    assert!(calldata.len() > amount_index + 1, "Spending: calldata too short");

    let amount_low: u128 = (*calldata.at(amount_index))
        .try_into()
        .expect('Spending: invalid amount');

    let amount_high: u128 = (*calldata.at(amount_index + 1))
        .try_into()
        .expect('Spending: invalid amount');

    u256 { low: amount_low, high: amount_high }
}