//! Buffers under mocks: a mock build links neither Kotlin nor Swift, and allocates, shares, views and frees buffers
//! itself, so a mock hands out and takes `RexBuffer`s as the module would. Runs with `mock` and with `jvm,mock`
//! (the Android backend); without the feature the Apple backend would need RexCoreC.
#![cfg(feature = "mock")]

use rex::rex_buffer::RegionExt;
use rex::RexBuffer;
use rex_android_mocks::{RexBuffers, RexBuffersMock};
use std::sync::Mutex;

rex::rex_buffer::layout! {
    pub struct Frame(FrameView) = 16 {
        seq: u32 = 0,
        value: f64 = 8,
    }

    pub struct Other(OtherView) = 16 {
        seq: u64 = 0,
        value: f64 = 8,
    }
}

/// A mock that owns a frame, hands it out, writes into buffers it is given and keeps the last one it took.
struct Buffers {
    frame: RexBuffer,
    taken: Mutex<Option<RexBuffer>>,
}

impl RexBuffersMock for Buffers {
    fn frame(&self) -> rex::Result<RexBuffer> {
        Ok(self.frame.clone())
    }

    fn touch(&self, buffer: &RexBuffer, offset: i32, value: i32) -> rex::Result<RexBuffer> {
        let view = buffer.view::<Frame>()?;
        view.seq().set(value as u32 + offset as u32);
        Ok(buffer.clone())
    }

    fn take(&self, buffer: &RexBuffer) -> rex::Result<()> {
        *self.taken.lock().unwrap() = Some(buffer.clone());
        Ok(())
    }
}

#[test]
fn a_mock_hands_out_and_takes_buffers() {
    let live = RexBuffer::live_blocks();
    let frame = RexBuffer::allocate(16).unwrap();
    frame.view::<Frame>().unwrap().value().set(2.5);
    let _mock = RexBuffers::mock(Buffers { frame, taken: Mutex::new(None) });
    let module = RexBuffers::get();
    assert_eq!(RexBuffer::live_blocks(), live + 1);

    // Handed out: the caller sees the mock's memory, and holds a reference of its own.
    let handed = module.frame().unwrap();
    assert_eq!(handed.view::<Frame>().unwrap().value().get(), 2.5);
    assert_eq!(handed.holders(), 2);
    assert_eq!(rex::rex_buffer::Region::as_ptr(&handed) as usize % 64, 0, "64-aligned");

    // Given: the mock writes where the caller reads, and keeps what it takes past the call.
    let mine = RexBuffer::allocate(16).unwrap();
    let back = module.touch(&mine, 1, 6).unwrap();
    assert_eq!(mine.view::<Frame>().unwrap().seq().get(), 7);
    drop(back);
    module.take(&mine).unwrap();
    assert_eq!(mine.holders(), 2, "the mock holds it");
    drop(mine);
    assert_eq!(RexBuffer::live_blocks(), live + 2, "alive while the mock holds it");

    // The same rules as a real buffer: another layout drifts, a closed buffer takes no new view.
    let drift = handed.view::<Other>().err().unwrap();
    assert_eq!(drift.code, "ERR_REX_LAYOUT_DRIFT", "{}", drift.message);
    handed.close();
    assert!(handed.is_closed());
    assert_eq!(handed.view::<Frame>().err().unwrap().code, "ERR_REX_BUFFER_CLOSED");

    drop(handed);
    drop(_mock);
    assert_eq!(RexBuffer::live_blocks(), live, "the last reference frees each block");
}
