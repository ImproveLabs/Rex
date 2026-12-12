//! Declarations other crates use: only this crate writes their Kotlin and codec.

/// Where a window sits.
#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct Placement {
    pub x: f64,
    pub y: f64,
    /// What it is attached to.
    pub anchor: Anchor,
}

/// What a placement is attached to.
#[derive(Debug, Clone, PartialEq, rex::Union)]
pub enum Anchor {
    Room,
    Window(i32),
    Hand { left: bool, offset: f64 },
}

#[cfg(test)]
mod tests {
    use crate::types::{Anchor, Placement};

    #[test]
    fn codec_and_text() {
        let placement = Placement { x: 1.0, y: 2.0, anchor: Anchor::Hand { left: true, offset: 0.5 } };
        let mut out = rex::Writer::new();
        rex::Encode::encode(&placement, &mut out);
        assert_eq!(rex::decode_all::<Placement>(out.bytes()).unwrap(), placement);
        assert_eq!(
            rex::wire::Text::of::<Placement>(),
            "Placement{x:f64,y:f64,anchor:Anchor(Room:tag|Window:i32|Hand:Hand{left:bool,offset:f64})}"
        );
    }
}
