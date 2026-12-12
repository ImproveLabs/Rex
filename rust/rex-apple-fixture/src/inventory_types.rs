//! Types that Rust declares and the Swift `Inventory` module uses. The build script writes their Swift
//! (`rex-apple/Sources/RexAppleFixture/InventoryTypes.swift`) and their codec impls (`inventory_types_rex.rs`) from this
//! file (`rex_codegen::sync_rust_types`), and the generated bindings use these types as they are.
use std::collections::HashMap;

/// A record: scalars, a string, an enum, a list, an optional record and bytes.
#[derive(Debug, Clone, PartialEq)]
pub struct Item {
    pub id: i64,
    pub name: String,
    pub quantity: u32,
    pub condition: Condition,
    pub tags: Vec<String>,
    pub location: Option<Location>,
    pub photo: Vec<u8>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Location {
    pub aisle: String,
    pub shelf: i32,
}

/// An enum: crosses by its Swift case name (`needsRepair`).
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Condition {
    New,
    Used,
    NeedsRepair,
}

/// A union of every kind of variant: one value, one named value, two named values (the record `Moved`), and none.
#[derive(Debug, Clone, PartialEq)]
pub enum Change {
    Added(Item),
    Removed {
        id: i64,
    },
    Moved {
        id: i64,
        to: Location,
    },
    /// A union inside a union.
    Reviewed(Review),
    /// A union inside the record of a case.
    Rated {
        id: i64,
        review: Review,
    },
    Cleared,
}

/// A union that `Change` and `Stock` hold.
#[derive(Debug, Clone, PartialEq)]
pub enum Review {
    Approved,
    Rejected { reason: String, again: bool },
    Pending(i32),
}

/// Nested types: a list of records, a dictionary of lists, an optional union, and unions inside a list.
#[derive(Debug, Clone, PartialEq)]
pub struct Stock {
    pub items: Vec<Item>,
    pub by_aisle: HashMap<String, Vec<i64>>,
    pub last_change: Option<Change>,
    pub weight_kg: f64,
    pub reviews: Vec<Review>,
}
