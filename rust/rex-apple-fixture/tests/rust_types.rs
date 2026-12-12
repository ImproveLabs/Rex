//! Types that Rust declares (`src/inventory_types.rs`) cross to the Swift `Inventory` module, which uses their generated
//! Swift, and back: the generated bindings take and return the Rust types as declared.
use rex_apple_fixture::inventory_types::{Change, Condition, Item, Location, Stock};
use rex_apple_fixture::Inventory;
use std::collections::HashMap;
use std::sync::{Arc, Mutex};

fn item(id: i64, aisle: &str) -> Item {
    Item {
        id,
        name: format!("item {id}"),
        quantity: 3,
        condition: Condition::NeedsRepair,
        tags: vec!["fragile".into()],
        location: Some(Location { aisle: aisle.into(), shelf: -1 }),
        photo: vec![0, 255, 7],
    }
}

#[test]
fn rust_declared_types_cross_both_ways() -> rex::Result<()> {
    let inventory = Inventory::get();
    let seen = Arc::new(Mutex::new(Vec::new()));
    let sink = seen.clone();
    let _subscription = inventory.on_changed(move |change| sink.lock().unwrap().push(change.unwrap()))?;

    inventory.apply(&Change::Added(item(1, "A")))?;
    inventory.apply(&Change::Added(item(2, "A")))?;
    let stock = inventory.apply(&Change::Moved { id: 2, to: Location { aisle: "B".into(), shelf: 4 } })?;
    assert_eq!(stock.items.len(), 2);
    assert_eq!(stock.by_aisle, HashMap::from([("A".to_string(), vec![1]), ("B".to_string(), vec![2])]));
    assert_eq!(stock.last_change, Some(Change::Moved { id: 2, to: Location { aisle: "B".into(), shelf: 4 } }));
    assert_eq!(stock.items[0], item(1, "A"));
    assert_eq!(inventory.condition(1)?, Some(Condition::NeedsRepair));
    assert_eq!(inventory.condition(9)?, None);

    let stock = inventory.apply(&Change::Removed { id: 1 })?;
    assert_eq!(stock.items.iter().map(|i| i.id).collect::<Vec<_>>(), [2]);
    let stock = inventory.apply(&Change::Cleared)?;
    assert!(stock.items.is_empty() && stock.by_aisle.is_empty());
    assert_eq!(seen.lock().unwrap().len(), 5);
    assert_eq!(seen.lock().unwrap()[4], Change::Cleared);

    // Every field, through Swift and back.
    let full = Stock {
        items: vec![item(7, "C"), Item { location: None, photo: vec![], ..item(8, "") }],
        by_aisle: HashMap::from([("C".to_string(), vec![7, 8])]),
        last_change: Some(Change::Removed { id: 3 }),
        weight_kg: 12.5,
    };
    assert_eq!(inventory.echo(&full)?, full);
    Ok(())
}
