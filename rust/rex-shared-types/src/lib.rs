//! Types that this crate owns and another crate's modules use: `rust/rex-android-testkit` takes them in the members,
//! event and closure of the Kotlin `Changes` module and in its own union `Change`, and the Kotlin `Placements` module
//! of another Gradle project takes them too. This crate writes their Kotlin once (`generated/kotlin`, package
//! `rex.extra.shared`); their codecs are the derives'. A using crate depends on this one and writes neither.
pub mod types;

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
