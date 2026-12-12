//! Types that Rust declares (`src/inventory_types.rs`) cross to the Swift `Inventory` module, which uses their generated
//! Swift, and back: the generated bindings take and return the Rust types as declared.
use rex_apple_fixture::inventory_types::{Change, Condition, Item, Location, Review, Stock};
use rex_apple_fixture::Inventory;
use std::collections::HashMap;
use std::sync::{Arc, Mutex};

/// The tests share the one `Inventory`, so they run one at a time.
static SERIAL: Mutex<()> = Mutex::new(());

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
    let _serial = SERIAL.lock().unwrap_or_else(|e| e.into_inner());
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
        reviews: vec![],
    };
    assert_eq!(inventory.echo(&full)?, full);
    Ok(())
}

#[test]
fn a_union_inside_a_union_or_a_record_crosses_both_ways() -> rex::Result<()> {
    let _serial = SERIAL.lock().unwrap_or_else(|e| e.into_inner());
    let inventory = Inventory::get();
    let reviews = [Review::Approved, Review::Rejected { reason: "scratched".into(), again: true }, Review::Pending(-4)];
    // Each case of the inner union, inside each kind of outer case, and the record Swift builds from them.
    let _ = inventory.apply(&Change::Cleared)?;
    for review in &reviews {
        let stock = inventory.apply(&Change::Reviewed(review.clone()))?;
        assert_eq!(stock.last_change, Some(Change::Reviewed(review.clone())));
        let rated = Change::Rated { id: 5, review: review.clone() };
        let stock = inventory.apply(&rated)?;
        assert_eq!(stock.last_change, Some(rated));
    }
    let doubled: Vec<Review> = reviews.iter().flat_map(|r| [r.clone(), r.clone()]).collect();
    let stock = inventory.apply(&Change::Reviewed(Review::Approved))?;
    assert_eq!(stock.reviews[..6], doubled[..]);
    assert_eq!(stock.reviews.len(), 7);

    let full = Stock {
        items: vec![],
        by_aisle: HashMap::new(),
        last_change: Some(Change::Rated { id: 1, review: Review::Rejected { reason: "".into(), again: false } }),
        weight_kg: 0.0,
        reviews: reviews.to_vec(),
    };
    assert_eq!(inventory.echo(&full)?, full);
    let _ = inventory.apply(&Change::Cleared)?;
    Ok(())
}
